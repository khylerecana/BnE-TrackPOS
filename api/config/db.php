<?php
// api/config/db.php  -- shared bootstrap: headers, session, DB, auth + audit helpers
$isHttps = (!empty($_SERVER['HTTPS']) && $_SERVER['HTTPS'] !== 'off')
        || (($_SERVER['HTTP_X_FORWARDED_PROTO'] ?? '') === 'https');
$allowedOrigin = rtrim(getenv('ALLOWED_ORIGIN') ?: '', '/');

if (session_status() === PHP_SESSION_NONE) {
    session_set_cookie_params([
        'lifetime' => 0,
        'path'     => '/',
        'secure'   => $isHttps,
        'httponly' => true,
        'samesite' => ($allowedOrigin !== '' && $isHttps) ? 'None' : 'Lax',
    ]);
    session_start();
}

date_default_timezone_set('Asia/Manila');

// Same-origin deployment (recommended): leave ALLOWED_ORIGIN unset, no CORS headers are sent.
// Frontend on another domain (e.g. GitHub Pages): set ALLOWED_ORIGIN=https://you.github.io
header("Content-Type: application/json; charset=UTF-8");
header("X-Content-Type-Options: nosniff");
header("Cache-Control: no-store");
if ($allowedOrigin !== '') {
    header("Access-Control-Allow-Origin: $allowedOrigin");
    header("Access-Control-Allow-Credentials: true");
    header("Access-Control-Allow-Methods: GET, POST, PUT, DELETE, OPTIONS");
    header("Access-Control-Allow-Headers: Content-Type");
    header("Vary: Origin");
}
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'OPTIONS') { http_response_code(204); exit; }

function sendJson($payload, $statusCode = 200) {
    http_response_code($statusCode);
    echo json_encode($payload, JSON_UNESCAPED_UNICODE | JSON_PARTIAL_OUTPUT_ON_ERROR);
    exit;
}

// Never leak SQL / stack traces to the browser
set_exception_handler(function ($e) {
    error_log('[BnE] ' . $e->getMessage() . ' @ ' . $e->getFile() . ':' . $e->getLine());
    sendJson(["success" => false, "message" => "Something went wrong on the server."], 500);
});

function getDB() {
    static $pdo = null;
    if ($pdo instanceof PDO) {
        return $pdo;
    }

    $dbPass = getenv('DB_PASS');
    if ($dbPass === false || $dbPass === '') {
        error_log('[BnE] DB connection failed: DB_PASS is not configured');
        // deployment error mess not user error
        sendJson(["success" => false, "code" => "DATABASE_UNAVAILABLE", 
                  "message" => "Database password is not configured."], 500);
    }

    $host    = getenv('DB_HOST') ?: 'localhost';
    $port    = getenv('DB_PORT') ?: '5432';
    $dbname  = getenv('DB_NAME') ?: 'bne_db';
    $sslmode = getenv('DB_SSLMODE') ?: 'prefer';

    $dsn = "pgsql:host={$host};port={$port};dbname={$dbname};sslmode={$sslmode};connect_timeout=3;target_session_attrs=read-write";

    try {
        $pdo = new PDO($dsn, getenv('DB_USER') ?: 'postgres', $dbPass, [
            PDO::ATTR_ERRMODE            => PDO::ERRMODE_EXCEPTION,
            PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
        ]);
        $pdo->exec("SET TIME ZONE 'Asia/Manila'");
        // Tell the database who is logged in. The triggers in database/BnE_db_triggers.sql
        // save this ID as "changed_by" in db_audit_trail.
        $pdo->prepare("SELECT set_config('bne.employee_id', :e, false)")
            ->execute([':e' => (string)($_SESSION['employee_id'] ?? '')]);
        return $pdo;
    } catch (PDOException $e) {
        error_log('[BnE] DB connect failed: ' . $e->getMessage());
        // deployment error mess not user error
        sendJson(["success" => false, "code" => "DATABASE_UNAVAILABLE",
                  "message" => "Database connection failed."], 500);
    }
}

function getJsonInput() {
    $data = json_decode(file_get_contents("php://input"), true);
    return is_array($data) ? $data : [];
}

