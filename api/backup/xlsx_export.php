<?php
// api/backup/xlsx_export.php
// Builds an .xlsx workbook with no extra library (needs the PHP "zip" extension).
// Rows are read from the database in batches with a cursor, so memory stays small
// even with a million sold lines.
//
// Left out on purpose: password hashes, photos (a cell holds 32,767 characters at most)
// and receipt tokens (they open the public receipt page).

const XLSX_SHEET_ROWS = 1000000;   // Excel allows 1,048,576 rows per sheet; stay under it
const XLSX_BATCH = 5000;

// Sheet name => [table, columns, order by]
function xlsxTables() {
    return [
        'employees' => ['employees',
            ['employee_id', 'full_name', 'username', 'role', 'phone', 'is_active', 'created_at'], 'employee_id'],
        'employee_sessions' => ['employee_sessions',
            ['session_id', 'employee_id', 'login_at', 'logout_at', 'duration_minutes', 'attendance_label'], 'session_id'],
        'items' => ['items',
            ['item_id', 'sku', 'item_name', 'price_tier', 'tier_code', 'retail_price', 'wholesale_price',
             'wholesale_min_qty', 'discount_percent', 'stock_qty', 'low_stock_threshold', 'warranty_days',
             'is_deleted', 'updated_at'], 'item_id'],
        'sales' => ['sales',
            ['sale_id', 'receipt_no', 'register_no', 'processed_by', 'subtotal', 'discount_amount', 'vat_amount',
             'total_amount', 'payment_method', 'amount_received', 'change_amount', 'payment_ref', 'created_at'], 'sale_id'],
        'sale_items' => ['sale_items',
            ['sale_item_id', 'sale_id', 'item_id', 'price_tier', 'quantity', 'unit_price', 'discount_percent',
             'line_total', 'purchase_date', 'warranty_start_date', 'warranty_duration_days', 'warranty_end'], 'sale_item_id'],
        'item_returns' => ['item_returns',
            ['return_id', 'sale_item_id', 'processed_by', 'return_qty', 'reason', 'restock_item', 'outcome',
             'returned_at'], 'return_id'],
        'stock_movements' => ['stock_movements',
            ['movement_id', 'item_id', 'employee_id', 'movement_type', 'qty_change', 'stock_before', 'stock_after',
             'notes', 'created_at'], 'movement_id'],
        'audit_logs' => ['audit_logs',
            ['audit_id', 'action_type', 'module_name', 'details', 'before_value', 'after_value', 'status',
             'changed_by', 'created_at'], 'audit_id'],
        'archived_sales' => ['archived_sales',
            ['sale_id', 'receipt_no', 'register_no', 'processed_by', 'total_amount', 'payment_method',
             'sale_created_at', 'archived_at'], 'sale_id'],
    ];
}

function xlsxColName($i) {            // 0 = A, 25 = Z, 26 = AA
    $name = '';
    $i++;
    while ($i > 0) {
        $m = ($i - 1) % 26;
        $name = chr(65 + $m) . $name;
        $i = intdiv($i - 1, 26);
    }
    return $name;
}

function xlsxText($value) {
    $value = mb_substr((string)$value, 0, 32767, 'UTF-8');
    $clean = preg_replace('/[^\x{9}\x{A}\x{D}\x{20}-\x{D7FF}\x{E000}-\x{FFFD}]/u', '', $value);
    if ($clean === null) {
        $clean = '';
    }
    return htmlspecialchars($clean, ENT_XML1 | ENT_QUOTES, 'UTF-8');
}

// Text is always saved as a text cell, so Excel never runs a value such as "=1+1" as a formula.
function xlsxCell($ref, $v, $style) {
    $s = $style ? ' s="1"' : '';
    if ($v === null) {
        return '';
    }
    if (is_bool($v)) {
        return '<c r="' . $ref . '"' . $s . ' t="b"><v>' . ($v ? 1 : 0) . '</v></c>';
    }
    // plain numbers only; "09171234567" (leading zero) stays text
    if (is_int($v) || is_float($v) || (is_string($v) && preg_match('/^-?(0|[1-9][0-9]{0,14})(\.[0-9]+)?$/', $v))) {
        return '<c r="' . $ref . '"' . $s . '><v>' . $v . '</v></c>';
    }
    return '<c r="' . $ref . '"' . $s . ' t="inlineStr"><is><t xml:space="preserve">' . xlsxText($v) . '</t></is></c>';
}

class XlsxSheet {
    public $file;
    public $rows = 0;      // includes the header row
    private $fh;

    public function __construct($file, array $headers) {
        $this->file = $file;
        $this->fh = fopen($file, 'wb');
        fwrite($this->fh, '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            . '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
            . '<sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>'
            . '<sheetData>');
        $this->addRow($headers, true);
    }

    public function addRow(array $values, $header = false) {
        $this->rows++;
        $r = $this->rows;
        $xml = '<row r="' . $r . '">';
        $c = 0;
        foreach ($values as $v) {
            $xml .= xlsxCell(xlsxColName($c) . $r, $v, $header);
            $c++;
        }
        fwrite($this->fh, $xml . '</row>');
    }

    public function close() {
        fwrite($this->fh, '</sheetData></worksheet>');
        fclose($this->fh);
    }
}

