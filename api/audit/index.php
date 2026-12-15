<?php
// api/audit/index.php (admin only)
//   ?module=All|Inventory|Employee|Transaction   ?q=search words
require_once __DIR__ . '/../config/db.php';

requireAdmin();
$pdo = getDB();
$module = $_GET['module'] ?? 'All';
$search = trim($_GET['q'] ?? '');

$sql = "SELECT a.audit_id, a.created_at, a.action_type, a.module_name, a.details, a.before_value, a.after_value,
               a.status, e.full_name, e.role
        FROM audit_logs a
        LEFT JOIN employees e ON e.employee_id = a.changed_by
        WHERE 1 = 1";
$params = [];

if ($module === 'Inventory' || $module === 'Employee' || $module === 'Transaction' || $module === 'Backup') {    $sql = $sql . " AND a.module_name = :module"; // only allow these modules to be filtered
    $params[':module'] = $module;
}
if ($search !== '') {
    // "ADT-005" can be typed to find entry number 5
    $search = str_ireplace('ADT-', '', $search);
    $sql = $sql . " AND (a.details ILIKE :q OR a.before_value ILIKE :q OR a.after_value ILIKE :q OR a.module_name ILIKE :q
                    OR a.action_type ILIKE :q OR a.status ILIKE :q OR e.full_name ILIKE :q OR CAST(a.audit_id AS TEXT) LIKE :q)";
    $params[':q'] = '%' . $search . '%';
}
$sql = $sql . " ORDER BY a.created_at DESC, a.audit_id DESC LIMIT 1000";
$stmt = $pdo->prepare($sql);
$stmt->execute($params);

$list = [];
foreach ($stmt->fetchAll() as $row) {
    $by = 'Unknown';
    if ($row['full_name']) {
        $by = $row['full_name'];
    }
    $list[] = [
        'id' => 'ADT-' . str_pad($row['audit_id'], 3, '0', STR_PAD_LEFT), 'when' => $row['created_at'],
        'action' => $row['action_type'], 'module' => $row['module_name'], 'details' => $row['details'],
        'before' => $row['before_value'], 'after' => $row['after_value'], 'ok' => ($row['status'] === 'Success'),
        'by' => $by, 'role' => $row['role'] ? $row['role'] : 'Unknown'
    ];
}
$total = $pdo->query("SELECT COUNT(*) FROM audit_logs")->fetchColumn();
sendJson(["success" => true, "data" => $list, "total" => (int)$total]);
