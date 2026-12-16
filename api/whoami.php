<?php
require_once __DIR__ . '/config/db.php';
requireAdmin();
$pdo = getDB();
sendJson([
  'server' => $pdo->query("SELECT inet_server_addr()")->fetchColumn(),
  'in_recovery' => $pdo->query("SELECT pg_is_in_recovery()")->fetchColumn()
]);