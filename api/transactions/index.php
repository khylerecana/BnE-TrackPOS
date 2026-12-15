<?php
// api/transactions/index.php
//   ?token=...   PUBLIC receipt page (opened by the customer's phone, no login needed)
//   (nothing)    the Transaction list: one row for every item sold
//                (admins see everything, cashiers only see their own sales)
require_once __DIR__ . '/../config/db.php';

$pdo = getDB();

// ---------- the customer's digital receipt ----------
if (isset($_GET['token'])) {
    $token = trim($_GET['token']);
    // A token looks like 123e4567-e89b-12d3-a456-426614174000
    if (!preg_match('/^[0-9a-f-]{36}$/i', $token)) {
        sendJson(["success" => false, "message" => "Receipt not found"], 404);
    }
    // fn_get_receipt() is in database/BnE_db_functions.sql
    $sql = "SELECT * FROM fn_get_receipt(CAST(:token AS UUID))";
    $stmt = $pdo->prepare($sql);
    $stmt->execute([':token' => $token]);
    $rows = $stmt->fetchAll();
    if (count($rows) === 0) {
        sendJson(["success" => false, "message" => "Receipt not found"], 404);
    }

    $first = $rows[0];
    $payment = 'Cash';
    if ($first['payment_method'] !== 'Cash') {
        $payment = 'GCash, ref ' . $first['payment_ref'];
    }
    $lines = [];
    foreach ($rows as $row) {
        $warranty = 'No warranty';
        if ($row['warranty_duration_days'] > 0) {
            $warranty = warrantyLabel($row['warranty_duration_days']) . ', valid until ' . date('F j, Y', strtotime($row['warranty_end']));
        }
        $lines[] = ['name' => $row['item_name'], 'qty' => (int)$row['quantity'], 'unit' => (float)$row['unit_price'],
                    'discount' => (float)$row['discount_percent'], 'net' => (float)$row['line_total'], 'warranty' => $warranty];
    }
    sendJson(["success" => true, "receipt" => [
        'order_no' => (int)$first['receipt_no'], 'date' => date('D, F j, Y, g:i A', strtotime($first['created_at'])),
        'cashier' => $first['cashier'], 'total' => (float)$first['total_amount'], 'payment' => $payment, 'lines' => $lines
    ]]);
}

// ---------- the Transaction list ----------
$user = requireLogin();

// Queries, searches, filters, and paginates POS sales line items.
$from = "FROM sale_items si 
        JOIN sales s ON s.sale_id = si.sale_id
        JOIN items i ON i.item_id = si.item_id
        JOIN employees e ON e.employee_id = s.processed_by
        LEFT JOIN item_returns r ON r.sale_item_id = si.sale_item_id
        LEFT JOIN employees rb ON rb.employee_id = r.processed_by";

$where = [];
$params = [];
if ($user['role'] !== 'Admin') {
    $where[] = "s.processed_by = :me"; // cashiers only see their own sales
    $params[':me'] = $user['employee_id'];
}

$hasSearchText = (bool)$pdo->query(
    "SELECT EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_schema = 'public'
          AND table_name = 'sale_items'
          AND column_name = 'search_text'
    )"
)->fetchColumn();
$searchTextSql = $hasSearchText
    ? "si.search_text"
    : "concat_ws(' ', s.receipt_no, s.created_at, s.payment_method, s.payment_ref,
        i.item_name, i.sku, i.tier_code, si.price_tier, si.quantity, si.unit_price,
        si.line_total, e.full_name, e.role)";

$orderNo = (int)($_GET['order'] ?? 0);
if ($orderNo > 0) {
    // all the lines of one receipt
    $where[] = "s.receipt_no = :order";
    $params[':order'] = (string)$orderNo;
} else {
    // search: every typed word must be found on the row
    $findItems = $pdo->prepare("SELECT item_id FROM items WHERE strpos(lower(concat_ws(' ', item_name, sku,
        'EQM-' || lpad(item_id::text, greatest(3, length(item_id::text)), '0'), tier_code)), lower(:w)) > 0");
    $findStaff = $pdo->prepare("SELECT employee_id FROM employees
        WHERE strpos(lower(concat_ws(' ', role, full_name)), lower(:w)) > 0");

    $words = preg_split('/\s+/', trim((string)($_GET['q'] ?? '')), -1, PREG_SPLIT_NO_EMPTY);
    foreach ($words as $n => $word) {
        // sale details (receipt, date, time, amounts, payment, status): trigram index
        $any = ["$searchTextSql LIKE lower(:w$n)"];
        $params[":w$n"] = '%' . addcslashes($word, '\\%_') . '%';

        // item name, model and IDs
        $findItems->execute([':w' => $word]);
        $itemIds = array_map('intval', $findItems->fetchAll(PDO::FETCH_COLUMN));
        if ($itemIds) {
            $any[] = "si.item_id IN (" . implode(',', $itemIds) . ")";
        }

        // cashier / admin name and role
        $findStaff->execute([':w' => $word]);
        $marks = [];
        foreach ($findStaff->fetchAll(PDO::FETCH_COLUMN) as $k => $staffId) {
            $marks[] = ":e{$n}_$k";
            $params[":e{$n}_$k"] = $staffId;
        }
        if ($marks) {
            $any[] = "s.processed_by IN (" . implode(',', $marks) . ")";
        }

        $where[] = "(" . implode(" OR ", $any) . ")";
    }
}
$whereSql = $where ? " WHERE " . implode(" AND ", $where) : "";