// Read-only connection: the bne_backup login when it is configured, otherwise the normal one.
function xlsxReadConnection($fallback) {
    $user = getenv('BACKUP_DB_USER');
    if (!$user) {
        return $fallback;
    }
    $dsn = sprintf('pgsql:host=%s;port=%s;dbname=%s;sslmode=%s',
        getenv('DB_HOST') ?: 'localhost', getenv('DB_PORT') ?: '5432',
        getenv('DB_NAME') ?: 'bne_db', getenv('DB_SSLMODE') ?: 'prefer');
    $pdo = new PDO($dsn, $user, (string)getenv('BACKUP_DB_PASS'), [
        PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
        PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
    ]);
    $pdo->exec("SET TIME ZONE 'Asia/Manila'");
    return $pdo;
}

// Writes the workbook to $outFile. Returns the number of data rows exported.
function buildXlsxBackup($fallbackPdo, $outFile) {
    if (!class_exists('ZipArchive')) {
        throw new RuntimeException('The PHP zip extension is not installed.');
    }
    $pdo = xlsxReadConnection($fallbackPdo);
    $workDir = sys_get_temp_dir();
    $sheetFiles = [];      // [sheet name, temp file]
    $written = 0;

    try {
        // About sheet
        $about = new XlsxSheet($f = tempnam($workDir, 'bnx_'), ['About this file', '']);
        $sheetFiles[] = ['About', $f];
        $about->addRow(['Exported at', date('Y-m-d H:i:s') . ' (Asia/Manila)']);
        $about->addRow(['Contents', 'Data only. Password hashes, photos and receipt tokens are not included.']);
        $about->addRow(['Restore', 'This file cannot restore the database. Use the .dump backup for that.']);
        $about->addRow(['Large tables', 'A table with more than ' . XLSX_SHEET_ROWS . ' rows continues on the next sheet (name_2, name_3 ...).']);
        $about->close();

        $pdo->beginTransaction();   // a cursor needs a transaction; also gives one consistent snapshot
        foreach (xlsxTables() as $name => $def) {
            list($table, $columns, $orderBy) = $def;
            $part = 1;
            $sheetName = $name;
            $sheet = new XlsxSheet($f = tempnam($workDir, 'bnx_'), $columns);
            $sheetFiles[] = [$sheetName, $f];

            $pdo->exec('DECLARE bne_cur NO SCROLL CURSOR FOR SELECT ' . implode(', ', $columns)
                . ' FROM ' . $table . ' ORDER BY ' . $orderBy);
            while (true) {
                $rows = $pdo->query('FETCH ' . XLSX_BATCH . ' FROM bne_cur')->fetchAll(PDO::FETCH_NUM);
                if (!$rows) {
                    break;
                }
                foreach ($rows as $row) {
                    if ($sheet->rows >= XLSX_SHEET_ROWS) {
                        $sheet->close();
                        $part++;
                        $sheetName = $name . '_' . $part;
                        $sheet = new XlsxSheet($f = tempnam($workDir, 'bnx_'), $columns);
                        $sheetFiles[] = [$sheetName, $f];
                    }
                    $sheet->addRow($row);
                    $written++;
                }
            }
            $sheet->close();
            $pdo->exec('CLOSE bne_cur');
        }
        $pdo->commit();

        // Pack everything into the .xlsx zip
        $zip = new ZipArchive();
        if ($zip->open($outFile, ZipArchive::CREATE | ZipArchive::OVERWRITE) !== true) {
            throw new RuntimeException('Could not create the zip file.');
        }
        $n = count($sheetFiles);
        $types = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            . '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
            . '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
            . '<Default Extension="xml" ContentType="application/xml"/>'
            . '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
            . '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>';
        $sheetsXml = '';
        $rels = '';
        foreach ($sheetFiles as $i => $sf) {
            $id = $i + 1;
            $label = substr(preg_replace('/[\\\\\/\?\*\[\]:]/', '_', $sf[0]), 0, 31);
            $types .= '<Override PartName="/xl/worksheets/sheet' . $id . '.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>';
            $sheetsXml .= '<sheet name="' . htmlspecialchars($label, ENT_XML1) . '" sheetId="' . $id . '" r:id="rId' . $id . '"/>';
            $rels .= '<Relationship Id="rId' . $id . '" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet' . $id . '.xml"/>';
            $zip->addFile($sf[1], 'xl/worksheets/sheet' . $id . '.xml');
        }
        $rels .= '<Relationship Id="rId' . ($n + 1) . '" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>';
        $types .= '</Types>';

        $zip->addFromString('[Content_Types].xml', $types);
        $zip->addFromString('_rels/.rels', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            . '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            . '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>');
        $zip->addFromString('xl/workbook.xml', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            . '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
            . '<sheets>' . $sheetsXml . '</sheets></workbook>');
        $zip->addFromString('xl/_rels/workbook.xml.rels', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            . '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' . $rels . '</Relationships>');
        $zip->addFromString('xl/styles.xml', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            . '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
            . '<fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font></fonts>'
            . '<fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>'
            . '<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>'
            . '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
            . '<cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
            . '<xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/></cellXfs></styleSheet>');
        if (!$zip->close()) {
            throw new RuntimeException('Could not finish the zip file.');
        }
        return $written;
    } finally {
        if ($pdo->inTransaction()) {
            $pdo->rollBack();
        }
        foreach ($sheetFiles as $sf) {
            @unlink($sf[1]);   // the zip is closed (or failed) by now
        }
    }
}
