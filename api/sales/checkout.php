<?php
// api/sales/checkout.php
// The browser only says WHICH items and HOW MANY. The server works out the prices,
// so nobody can change a price by editing the page.
require_once __DIR__ . '/../config/db.php';

if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
    sendJson(["success" => false, "message" => "Method not allowed"], 405);
}

$user = requireLogin();
$pdo = getDB();
$input = getJsonInput();
$orderNo = nextOrderNo($pdo);

// Saves the problem in the audit log and tells the browser
function saleProblem($pdo, $orderNo, $message) {
    reject($pdo, 'Transaction', 'Create', "Sale #$orderNo not completed: $message", $message);
}

// 1. Read the cart. If the same item appears twice, add the quantities together.
$cart = [];
foreach ($input['items'] ?? [] as $line) {
    $itemId = (int)($line['item_id'] ?? 0);
    $qty = (int)($line['quantity'] ?? 0);
    if ($itemId <= 0 || $qty <= 0) {
        saleProblem($pdo, $orderNo, 'Invalid item or quantity in the order.');
    }
    $cart[$itemId] = ($cart[$itemId] ?? 0) + $qty;
}
if (count($cart) === 0) {
    saleProblem($pdo, $orderNo, 'Add at least one product.');
}
ksort($cart, SORT_NUMERIC);

$paymentMethod = 'Cash';
if (($input['payment_method'] ?? '') === 'GCash') {
    $paymentMethod = 'GCash';
}
$reference = trim((string)($input['payment_ref'] ?? ''));

$pdo->beginTransaction();

// 2. Work out the price of every line
$lines = [];
$subtotal = 0;
$total = 0;
foreach ($cart as $itemId => $qty) {
    // FOR UPDATE locks the row, so two cashiers cannot sell the last piece at the same time
    $stmt = $pdo->prepare("SELECT * FROM items WHERE item_id = :id AND is_deleted = FALSE FOR UPDATE");
    $stmt->execute([':id' => $itemId]);
    $item = $stmt->fetch();
    if (!$item) {
        saleProblem($pdo, $orderNo, 'A product in this order was removed from the inventory.');
    }
    if ($item['stock_qty'] < $qty) {
        saleProblem($pdo, $orderNo, 'Only ' . $item['stock_qty'] . ' pcs of ' . $item['item_name'] . ' in stock.');
    }

    // Wholesale price is used when the quantity reaches the minimum
    $unitPrice = (float)$item['retail_price'];
    $tier = 'Retail';
    if ($item['wholesale_min_qty'] !== null && $qty >= $item['wholesale_min_qty']
        && (float)$item['wholesale_price'] < $unitPrice) {
        $unitPrice = (float)$item['wholesale_price'];
        $tier = 'Wholesale';
    }
    // Then the item's discount is taken off
    $discount = (float)$item['discount_percent'];
    $lineTotal = round($unitPrice * $qty * (100 - $discount)) / 100;

    $subtotal = $subtotal + $unitPrice * $qty;
    $total = $total + $lineTotal;
    $lines[] = [
        'item_id' => $itemId, 'name' => $item['item_name'], 'model' => $item['sku'], 'qty' => $qty,
        'unit_price' => $unitPrice, 'discount' => $discount, 'line_total' => $lineTotal,
        'tier' => $tier, 'warranty_days' => (int)$item['warranty_days']
    ];
}
$subtotal = round($subtotal, 2);
$total = round($total, 2);
$discountAmount = round($subtotal - $total, 2);
$vat = round($total - $total / 1.12, 2); // the prices already include 12% VAT

// 3. Check the payment
$received = $total;
$change = 0;
$dbMethod = 'E-wallet';
if ($paymentMethod === 'Cash') {
    $received = round((float)($input['amount_received'] ?? 0), 2);
    if ($received < $total) {
        saleProblem($pdo, $orderNo, 'Amount received is less than the total.');
    }
    $change = round($received - $total, 2);
    $dbMethod = 'Cash';
    $reference = null;
} elseif ($reference === '' || strlen($reference) > 40) {
    saleProblem($pdo, $orderNo, 'Enter the GCash reference number.');
}

// 4. Save the sale and its lines through one database procedure.
$procedureLines = [];
$receiptLines = [];
foreach ($lines as $line) {
    $warrantyEnd = date('Y-m-d H:i:s', strtotime('+' . $line['warranty_days'] . ' days'));
    $procedureLines[] = [
        'item_id' => $line['item_id'],
        'quantity' => $line['qty'],
        'price_tier' => $line['tier'],
        'unit_price' => $line['unit_price'],
        'line_total' => $line['line_total'],
        'discount_percent' => $line['discount'],
        'warranty_duration_days' => $line['warranty_days'],
        'warranty_end' => $warrantyEnd
    ];
    $receiptLines[] = [
        'name' => $line['name'], 'model' => $line['model'], 'qty' => $line['qty'], 'unit_price' => $line['unit_price'],
        'discount' => $line['discount'], 'line_total' => $line['line_total'],
        'warranty_days' => $line['warranty_days'], 'warranty_end' => $warrantyEnd
    ];
}

$stmt = $pdo->prepare(
    "CALL sp_create_sale(:emp, :sub, :disc, :vat, :total, :method, :received, :change, :ref, :lines, NULL, NULL, NULL, NULL)"
);
$stmt->execute([
    ':emp' => $user['employee_id'], ':sub' => $subtotal, ':disc' => $discountAmount,
    ':vat' => $vat, ':total' => $total, ':method' => $dbMethod, ':received' => $received,
    ':change' => $change, ':ref' => $reference,
    ':lines' => json_encode($procedureLines, JSON_THROW_ON_ERROR)
]);
$sale = $stmt->fetch();
$stmt->closeCursor();
if (!$sale) {
    throw new RuntimeException('Sale procedure did not return the receipt details.');
}
$orderNo = (int)$sale['o_receipt_no'];

$count = count($lines);
$word = 'items';
if ($count === 1) {
    $word = 'item';
}
writeAudit($pdo, 'Create', 'Transaction', "Recorded sale #$orderNo ($count $word)", '', money($total));
$pdo->commit();

sendJson(["success" => true, "receipt" => [
    'order_no' => $orderNo, 'receipt_token' => $sale['o_receipt_token'], 'created_at' => $sale['o_created_at'],
    'cashier' => $user['full_name'], 'payment_method' => $paymentMethod, 'payment_ref' => $reference,
    'subtotal' => $subtotal, 'discount_amount' => $discountAmount, 'vat_amount' => $vat, 'total_amount' => $total,
    'amount_received' => $received, 'change_amount' => $change, 'lines' => $receiptLines
]], 201);
