<?php
// api/reports/index.php
// The numbers on the Dashboard. Returned items are never counted as sales.
// Admins see the whole store; cashiers only see their own sales.
require_once __DIR__ . '/../config/db.php';

$user = requireLogin();
$pdo = getDB();
$isAdmin = ($user['role'] === 'Admin');

// A sold line counts unless its return was approved
$notReturned = "(r.return_id IS NULL OR r.outcome = 'Refused')";
$from = "FROM sale_items si
         JOIN sales s ON s.sale_id = si.sale_id
         LEFT JOIN item_returns r ON r.sale_item_id = si.sale_item_id";

// Only for cashiers: just their own sales
$only = '';
$params = [];
if (!$isAdmin) {
    $only = " AND s.processed_by = :me";
    $params[':me'] = $user['employee_id'];
}

// Money and number of sold lines in a time range
function sumLines($pdo, $from, $notReturned, $only, $params, $where) {
    $stmt = $pdo->prepare("SELECT COUNT(*) AS lines, SUM(si.line_total) AS income $from WHERE $where AND $notReturned $only");
    $stmt->execute($params);
    $row = $stmt->fetch();
    return ['count' => (int)$row['lines'], 'income' => (float)$row['income']];
}

$monthStart = date('Y-m-01');
$lastMonthStart = date('Y-m-01', strtotime('-1 month', strtotime($monthStart)));
$yearStart = date('Y-01-01');

$today = sumLines($pdo, $from, $notReturned, $only, $params, "DATE(s.created_at) = CURRENT_DATE");
$month = sumLines($pdo, $from, $notReturned, $only, $params, "s.created_at >= '$monthStart'");

$productCount = $pdo->query("SELECT COUNT(*) FROM items WHERE is_deleted = FALSE")->fetchColumn();

$result = [
    'products' => (int)$productCount,
    'today' => $today,
    'month' => $month,
    'monthly' => [], 'sales_count' => 0, 'last_month_income' => 0
];

// The charts and the analytics are for admins only
if ($isAdmin) {
    // Sales of each month this year
    $stmt = $pdo->query("SELECT EXTRACT(MONTH FROM s.created_at) AS m, SUM(si.line_total) AS income
                         $from WHERE s.created_at >= '$yearStart' AND $notReturned GROUP BY m");
    $monthly = array_fill(0, 12, 0);
    foreach ($stmt->fetchAll() as $row) {
        $monthly[(int)$row['m'] - 1] = (float)$row['income'];
    }
    $result['monthly'] = $monthly;

    // How many separate sales were made this month (for the average sale)
    $stmt = $pdo->query("SELECT COUNT(DISTINCT s.sale_id) $from WHERE s.created_at >= '$monthStart' AND $notReturned");
    $result['sales_count'] = (int)$stmt->fetchColumn();

    // Last month's sales (to see if this month is doing better)
    $stmt = $pdo->query("SELECT SUM(si.line_total) $from WHERE s.created_at >= '$lastMonthStart' AND s.created_at < '$monthStart' AND $notReturned");
    $result['last_month_income'] = (float)$stmt->fetchColumn();
}

// Seasonal demand: what sold this month, product by product
$sql = "SELECT si.item_id, i.item_name, si.quantity, si.line_total, s.sale_id, r.outcome
        FROM sale_items si
        JOIN sales s ON s.sale_id = si.sale_id
        JOIN items i ON i.item_id = si.item_id
        LEFT JOIN item_returns r ON r.sale_item_id = si.sale_item_id
        WHERE s.created_at >= '$monthStart'";
$products = [];
foreach ($pdo->query($sql)->fetchAll() as $row) {
    $id = $row['item_id'];
    if (!isset($products[$id])) {
        $products[$id] = ['item_id' => (int)$id, 'name' => $row['item_name'], 'units' => 0, 'orders' => [],
                          'revenue' => 0, 'ret_count' => 0, 'ret_units' => 0];
    }
    if ($row['outcome'] === 'Approved') {
        $products[$id]['ret_count']++;
        $products[$id]['ret_units'] += $row['quantity'];
    } else {
        $products[$id]['units'] += $row['quantity'];
        $products[$id]['orders'][$row['sale_id']] = true;
        $products[$id]['revenue'] += $row['line_total'];
    }
}
$demand = [];
foreach ($products as $p) {
    $p['orders'] = count($p['orders']);
    if (!$isAdmin) {
        $p['revenue'] = 0; // revenue is for admins only
    }
    $demand[] = $p;
}
$result['demand'] = $demand;

sendJson(["success" => true, "data" => $result]);
