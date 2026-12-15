<?php
// api/backup/download.php  (admin only, POST)
//   {"format":"dump"}  (default) pg_dump custom format (-F c). Restore it with pg_restore.
//   {"format":"xlsx"}  an Excel workbook, one sheet per table (data only, cannot restore the database).
require_once __DIR__ . '/../config/db.php';

if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
    sendJson(["success" => false, "message" => "Method not allowed"], 405);
}

$user = requireAdmin();
$pdo = getDB();
$input = getJsonInput();
$format = (($input['format'] ?? '') === 'xlsx') ? 'xlsx' : 'dump';
session_write_close();   // do not block the admin's other requests while the backup runs
@set_time_limit(0);      // a big database can take a while
@ini_set('memory_limit', '256M');

// ---------- Excel ----------
if ($format === 'xlsx') {
    require_once __DIR__ . '/xlsx_export.php';

    $tmp = tempnam(sys_get_temp_dir(), 'bne_');
    register_shutdown_function(function () use ($tmp) { @unlink($tmp); });

    try {
        $rowCount = buildXlsxBackup($pdo, $tmp);
    } catch (Throwable $e) {
        error_log('[BnE] excel backup failed: ' . $e->getMessage());
        try {
            writeAudit($pdo, 'Create', 'Backup', 'Excel export failed', '', 'Not saved', 'Failed');
        } catch (Exception $e2) {
            error_log('[BnE] could not write audit: ' . $e2->getMessage());
        }
        sendJson(["success" => false, "message" => "Excel export failed. Check the server error log."], 500);
    }

    $size = filesize($tmp);
    try {
        writeAudit($pdo, 'Create', 'Backup',
            'Downloaded an Excel export (' . number_format($rowCount) . ' rows, ' . round($size / 1048576, 1) . ' MB)',
            '', 'bne_export.xlsx');
    } catch (Exception $e) {
        error_log('[BnE] could not write audit: ' . $e->getMessage());
    }

    $filename = 'bne_export_' . date('Y-m-d_His') . '.xlsx';
    header_remove('Content-Type');
    header('Content-Type: application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    header('Content-Disposition: attachment; filename="' . $filename . '"');
    header('Content-Length: ' . $size);
    readfile($tmp);
    exit;
}

// ---------- pg_dump ----------
$pgDump = getenv('PG_DUMP_PATH');
if ($pgDump === false || $pgDump === '') {
    $pgDump = 'pg_dump';
    if (PHP_OS_FAMILY === 'Windows') {
        $programDirs = array_unique(array_filter([
            getenv('ProgramW6432'),
            getenv('ProgramFiles'),
            getenv('ProgramFiles(x86)'),
        ]));
        $candidates = [];
        foreach ($programDirs as $programDir) {
            $matches = glob(
                rtrim($programDir, "\\/") . DIRECTORY_SEPARATOR . 'PostgreSQL' .
                DIRECTORY_SEPARATOR . '*' . DIRECTORY_SEPARATOR . 'bin' .
                DIRECTORY_SEPARATOR . 'pg_dump.exe'
            );
            if ($matches !== false) {
                $candidates = array_merge($candidates, $matches);
            }
        }
        if ($candidates) {
            usort($candidates, static function ($a, $b) {
                return strnatcasecmp($b, $a);
            });
            $pgDump = $candidates[0];
        }
    }
}
$dbName = getenv('DB_NAME') ?: 'bne_db';

// Settings for pg_dump (the password is never put on the command line)
$env = array_merge(getenv(), [
    'PGHOST'     => getenv('DB_HOST') ?: 'localhost',
    'PGPORT'     => getenv('DB_PORT') ?: '5432',
    'PGUSER'     => getenv('BACKUP_DB_USER') ?: (getenv('DB_USER') ?: 'postgres'),
    'PGPASSWORD' => getenv('BACKUP_DB_PASS') ?: (string)getenv('DB_PASS'),
    'PGSSLMODE'  => getenv('DB_SSLMODE') ?: 'prefer',
]);

// Write to a temporary file first, so a failed dump is never sent as a broken download
$tmp = tempnam(sys_get_temp_dir(), 'bne_');
register_shutdown_function(function () use ($tmp) { @unlink($tmp); });

// Arguments are passed as an array: no shell is involved, so no command injection
$command = [$pgDump, '-F', 'c', '-d', $dbName, '-f', $tmp];
$pipes = [];
$proc = proc_open($command, [1 => ['pipe', 'w'], 2 => ['pipe', 'w']], $pipes, null, $env);

if (!is_resource($proc)) {
    error_log('[BnE] backup: could not start pg_dump (check PG_DUMP_PATH)');
    sendJson(["success" => false, "message" => "Backup could not be started on the server."], 500);
}
fclose($pipes[1]);
$stderr = stream_get_contents($pipes[2]);
fclose($pipes[2]);
$exitCode = proc_close($proc);

if ($exitCode !== 0 || !is_file($tmp) || filesize($tmp) === 0) {
    error_log('[BnE] backup failed (exit ' . $exitCode . '): ' . $stderr);
    try {
        writeAudit($pdo, 'Create', 'Backup', 'Database backup failed', '', 'Not saved', 'Failed');
    } catch (Exception $e) {
        error_log('[BnE] could not write audit: ' . $e->getMessage());
    }
    sendJson(["success" => false, "message" => "Backup failed. Check the server error log."], 500);
}

$size = filesize($tmp);
try {
    writeAudit($pdo, 'Create', 'Backup', 'Downloaded a database backup (' . round($size / 1048576, 1) . ' MB)', '', 'bne_backup.dump');
} catch (Exception $e) {
    error_log('[BnE] could not write audit: ' . $e->getMessage());
}

$filename = 'bne_backup_' . date('Y-m-d_His') . '.dump';
header_remove('Content-Type');
header('Content-Type: application/octet-stream');
header('Content-Disposition: attachment; filename="' . $filename . '"');
header('Content-Length: ' . $size);
readfile($tmp);
exit;