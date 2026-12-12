<?php
// api/sales/void.php
// The cashier voided (cancelled) an order. Nothing was sold, so we only write the audit entry.
require_once __DIR__ . '/../config/db.php';

if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
    sendJson(["success" => false, "message" => "Method not allowed"], 405);
}
requireLogin();
$pdo = getDB();
$input = getJsonInput();

$count = (int)($input['count'] ?? 1);
$orderNo = (int)($input['order_no'] ?? 0);
$total = (float)($input['total'] ?? 0);
$word = 'items';
if ($count === 1) {
    $word = 'item';
}
writeAudit($pdo, 'Delete', 'Transaction', "Voided order #$orderNo ($count $word)", money($total), 'Voided');
sendJson(["success" => true]);