// ---- auth helpers ---------------------------------------------------------
function requireLogin() {
    $timeout = 30 * 60; // 30 minutes

    if (
        isset($_SESSION['last_activity'])
        && time() - $_SESSION['last_activity'] > $timeout
    ) {
        $_SESSION = [];
        session_destroy();
        sendJson(["success" => false, "message" => "Session expired."], 401);
    }

    if (empty($_SESSION['employee_id'])) {
        sendJson(["success" => false, "message" => "Please log in first."], 401);
    }

    $_SESSION['last_activity'] = time();

    return [
        'employee_id' => $_SESSION['employee_id'],
        'full_name'   => $_SESSION['full_name'] ?? '',
        'role'        => $_SESSION['role'] ?? '',
        'register_no' => $_SESSION['register_no'] ?? 'Register 1',
    ];
}
function requireAdmin() {
    $u = requireLogin();
    if (strcasecmp($u['role'], 'Admin') !== 0) {
        sendJson(["success" => false, "message" => "Admin access only."], 403);
    }
    return $u;
}

// ---- audit helper (audit_logs is protected from UPDATE/DELETE by a trigger) ----
function writeAudit($pdo, $action, $module, $details,
                    $before = null, $after = null, $status = 'Success') {
    $pdo->prepare("CALL sp_write_audit(:a, :m, :d, :b, :af, :s, :by)")
        ->execute([':a' => $action, ':m' => $module, ':d' => $details, ':b' => $before,
                   ':af' => $after, ':s' => $status, ':by' => $_SESSION['employee_id'] ?? null]);
}

function money($n) { return '₱' . number_format($n, 2); }


// ---- shared helpers for validation + audit ----------------------------------------

// Lower-cases a text and removes spaces and symbols, so
// "Solar Panel Kit 5kW" and "solar-panel kit 5 kW" count as the same name.
function norm($text) {
    return strtolower(preg_replace('/[^\p{L}\p{N}]/u', '', $text));
}

// Saves a rejected attempt in the audit log (shows as "Failed" on the Audit page).
function auditFailed($pdo, $action, $module, $details) {
    try {
        writeAudit($pdo, $action, $module, $details, '', 'Not saved', 'Failed');
    } catch (Exception $e) {
        error_log('[BnE] could not write audit: ' . $e->getMessage());
    }
}

// Saves the failure in the audit log, then sends the message to the browser and stops.
function reject($pdo, $module, $action, $details, $message, $code = 400) {
    if ($pdo->inTransaction()) {
        $pdo->rollBack();
    }
    auditFailed($pdo, $action, $module, $details);
    sendJson(["success" => false, "message" => $message], $code);
}

// Saves one "Update" audit row for every field that really changed.
// $changes looks like: [ ['price', '₱100.00', '₱120.00'], ['stock', '5 pcs', '5 pcs'] ]
function logChanges($pdo, $module, $who, $changes) {
    foreach ($changes as $c) {
        $label = $c[0];
        $before = (string)$c[1];
        $after = (string)$c[2];
        if ($before !== $after) {
            writeAudit($pdo, 'Update', $module, "Changed the $label of $who", $before, $after);
        }
    }
}

// The order number of the next sale: 1001, 1002, 1003 ...
function nextOrderNo($pdo) {
    $last = $pdo->query("SELECT MAX(CAST(receipt_no AS INTEGER)) FROM sales")->fetchColumn();
    if (!$last) {
        return 1001;
    }
    return (int)$last + 1;
}

// Turns a number of days into easy words: 365 = "1 year", 150 = "5 months", 7 = "1 week", 3 = "3 days".
// It uses the biggest unit that fits the days exactly (1 year = 365 days, 1 month = 30 days, 1 week = 7 days).
// (The same rule is in warLabel() in js/app.js, so the screen and the server always say the same thing.)
function warrantyLabel($days) {
    $days = (int)$days;
    if ($days <= 0) {
        return 'No warranty';
    }
    $units = [['year', 365], ['month', 30], ['week', 7]];
    foreach ($units as $unit) {
        if ($days % $unit[1] === 0) {
            $count = intdiv($days, $unit[1]);
            return $count . ' ' . $unit[0] . ($count === 1 ? '' : 's');
        }
    }
    return $days . ($days === 1 ? ' day' : ' days');
}