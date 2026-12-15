<?php
// api/reports/index.php
// The numbers on the Dashboard. Returned items are never counted as sales.
// Admins see the whole store; cashiers only see their own sales.
// The numbers come from the stored functions in database/BnE_db_functions.sql.
//
//   (nothing)                          the Dashboard numbers
//   ?report=low_stock                  items at or below their low-stock limit        (admin)
//   ?report=dead_stock[&days=90]       in stock, but not sold for N days              (admin)
//   ?report=top_items&from=&to=[&limit=10&order=revenue|units]                        (admin)
//   ?report=employee_sales&from=&to=   sales of every employee                        (admin)
//   ?report=sales_by_period&from=&to=[&group=day|week|month|year]                     (admin)
//   ?report=returns&from=&to=          approved / refused returns per item            (admin)
//   ?report=alerts                     open stock and transaction alerts (triggers)   (admin)
//   from / to are dates written like 2026-12-31 (default: this month).
require_once __DIR__ . '/../config/db.php';

$user = requireLogin();
$pdo = getDB();
$isAdmin = ($user['role'] === 'Admin');

// ---------- admin reports (one stored function each) ----------
if (isset($_GET['report'])) {
    if (!$isAdmin) {
        sendJson(["success" => false, "message" => "Admin access only."], 403);
    }
    $from = (string)($_GET['from'] ?? date('Y-m-01'));
    $to = (string)($_GET['to'] ?? date('Y-m-d'));
    if (!preg_match('/^\d{4}-\d{2}-\d{2}$/', $from) || !preg_match('/^\d{4}-\d{2}-\d{2}$/', $to) || $to < $from) {
        sendJson(["success" => false, "message" => "Choose a valid date range."], 400);
    }
    $range = [':f' => $from, ':t' => $to];

    switch ($_GET['report']) {
        case 'low_stock':
            $sql = "SELECT * FROM fn_report_low_stock()";
            $args = [];
            break;
        case 'dead_stock':
            $sql = "SELECT * FROM fn_report_dead_stock(CAST(:d AS INTEGER))";
            $args = [':d' => max(1, (int)($_GET['days'] ?? 90))];
            break;
        case 'top_items':
            $order = (($_GET['order'] ?? '') === 'units') ? 'units' : 'revenue';
            $sql = "SELECT * FROM fn_report_top_items(CAST(:f AS DATE), CAST(:t AS DATE), CAST(:n AS INTEGER), :o)";
            $args = $range + [':n' => min(200, max(1, (int)($_GET['limit'] ?? 10))), ':o' => $order];
            break;
        case 'employee_sales':
            $sql = "SELECT * FROM fn_report_employee_sales(CAST(:f AS DATE), CAST(:t AS DATE))";
            $args = $range;
            break;
        case 'sales_by_period':
            $group = (string)($_GET['group'] ?? 'day');
            if (!in_array($group, ['day', 'week', 'month', 'year'], true)) {
                $group = 'day';
            }
            $sql = "SELECT * FROM fn_report_sales_by_period(CAST(:f AS DATE), CAST(:t AS DATE), :g, NULL)";
            $args = $range + [':g' => $group];
            break;
        case 'returns':
            $sql = "SELECT * FROM fn_report_returns(CAST(:f AS DATE), CAST(:t AS DATE))";
            $args = $range;
            break;
        case 'alerts':
            $sql = "SELECT * FROM fn_get_open_alerts()";   // from database/BnE_db_triggers.sql
            $args = [];
            break;
        default:
            sendJson(["success" => false, "message" => "Unknown report."], 404);
    }
    $stmt = $pdo->prepare($sql);
    $stmt->execute($args);
    sendJson(["success" => true, "data" => $stmt->fetchAll()]);
}

// ---------- Dashboard ----------
$monthStart = date('Y-m-01');

// Today, this month and last month in ONE call. Returned items are never counted.
// Cashiers pass their own ID, so they only see their own sales (NULL = whole store).
$stmt = $pdo->prepare("SELECT * FROM fn_dashboard_summary(CAST(:me AS VARCHAR))");
$stmt->execute([':me' => $isAdmin ? null : $user['employee_id']]);
$sum = $stmt->fetch();

$today = ['count' => (int)$sum['today_lines'], 'income' => (float)$sum['today_income']];
$month = ['count' => (int)$sum['month_lines'], 'income' => (float)$sum['month_income']];
$productCount = (int)$sum['products'];

$result = [
    'products' => $productCount,
    'today' => $today,
    'month' => $month,
    'monthly' => [], 'sales_count' => 0, 'last_month_income' => 0
];

// The charts and the analytics are for admins only
if ($isAdmin) {
    // Sales of each month this year (always 12 values)
    $stmt = $pdo->query("SELECT month_no, income FROM fn_monthly_sales(NULL, NULL) ORDER BY month_no");
    $monthly = array_fill(0, 12, 0);
    foreach ($stmt->fetchAll() as $row) {
        $monthly[(int)$row['month_no'] - 1] = (float)$row['income'];
    }
    $result['monthly'] = $monthly;

    // How many separate sales were made this month (for the average sale)
    $result['sales_count'] = (int)$sum['month_sales_count'];

    // Last month's sales (to see if this month is doing better)
    $result['last_month_income'] = (float)$sum['last_month_income'];
}

// Seasonal demand: the database adds up each product
$sql = "SELECT si.item_id, i.item_name,
          COALESCE(SUM(si.quantity) FILTER (WHERE r.outcome IS DISTINCT FROM 'Approved'), 0) AS units,
          COUNT(DISTINCT si.sale_id) FILTER (WHERE r.outcome IS DISTINCT FROM 'Approved') AS orders,
          COALESCE(SUM(si.line_total) FILTER (WHERE r.outcome IS DISTINCT FROM 'Approved'), 0) AS revenue,
          COUNT(*) FILTER (WHERE r.outcome = 'Approved') AS ret_count,
          COALESCE(SUM(si.quantity) FILTER (WHERE r.outcome = 'Approved'), 0) AS ret_units
        FROM sales s
        JOIN sale_items si ON si.sale_id = s.sale_id
        JOIN items i ON i.item_id = si.item_id
        LEFT JOIN item_returns r ON r.sale_item_id = si.sale_item_id
        WHERE s.created_at >= '$monthStart'
        GROUP BY si.item_id, i.item_name";
$demand = [];
foreach ($pdo->query($sql)->fetchAll() as $row) {
    $demand[] = [
        'item_id' => (int)$row['item_id'], 'name' => $row['item_name'],
        'units' => (int)$row['units'], 'orders' => (int)$row['orders'],
        'revenue' => $isAdmin ? (float)$row['revenue'] : 0,
        'ret_count' => (int)$row['ret_count'], 'ret_units' => (int)$row['ret_units']
    ];
}
$result['demand'] = $demand;

sendJson(["success" => true, "data" => $result]);