<?php
// Run this from the terminal (not from the browser):
//   php tools/create_admin.php "Full Name" "password8"
// It creates the first Admin account. The password must be exactly 8 characters.
// It uses the DB_HOST, DB_PORT, DB_NAME, DB_USER and DB_PASS environment variables.

if (PHP_SAPI !== 'cli') {
    exit('Run this file from the terminal.');
}
$name = $argv[1] ?? '';
$password = $argv[2] ?? '';
if ($name === '' || strlen($password) !== 8) {
    exit("Usage: php tools/create_admin.php \"Full Name\" \"password8\"   (password = 8 characters)\n");
}

$host = getenv('DB_HOST') ?: 'localhost';
$port = getenv('DB_PORT') ?: '5432';
$dbname = getenv('DB_NAME') ?: 'BnE_db';
$sslmode = getenv('DB_SSLMODE') ?: 'prefer';
$pdo = new PDO("pgsql:host=$host;port=$port;dbname=$dbname;sslmode=$sslmode",
               getenv('DB_USER') ?: 'postgres', getenv('DB_PASS') ?: '');
$pdo->setAttribute(PDO::ATTR_ERRMODE, PDO::ERRMODE_EXCEPTION);

// Find the next Employee ID (EMP-001, EMP-002, ...)
$biggest = 0;
foreach ($pdo->query("SELECT employee_id FROM employees")->fetchAll() as $row) {
    $number = (int)substr($row['employee_id'], 4);
    if ($number > $biggest) {
        $biggest = $number;
    }
}
$id = 'EMP-' . str_pad($biggest + 1, 3, '0', STR_PAD_LEFT);

$sql = "INSERT INTO employees (employee_id, full_name, username, password_hash, role)
        VALUES (:id, :name, :username, :hash, 'Admin')";
$pdo->prepare($sql)->execute([':id' => $id, ':name' => $name, ':username' => strtolower($id),
                              ':hash' => password_hash($password, PASSWORD_DEFAULT)]);
echo "Created admin $id. Log in with the ID $id and your password.\n";
