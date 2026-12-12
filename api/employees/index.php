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

// Next Employee ID: EMP-001, EMP-002, ... (paused employees keep their ID, so numbers are never reused)
function nextEmployeeId($pdo) {
    $biggest = 0;
    foreach ($pdo->query("SELECT employee_id FROM employees")->fetchAll() as $row) {
        $number = (int)substr($row['employee_id'], 4);
        if ($number > $biggest) {
            $biggest = $number;
        }
    }
    return 'EMP-' . str_pad($biggest + 1, 3, '0', STR_PAD_LEFT);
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
        if ($user['role'] !== 'Admin' && $id !== $user['employee_id']) {
            sendJson(["success" => false, "message" => "You can only see your own history."], 403);
        }
        $stmt = $pdo->prepare("SELECT login_at, logout_at FROM employee_sessions WHERE employee_id = :id ORDER BY login_at DESC LIMIT 200");
        $stmt->execute([':id' => $id]);
        $list = [];
        foreach ($stmt->fetchAll() as $row) {
            $login = strtotime($row['login_at']);
            $item = ['login_at' => $row['login_at'], 'logout_at' => $row['logout_at'], 'login_status' => loginStatus($login),
                     'logout_status' => null, 'seconds' => time() - $login];
            if ($row['logout_at'] !== null) {
                $logout = strtotime($row['logout_at']);
                $item['logout_status'] = logoutStatus($logout);
                $item['seconds'] = $logout - $login;
            }
            $list[] = $item;
        }
        sendJson(["success" => true, "data" => $list]);
    }

    // Employee list (admin only)
    requireAdmin();
    $employees = [];
    foreach ($pdo->query("SELECT * FROM employees ORDER BY employee_id")->fetchAll() as $row) {
        $employees[$row['employee_id']] = makeEmployee($row);
    }
    // Number of orders and money sold today, for each employee
    $sql = "SELECT processed_by, COUNT(*) AS orders, SUM(total_amount) AS sales
            FROM sales WHERE DATE(created_at) = CURRENT_DATE GROUP BY processed_by";
    foreach ($pdo->query($sql)->fetchAll() as $row) {
        $employees[$row['processed_by']]['orders'] = (int)$row['orders'];
        $employees[$row['processed_by']]['sales'] = (float)$row['sales'];
    }
    // Returned items are not counted as sales
    $sql = "SELECT s.processed_by, SUM(si.line_total) AS amount
            FROM sale_items si
            JOIN sales s ON s.sale_id = si.sale_id
            JOIN item_returns r ON r.sale_item_id = si.sale_item_id
            WHERE DATE(s.created_at) = CURRENT_DATE AND r.outcome = 'Approved'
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

    $newId = nextEmployeeId($pdo);
    $pdo->beginTransaction();
    $sql = "INSERT INTO employees (employee_id, full_name, username, password_hash, role, phone, photo_url)
            VALUES (:id, :name, :username, :hash, :role, :phone, :photo)";
    $pdo->prepare($sql)->execute([
        ':id' => $newId, ':name' => $name, ':username' => strtolower($newId), ':hash' => password_hash($password, PASSWORD_DEFAULT),
        ':role' => $role, ':phone' => $phone, ':photo' => $photo
    ]);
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
        $pdo->prepare("UPDATE employees SET is_active = :a WHERE employee_id = :id")->execute([':a' => $active ? 'true' : 'false', ':id' => $id]);
        if (!$active) {
            // a paused employee is logged out
            $pdo->prepare("UPDATE employee_sessions SET logout_at = NOW() WHERE employee_id = :id AND logout_at IS NULL")->execute([':id' => $id]);
        }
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
    $sql = "UPDATE employees SET full_name = :name, phone = :phone, role = :role, photo_url = :photo, password_hash = :hash
            WHERE employee_id = :id";
    $pdo->prepare($sql)->execute([':name' => $name, ':phone' => $newPhone, ':role' => $role, ':photo' => $photo, ':hash' => $hash, ':id' => $id]);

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
