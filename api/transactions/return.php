<?php
// api/transactions/return.php
// Step 1 (screen): staff checks the item. Step 2: this file saves the decision.
// result = "pass" -> the return is approved, "fail" -> the return is refused.
require_once __DIR__ . '/../config/db.php';

if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
    sendJson(["success" => false, "message" => "Method not allowed"], 405);
}

$user = requireLogin();
$pdo = getDB();
$input = getJsonInput();

$saleItemId = (int)($input['sale_item_id'] ?? 0);
$refused = (($input['result'] ?? '') === 'fail');
$reason = trim(preg_replace('/\s+/', ' ', (string)($input['reason'] ?? '')));
$restock = !empty($input['restock']);

// Find the sold line
$sql = "SELECT si.sale_item_id, si.item_id, si.quantity, si.line_total, si.warranty_duration_days, si.warranty_end,
               s.receipt_no, s.processed_by, i.item_name, i.sku, i.is_deleted
        FROM sale_items si
        JOIN sales s ON s.sale_id = si.sale_id
        JOIN items i ON i.item_id = si.item_id
        WHERE si.sale_item_id = :id";
$stmt = $pdo->prepare($sql);
$stmt->execute([':id' => $saleItemId]);
$line = $stmt->fetch();
if (!$line || ($user['role'] !== 'Admin' && $line['processed_by'] !== $user['employee_id'])) {
    sendJson(["success" => false, "message" => "Sale not found."], 404);
}

$title = 'Return';
if ($refused) {
    $title = 'Return refusal';
}
$receiptNo = '#' . $line['receipt_no'];
$sale = $line['item_name'] . ' (Model #: ' . $line['sku'] . ', ' . $line['quantity'] . ' pcs, ' . money($line['line_total']) . ') from receipt ' . $receiptNo;

// Has this sale already been decided?
$stmt = $pdo->prepare("SELECT COUNT(*) FROM item_returns WHERE sale_item_id = :id");
$stmt->execute([':id' => $saleItemId]);
$alreadyDecided = $stmt->fetchColumn() > 0;

// Check the rules (the first problem found is shown to the user)
$error = '';
if ($alreadyDecided) {
    $error = 'This sale can no longer be returned.';
} elseif ($line['warranty_duration_days'] == 0) {
    $error = 'This item has no warranty.';
} elseif (strtotime($line['warranty_end']) < time()) {
    $error = 'The warranty has expired.';
} elseif (strlen($reason) < 3 || strlen($reason) > 300) {
    $error = 'Choose a reason.';
} elseif (!$refused && !array_key_exists('restock', $input)) {
    $error = 'Choose whether to restock the item.';
}
if ($error !== '') {
    reject($pdo, 'Transaction', 'Update', "$title not saved for " . $line['item_name'] . " (receipt $receiptNo): $error", $error);
}

$checkedBy = 'Checked by ' . $user['full_name'] . ' (' . $user['role'] . ') on ' . date('F j, Y, g:i A');
$outcome = 'Approved';
if ($refused) {
    $outcome = 'Refused';
}
// Only an approved return can put the item back in stock (and only if the item still exists)
$doRestock = (!$refused && $restock && !$line['is_deleted']);

$pdo->beginTransaction();
$sql = "INSERT INTO item_returns (sale_item_id, processed_by, return_qty, reason, restock_item, outcome)
        VALUES (:sale, :emp, :qty, :reason, :restock, :outcome)";
$pdo->prepare($sql)->execute([
    ':sale' => $saleItemId, ':emp' => $user['employee_id'], ':qty' => $line['quantity'], ':reason' => $reason,
    ':restock' => $doRestock ? 'true' : 'false', ':outcome' => $outcome
]);

if ($refused) {
    writeAudit($pdo, 'Update', 'Transaction', "Return refused: $sale. Staff check: item failed. Reason: $reason. $checkedBy",
               'Completed', 'Return refused', 'Failed');
} else {
    $stockText = 'Not restocked';
    if ($doRestock) {
        $stockText = 'Restocked';
    }
    writeAudit($pdo, 'Update', 'Transaction', "Return approved: $sale. Staff check: item passed. Reason: $reason. $stockText. $checkedBy",
               'Completed', 'Returned: ' . $reason);

    if ($doRestock) {
        // Put the returned pieces back into the stock
        $stmt = $pdo->prepare("SELECT stock_qty FROM items WHERE item_id = :id FOR UPDATE");
        $stmt->execute([':id' => $line['item_id']]);
        $before = (int)$stmt->fetchColumn();
        $after = $before + (int)$line['quantity'];
        $pdo->prepare("UPDATE items SET stock_qty = :q, updated_at = NOW() WHERE item_id = :id")
            ->execute([':q' => $after, ':id' => $line['item_id']]);
        $sql = "INSERT INTO stock_movements (item_id, employee_id, movement_type, qty_change, stock_before, stock_after, notes)
                VALUES (:item, :emp, 'Return', :change, :before, :after, :note)";
        $pdo->prepare($sql)->execute([
            ':item' => $line['item_id'], ':emp' => $user['employee_id'], ':change' => $line['quantity'],
            ':before' => $before, ':after' => $after, ':note' => 'Return from receipt ' . $receiptNo
        ]);
        writeAudit($pdo, 'Update', 'Inventory', 'Changed the stock of ' . $line['item_name'] . ' (return restocked)',
                   $before . ' pcs', $after . ' pcs');
    }
}
$pdo->commit();
sendJson(["success" => true]);
