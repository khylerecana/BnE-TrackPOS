<?php
// api/employees/index.php
//   GET                    list of employees with today's sales (admin)
//   GET ?sessions=EMP-001  login/logout history (admin: anyone, cashier: only their own)
//   POST                   add an employee (admin)
//   PUT                    edit / pause / resume an employee (admin)
//   PUT {action:"profile"} an admin edits his or her own profile
require_once __DIR__ . '/../config/db.php';

$pdo = getDB();
$method = $_SERVER['REQUEST_METHOD'];
$ADMIN_LIMIT = 2; // the store can have 2 admins at most

// ---------- helper functions ----------

// Turns a database row into the shape the screen uses
function makeEmployee($row) {
    return [
        'id' => $row['employee_id'], 'name' => $row['full_name'], 'role' => $row['role'],
        'phone' => (string)$row['phone'], 'photo' => $row['photo_url'], 'created' => $row['created_at'],
        'paused' => !$row['is_active'], 'sales' => 0, 'orders' => 0
    ];
}

function findEmployee($pdo, $id) {
    $stmt = $pdo->prepare("SELECT * FROM employees WHERE employee_id = :id");
    $stmt->execute([':id' => $id]);
    return $stmt->fetch();
}

// Checks the form. Returns an error message, or '' when everything is fine.
// $self = the employee being edited (null when adding)
function checkEmployee($pdo, $name, $phone, $role, $password, $self, $limit) {
    $others = $pdo->query("SELECT employee_id, full_name, phone, role FROM employees")->fetchAll();
    $adminCount = 0;
    foreach ($others as $other) {
        if ($self && $other['employee_id'] === $self['employee_id']) {
            continue; // do not compare an employee with himself
        }
        if ($name !== '' && norm($other['full_name']) === norm($name)) {
            return $other['full_name'] . ' (' . $other['employee_id'] . ') already exists. Use a different name.';
        }
        if ($phone !== '' && $other['phone'] === $phone) {
            return 'That contact number already belongs to ' . $other['full_name'] . ' (' . $other['employee_id'] . ').';
        }
        if ($other['role'] === 'Admin') {
            $adminCount++;
        }
    }
    if ($name === '') {
        return 'Enter the full name.';
    }
    if ($phone !== '' && !preg_match('/^09[0-9]{9}$/', $phone)) {
        return 'Contact number must be 11 digits, starting with 09.';
    }
    if ($role !== 'Admin' && $role !== 'Cashier') {
        return 'Choose Admin or Cashier.';
    }
    if ($password !== '' && strlen($password) !== 8) {
        return 'Password must be 8 characters.';
    }
    if ($role === 'Admin' && $adminCount >= $limit) {
        return 'Only ' . $limit . ' admins are allowed.';
    }
    return '';
}

function checkPhoto($pdo, $photo, $module, $action, $who) {
    if ($photo === null || $photo === '') {
        return null;
    }
    if (preg_match('#^data:image/(png|jpeg);base64,#', $photo) && strlen($photo) < 7000000) {
        return $photo;
    }
    reject($pdo, $module, $action, "Photo upload failed for $who (not a JPG or PNG, or over 5 MB)", 'Photo must be a JPG or PNG, up to 5 MB.');
}

// "EARLY", "ON TIME" or "LATE" (the shift starts at 8:00 AM)
function loginStatus($time) {
    $minutes = (int)date('G', $time) * 60 + (int)date('i', $time);
    if ($minutes < 480) {
        return 'EARLY';
    }
    if ($minutes == 480) {
        return 'ON TIME';
    }
    return 'LATE';
}
// "EARLY", "ON TIME" or "O.T." (the shift ends at 5:00 PM)
function logoutStatus($time) {
    $minutes = (int)date('G', $time) * 60 + (int)date('i', $time);
    if ($minutes > 1020) {
        return 'O.T.';
    }
    if ($minutes == 1020) {
        return 'ON TIME';
    }
    return 'EARLY';
}

