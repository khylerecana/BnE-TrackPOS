<?php
// api/auth/login.php
// The browser sends: identifier (Employee ID), secret (password), role ("Admin" or "Cashier")
require_once __DIR__ . '/../config/db.php';

if ($_SERVER['REQUEST_METHOD'] === 'GET') {
    $user = requireLogin();
    $pdo = getDB();
    $stmt = $pdo->prepare("SELECT * FROM employees WHERE employee_id = :id");
    $stmt->execute([':id' => $user['employee_id']]);
    $employee = $stmt->fetch();

    if (!$employee || !$employee['is_active']) {
        $_SESSION = [];
        session_destroy();
        sendJson(["success" => false, "message" => "Please log in first."], 401);
    }

    unset($employee['password_hash']);
    sendJson(["success" => true, "user" => $employee]);
}

if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
    sendJson(["success" => false, "message" => "Method not allowed"], 405);
}

$pdo = getDB();
$input = getJsonInput();

$id = strtoupper(trim($input['identifier'] ?? ''));
$password = (string)($input['secret'] ?? '');
$tab = 'Cashier';
if (($input['role'] ?? '') === 'Admin') {
    $tab = 'Admin';
}

// Saves a failed login in the audit log (the typed password is never saved), then stops.
function loginFail($pdo, $tab, $id, $employee, $message, $code) {
    $details = "Failed " . strtolower($tab) . " login for " . $id . ": " . $message;
    $who = null;
    if ($employee) {
        $who = $employee['employee_id'];
    }
    $sql = "INSERT INTO audit_logs (action_type, module_name, details, before_value, after_value, status, changed_by)
            VALUES ('Login', 'Employee', :details, '', 'Access denied', 'Failed', :who)";
    $pdo->prepare($sql)->execute([':details' => $details, ':who' => $who]);
    sleep(1); // a short pause makes password guessing slower
    sendJson(["success" => false, "message" => $message], $code);
}

if ($id === '') {
    loginFail($pdo, $tab, 'no ID', null, 'Enter your Employee ID.', 400);
}
if (strlen($password) !== 8) {
    loginFail($pdo, $tab, $id, null, 'Password must be 8 characters.', 400);
}

// Find the employee by Employee ID (or username)
$stmt = $pdo->prepare("SELECT * FROM employees WHERE UPPER(employee_id) = :id OR UPPER(username) = :id");
$stmt->execute([':id' => $id]);
$employee = $stmt->fetch();

// One message for "ID not found" and "wrong password", so nobody can find out which IDs exist
if (!$employee || !password_verify($password, $employee['password_hash'])) {
    loginFail($pdo, $tab, $id, $employee, 'Wrong ID or password.', 401);
}
if ($employee['role'] !== $tab) {
    if ($employee['role'] === 'Admin') {
        loginFail($pdo, $tab, $id, $employee, 'This ID is an admin. Use the Admin tab.', 403);
    }
    loginFail($pdo, $tab, $id, $employee, 'This ID is a cashier. Use the Cashier tab.', 403);
}
if (!$employee['is_active']) {
    loginFail($pdo, $tab, $id, $employee, 'This account is paused. Ask an admin to resume it.', 403);
}

// Close a shift that was left open, then start a new one
$pdo->prepare("UPDATE employee_sessions SET logout_at = NOW() WHERE employee_id = :e AND logout_at IS NULL")
    ->execute([':e' => $employee['employee_id']]);
$stmt = $pdo->prepare("INSERT INTO employee_sessions (employee_id, login_at) VALUES (:e, NOW()) RETURNING session_id");
$stmt->execute([':e' => $employee['employee_id']]);
$sessionId = $stmt->fetchColumn();

// Remember who is logged in (PHP session)
session_regenerate_id(true);
$_SESSION['employee_id'] = $employee['employee_id'];
$_SESSION['full_name'] = $employee['full_name'];
$_SESSION['role'] = $employee['role'];
$_SESSION['session_id'] = $sessionId;

// Send the user's details back (never the password)
unset($employee['password_hash']);
$employee['session_id'] = (int)$sessionId;
sendJson(["success" => true, "user" => $employee]);