$limit = "";
$extra = [];
$reverse = false;
if ($orderNo <= 0) {
    $perPage = 50;
    if (trim((string)($_GET['q'] ?? '')) === '') {
        // no search: aggregate the sold lines directly
        $employeeFilter = $user['role'] !== 'Admin' ? " WHERE s.processed_by = :me" : "";
        $stmt = $pdo->prepare("SELECT COUNT(*) AS total,
                COALESCE(SUM(si.line_total) FILTER (WHERE r.outcome IS DISTINCT FROM 'Approved'), 0) AS sales,
                COUNT(*) FILTER (WHERE r.outcome = 'Approved') AS returned
                FROM sale_items si
                JOIN sales s ON s.sale_id = si.sale_id
                LEFT JOIN item_returns r ON r.sale_item_id = si.sale_item_id"
                . $employeeFilter);
    } else {
        $countFrom = "FROM sale_items si
            JOIN sales s ON s.sale_id = si.sale_id
            JOIN items i ON i.item_id = si.item_id
            JOIN employees e ON e.employee_id = s.processed_by
            LEFT JOIN item_returns r ON r.sale_item_id = si.sale_item_id";
        $stmt = $pdo->prepare("SELECT COUNT(*) AS total,
                SUM(si.line_total) FILTER (WHERE r.outcome IS DISTINCT FROM 'Approved') AS sales,
                COUNT(*) FILTER (WHERE r.outcome = 'Approved') AS returned
                $countFrom $whereSql");
    }
    $stmt->execute($params);
    $totals = $stmt->fetch();

    $total = (int)$totals['total'];
    $pages = max(1, (int)ceil($total / $perPage));
    $page = min(max(1, (int)($_GET['page'] ?? 1)), $pages);
    $offset = ($page - 1) * $perPage;
    $take = $perPage;

    // pages in the second half are read from the oldest end
    if ($offset > $total / 2) {
        $reverse = true;
        $take = min($perPage, $total - $offset);
        $offset = $total - $offset - $take;
    }
    $limit = " LIMIT $take OFFSET $offset";
    $extra = ['page' => $page, 'pages' => $pages, 'per_page' => $perPage, 'total' => $total,
              'sales' => (float)$totals['sales'], 'returned' => (int)$totals['returned']];
}

$dir = $reverse ? 'ASC' : 'DESC';
$sql = "SELECT si.sale_item_id, s.sale_id, s.receipt_no, s.receipt_token, s.created_at, s.payment_method, s.payment_ref,
               s.amount_received, s.change_amount,
               i.item_id, i.item_name, i.sku, i.tier_code, i.retail_price, i.wholesale_price,
               si.price_tier, si.quantity, si.unit_price, si.discount_percent, si.line_total, si.warranty_duration_days, si.warranty_end,
               e.full_name AS staff_name, e.role AS staff_role,
               r.outcome, r.reason, r.returned_at, r.restock_item, rb.full_name AS checked_by, rb.role AS checked_by_role
        $from $whereSql
        ORDER BY s.created_at $dir, si.sale_item_id $dir $limit";
$stmt = $pdo->prepare($sql);
$stmt->execute($params);

$list = [];
foreach ($stmt->fetchAll() as $row) {
    $list[] = [
        'id' => (int)$row['sale_item_id'], 'order_no' => (int)$row['receipt_no'], 'token' => $row['receipt_token'],
        'when' => $row['created_at'], 'item_id' => (int)$row['item_id'], 'name' => $row['item_name'], 'model' => $row['sku'],
        'eqm' => 'EQM-' . str_pad($row['item_id'], 3, '0', STR_PAD_LEFT), 'tierId' => $row['tier_code'],
        'cat' => $row['price_tier'], 'qty' => (int)$row['quantity'], 'unit_price' => (float)$row['unit_price'],
        'retail_price' => (float)$row['retail_price'], 'wholesale_price' => (float)$row['wholesale_price'],
        'disc' => (float)$row['discount_percent'], 'total' => (float)$row['line_total'],
        'warranty' => (int)$row['warranty_duration_days'], 'warranty_end' => $row['warranty_end'],
        'staff' => $row['staff_name'], 'role' => $row['staff_role'],
        'method' => $row['payment_method'] === 'Cash' ? 'Cash' : 'GCash', 'ref' => $row['payment_ref'],
        'received' => (float)$row['amount_received'], 'change' => (float)$row['change_amount'],
        'decision' => $row['outcome'], // null, "Approved" or "Refused"
        'decision_reason' => $row['reason'], 'decision_when' => $row['returned_at'],
        'decision_by' => $row['checked_by'], 'decision_role' => $row['checked_by_role'],
        'restocked' => (bool)$row['restock_item']
    ];
}
if ($reverse) {
    $list = array_reverse($list);
}
sendJson(["success" => true, "data" => $list] + $extra); // sendJson() is defined in api/config/db.php