// ---------- GET ----------
if ($method === 'GET') {
    $user = requireLogin();

    // Login / logout history
    if (isset($_GET['sessions'])) {
        $id = strtoupper(trim($_GET['sessions']));
        if ($id === 'ALL' && $user['role'] !== 'Admin') {
            sendJson(["success" => false, "message" => "Only admins can see all history."], 403);
        }
        if ($id !== 'ALL' && $user['role'] !== 'Admin' && $id !== $user['employee_id']) {
            sendJson(["success" => false, "message" => "You can only see your own history."], 403);
        }
        $employeeId = ($id === 'ALL') ? null : $id;
        $stmt = $pdo->prepare(
            "WITH daily_bounds AS (
                SELECT
                    session_id,
                    employee_id,
                    login_at,
                    logout_at,
                    (login_at AT TIME ZONE 'Asia/Manila')::date AS work_date,
                    FIRST_VALUE(login_at) OVER (
                        PARTITION BY employee_id, (login_at AT TIME ZONE 'Asia/Manila')::date
                        ORDER BY login_at ASC
                    ) AS first_login_at,
                    LAST_VALUE(logout_at) OVER (
                        PARTITION BY employee_id, (login_at AT TIME ZONE 'Asia/Manila')::date
                        ORDER BY login_at ASC
                        ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING
                    ) AS last_logout_at,
                    BOOL_OR(logout_at IS NULL) OVER (
                        PARTITION BY employee_id, (login_at AT TIME ZONE 'Asia/Manila')::date
                    ) AS has_active_session
                FROM employee_sessions
                WHERE ($1::varchar IS NULL OR employee_id = $1)
            )
            SELECT
                session_id,
                employee_id,
                to_char(login_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') AS login_at,
                to_char(logout_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') AS logout_at,
                work_date::text AS work_date,
                CASE
                    WHEN login_at <> first_login_at THEN 'SHIFT CONT.'
                    WHEN (first_login_at AT TIME ZONE 'Asia/Manila')::time < TIME '07:50:00' THEN 'EARLY'
                    WHEN (first_login_at AT TIME ZONE 'Asia/Manila')::time <= TIME '08:05:00' THEN 'ON TIME'
                    ELSE 'LATE'
                END AS login_status,
                CASE
                    WHEN logout_at IS NULL THEN NULL
                    WHEN EXTRACT(EPOCH FROM (logout_at - login_at)) < 1 THEN 'AUTO-CLOSED'
                    WHEN has_active_session OR logout_at <> last_logout_at THEN 'MID-SHIFT'
                    WHEN (last_logout_at AT TIME ZONE 'Asia/Manila')::time < TIME '17:00:00' THEN 'EARLY OUT'
                    WHEN (last_logout_at AT TIME ZONE 'Asia/Manila')::time > TIME '17:30:00' THEN 'O.T.'
                    ELSE 'ON TIME'
                END AS logout_status,
                GREATEST(0, EXTRACT(EPOCH FROM (COALESCE(logout_at, NOW()) - login_at)))::integer AS seconds
            FROM daily_bounds
            ORDER BY login_at DESC"
        );
        $stmt->execute([$employeeId]);
        sendJson(["success" => true, "data" => $stmt->fetchAll(), "server_now" => gmdate('Y-m-d\TH:i:s\Z')]);
    }

    // Employee list (admin only)
    requireAdmin();
    $employees = [];
    foreach ($pdo->query("SELECT * FROM employees ORDER BY employee_id")->fetchAll() as $row) {
        $employees[$row['employee_id']] = makeEmployee($row);
    }
    // Number of orders and money sold today, for each employee
    $sql = "SELECT processed_by, COUNT(*) AS orders, SUM(total_amount) AS sales
            FROM sales WHERE created_at >= CURRENT_DATE AND created_at < CURRENT_DATE + 1 GROUP BY processed_by";
    foreach ($pdo->query($sql)->fetchAll() as $row) {
        $employees[$row['processed_by']]['orders'] = (int)$row['orders'];
        $employees[$row['processed_by']]['sales'] = (float)$row['sales'];
    }
    // Returned items are not counted as sales
    $sql = "SELECT s.processed_by, SUM(si.line_total) AS amount
            FROM sale_items si
            JOIN sales s ON s.sale_id = si.sale_id
            JOIN item_returns r ON r.sale_item_id = si.sale_item_id
            WHERE s.created_at >= CURRENT_DATE AND s.created_at < CURRENT_DATE + 1 AND r.outcome = 'Approved'
            GROUP BY s.processed_by";
    foreach ($pdo->query($sql)->fetchAll() as $row) {
        $employees[$row['processed_by']]['sales'] = $employees[$row['processed_by']]['sales'] - (float)$row['amount'];
    }
    sendJson(["success" => true, "data" => array_values($employees)]);
}

// ---------- POST: add an employee ----------
if ($method === 'POST') {
    requireAdmin();
    $in = getJsonInput();
    $name = trim(preg_replace('/\s+/', ' ', (string)($in['name'] ?? '')));
    $phone = trim((string)($in['phone'] ?? ''));
    $role = (string)($in['role'] ?? 'Cashier');
    $password = (string)($in['password'] ?? '');

    $error = checkEmployee($pdo, $name, $phone, $role, $password, null, $ADMIN_LIMIT);
    if ($error === '' && strlen($password) !== 8) {
        $error = 'Password must be 8 characters.';
    }
    $who = $name;
    if ($who === '') {
        $who = 'an employee';
    }
    if ($error !== '') {
        reject($pdo, 'Employee', 'Create', "Could not save $who: $error", $error);
    }
    $photo = checkPhoto($pdo, $in['photo'] ?? null, 'Employee', 'Create', $who);
    if ($phone === '') {
        $phone = null;
    }

    $pdo->beginTransaction();
    $stmt = $pdo->prepare(
        "CALL sp_create_employee(:name, :hash, :role, :phone, :photo, NULL)"
    );
    $stmt->execute([
        ':name' => $name, ':hash' => password_hash($password, PASSWORD_DEFAULT),
        ':role' => $role, ':phone' => $phone, ':photo' => $photo
    ]);
    $newId = (string)$stmt->fetchColumn();
    $stmt->closeCursor();
    writeAudit($pdo, 'Create', 'Employee', 'Added a new employee', '', $name . ' (' . $newId . ')');
    $pdo->commit();
    sendJson(["success" => true, "data" => makeEmployee(findEmployee($pdo, $newId))], 201);
}

// ---------- PUT ----------
if ($method === 'PUT') {
    $user = requireAdmin();
    $in = getJsonInput();
    $action = $in['action'] ?? 'edit';

    // Which employee? (an admin editing his or her own profile edits himself)
    $id = $in['id'] ?? '';
    if ($action === 'profile') {
        $id = $user['employee_id'];
    }
    $row = findEmployee($pdo, $id);
    if (!$row) {
        sendJson(["success" => false, "message" => "Employee not found."], 404);
    }

    // Pause or resume
    if ($action === 'pause' || $action === 'resume') {
        if ($action === 'pause' && $id === $user['employee_id']) {
            sendJson(["success" => false, "message" => "You can't pause your own account."], 400);
        }
        $active = ($action === 'resume');
        $pdo->beginTransaction();
        $pdo->prepare("CALL sp_set_employee_active(:id, :active)")
            ->execute([':active' => $active ? 'true' : 'false', ':id' => $id]);
        $word = 'Paused';
        $before = 'Active';
        if ($active) {
            $word = 'Resumed';
            $before = 'Paused';
        }
        writeAudit($pdo, 'Update', 'Employee', $word . ' ' . $row['full_name'] . ' (' . $id . ')', $before, $active ? 'Active' : 'Paused');
        $pdo->commit();
        sendJson(["success" => true, "data" => makeEmployee(findEmployee($pdo, $id))]);
    }

    // Edit (from the Employee page) or profile (from My Profile)
    $name = trim(preg_replace('/\s+/', ' ', (string)($in['name'] ?? '')));
    $phone = trim((string)($in['phone'] ?? ''));
    $role = (string)($in['role'] ?? $row['role']);
    if ($action === 'profile') {
        $role = $row['role']; // you cannot change your own role here
    }
    $password = (string)($in['password'] ?? '');
    $oldPassword = (string)($in['old_password'] ?? '');
    $isMe = ($id === $user['employee_id']);
    $roleChanged = ($role !== $row['role']);

    $error = checkEmployee($pdo, $name, $phone, $role, $password, $row, $ADMIN_LIMIT);
    if ($error === '' && $roleChanged && strlen($password) !== 8) {
        $error = 'Password must be 8 characters.'; // a new role needs a new password
    }
    // When you change your own password you must type the old one
    if ($error === '' && $password !== '' && $isMe && !$roleChanged && !password_verify($oldPassword, $row['password_hash'])) {
        $error = 'The previous password does not match.';
    }
    if ($error === '' && $isMe && $roleChanged) {
        $error = "You can't change your own role.";
    }
    if ($error !== '') {
        reject($pdo, 'Employee', 'Update', 'Could not save ' . ($name ?: 'an employee') . ': ' . $error, $error);
    }

    $photo = $row['photo_url'];
    if (array_key_exists('photo', $in)) {
        $photo = checkPhoto($pdo, $in['photo'], 'Employee', 'Update', $name);
    }
    $hash = $row['password_hash'];
    if ($password !== '') {
        $hash = password_hash($password, PASSWORD_DEFAULT);
    }
    $newPhone = $phone;
    if ($newPhone === '') {
        $newPhone = null;
    }

    $pdo->beginTransaction();
    $pdo->prepare(
        "CALL sp_update_employee(:id, :name, :role, :phone, :photo, :hash)"
    )->execute([
        ':id' => $id, ':name' => $name, ':phone' => $newPhone,
        ':role' => $role, ':photo' => $photo, ':hash' => $hash
    ]);

    $oldPhone = (string)$row['phone'];
    if ($oldPhone === '') {
        $oldPhone = 'None';
    }
    $showPhone = $phone;
    if ($showPhone === '') {
        $showPhone = 'None';
    }
    $oldPhoto = $row['photo_url'] ? 'Photo' : 'No photo';
    $newPhotoText = $oldPhoto;
    if ($photo !== $row['photo_url']) {
        $newPhotoText = $photo ? 'New photo' : 'No photo';
    }
    logChanges($pdo, 'Employee', $row['full_name'], [
        ['name', $row['full_name'], $name],
        ['contact number', $oldPhone, $showPhone],
        ['role', $row['role'], $role],
        ['photo', $oldPhoto, $newPhotoText]
    ]);
    if ($password !== '') {
        writeAudit($pdo, 'Update', 'Employee', 'Changed the password of ' . $row['full_name'], 'Old password', 'New password');
    }
    $pdo->commit();
    if ($isMe) {
        $_SESSION['full_name'] = $name;
    }
    sendJson(["success" => true, "data" => makeEmployee(findEmployee($pdo, $id))]);
}

sendJson(["success" => false, "message" => "Method not allowed"], 405);
