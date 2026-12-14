<?php
// api/auth/logout.php
require_once __DIR__ . '/../config/db.php';

if ($_SERVER['REQUEST_METHOD'] !== 'POST') sendJson(["success" => false, "message" => "Method not allowed"], 405);

if (!empty($_SESSION['session_id'])) {
    getDB()->prepare("CALL sp_end_employee_session(:sid, :emp)")
           ->execute([':sid' => $_SESSION['session_id'], ':emp' => $_SESSION['employee_id']]);
}
$_SESSION = [];
$params = session_get_cookie_params();
setcookie(session_name(), '', [
    'expires'  => time() - 42000,
    'path'     => $params['path'],
    'domain'   => $params['domain'],
    'secure'   => $params['secure'],
    'httponly' => true,
    'samesite' => $params['samesite'] ?? 'Lax',
]);
session_destroy();
sendJson(["success" => true, "message" => "Logged out"]);
