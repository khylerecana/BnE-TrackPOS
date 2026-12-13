<?php
// api/items/index.php
//   GET              list of all items (everyone who is logged in)
//   GET ?audits=ID   stock counts of one item (admin)
//   POST             add an item (admin)
//   PUT              edit an item, count stock, or set a clearance discount (admin)
//   DELETE ?item_id= delete an item (admin)
require_once __DIR__ . '/../config/db.php';

$pdo = getDB();
$method = $_SERVER['REQUEST_METHOD'];

// ---------- helper functions ----------

function fail($message, $code = 404) {
    sendJson(["success" => false, "message" => $message], $code);
}

// The columns we send to the browser. (Friendly short names are used on the screen.)
$ITEM_COLUMNS = "item_id, sku, item_name, price_tier, tier_code, retail_price, wholesale_price,
                 wholesale_min_qty, discount_percent, stock_qty, warranty_months, photo_url";

// Turns one database row into the shape the screen uses.
function makeItem($row) {
    $item = [];
    $item['item_id'] = (int)$row['item_id'];
    $item['eqm'] = 'EQM-' . str_pad($row['item_id'], 3, '0', STR_PAD_LEFT);
    $item['tierId'] = $row['tier_code'];
    $item['model'] = $row['sku'];
    $item['name'] = $row['item_name'];
    $item['cat'] = $row['price_tier'];
    $item['price'] = (float)$row['retail_price'];
    $item['disc'] = (float)$row['discount_percent'];
    $item['stock'] = (int)$row['stock_qty'];
    $item['warranty'] = (int)$row['warranty_months'];
    $item['photo'] = $row['photo_url'];
    $item['lastSold'] = null;

    // Wholesale price and minimum quantity are only sent if they are valid (the wholesale price is lower than the retail price, or the item is wholesale-only).
    $item['wsMin'] = 0;
    $item['wsPrice'] = 0;
        if ($row['wholesale_min_qty'] !== null && ((float)$row['wholesale_price'] < (float)$row['retail_price'] || $row['price_tier'] === 'Wholesale')) {
        $item['wsMin'] = (int)$row['wholesale_min_qty'];
        $item['wsPrice'] = (float)$row['wholesale_price'];
    }
    return $item;
}

function getOneItem($pdo, $itemId) {
    $stmt = $pdo->prepare("SELECT * FROM items WHERE item_id = :id AND is_deleted = FALSE");
    $stmt->execute([':id' => $itemId]);
    $row = $stmt->fetch();
    if (!$row) {
        return null;
    }
    return makeItem($row);
}

// Next tier code for a category, for example RT-004 or WLS-002 (numbers are never reused)
function nextTierCode($pdo, $category) {
    $prefix = 'RT';
    if ($category === 'Wholesale') {
        $prefix = 'WLS';
    }
    $stmt = $pdo->prepare("SELECT tier_code FROM items WHERE tier_code LIKE :p");
    $stmt->execute([':p' => $prefix . '-%']);
    $biggest = 0;
    foreach ($stmt->fetchAll() as $row) {
        $number = (int)substr($row['tier_code'], strlen($prefix) + 1);
        if ($number > $biggest) {
            $biggest = $number;
        }
    }
    return $prefix . '-' . str_pad($biggest + 1, 3, '0', STR_PAD_LEFT);
}

// Saves one row in stock_movements (the history of every stock change)
function saveMovement($pdo, $itemId, $type, $before, $after, $note) {
    $sql = "INSERT INTO stock_movements (item_id, employee_id, movement_type, qty_change, stock_before, stock_after, notes)
            VALUES (:item, :emp, :type, :change, :before, :after, :note)";
    $pdo->prepare($sql)->execute([
        ':item' => $itemId, ':emp' => $_SESSION['employee_id'], ':type' => $type,
        ':change' => $after - $before, ':before' => $before, ':after' => $after, ':note' => $note
    ]);
}

// Checks the form data. Returns clean values, or rejects the request with a message.
// $current = the item being edited (null when adding a new item)
function checkItemForm($pdo, $in, $current) {
    $name = trim(preg_replace('/\s+/', ' ', (string)($in['name'] ?? '')));
    $model = trim((string)($in['model'] ?? ''));
    $price = (float)($in['price'] ?? 0);
    $disc = (float)($in['disc'] ?? 0);
    $stock = $in['stock'] ?? '';
    $warranty = $in['warranty'] ?? 0;
    if ($warranty === '' || $warranty === null) {
        $warranty = 0;
    }
    $wsPrice = (float)($in['wsPrice'] ?? 0);
    $wsMin = (float)($in['wsMin'] ?? 0);
    $cat = (string)($in['cat'] ?? 'Retail');

    $action = 'Create';
    if ($current) {
        $action = 'Update';
    }
    $who = $name;
    if ($who === '') {
        $who = 'an item';
    }

    // Look for another item with the same name or Model #
    $sameName = null;
    $sameModel = null;
    $others = $pdo->query("SELECT item_id, item_name, sku FROM items WHERE is_deleted = FALSE")->fetchAll();
    foreach ($others as $other) {
        if ($current && (int)$other['item_id'] === $current['item_id']) {
            continue; // skip the item we are editing
        }
        if ($name !== '' && norm($other['item_name']) === norm($name)) {
            $sameName = $other;
        }
        if ($model !== '' && norm($other['sku']) === norm($model)) {
            $sameModel = $other;
        }
    }

    // Go through the rules one by one. The first problem found is shown to the user.
    $error = '';
    if ($name === '') {
        $error = 'Enter the item name.';
    } elseif ($model === '') {
        $error = 'Enter the model number.';
    } elseif ($sameName) {
        $error = '"' . $sameName['item_name'] . '" already exists (Model # ' . $sameName['sku'] . '). Edit that item instead of adding it again.';
    } elseif ($sameModel) {
        $error = 'Model # ' . $sameModel['sku'] . ' already belongs to ' . $sameModel['item_name'] . '.';
    } elseif ($price <= 0) {
        $error = 'Enter a price above 0.';
    } elseif ($disc < 0 || $disc > 100) {
        $error = 'Discount must be 0 to 100.';
    } elseif ($stock === '' || !ctype_digit((string)$stock)) {
        $error = 'Enter a valid stock count.';
    } elseif (!ctype_digit((string)$warranty)) {
        $error = 'Enter warranty in whole months.';
    } elseif (($wsPrice > 0) !== ($wsMin > 0)) {
        $error = 'Enter both the wholesale price and the quantity, or leave both blank.';
    } elseif ($wsMin > 0 && ($wsMin < 2 || $wsMin != floor($wsMin))) {
        $error = 'Wholesale quantity must be a whole number, 2 or more.';
    } elseif ($wsPrice > 0 && $cat !== 'Wholesale' && $wsPrice >= $price) {
        // wholesale-only items have no separate retail price, so they skip this rule
        $error = 'Wholesale price must be lower than the regular price.';
    } elseif ($cat !== 'Retail' && $cat !== 'Wholesale' && $cat !== 'Both') {
        $error = 'Choose Retail, Wholesale or Both.';
    } elseif ($cat !== 'Retail' && !($wsPrice > 0)) {
        $error = 'Enter the wholesale price and quantity.';
    }
    if ($error !== '') {
        reject($pdo, 'Inventory', $action, "Could not save $who: $error", $error);
    }

    // Photo: keep the old one unless a new one (or "remove") was sent
    $photo = null;
    if ($current) {
        $photo = $current['photo'];
    }
    if (array_key_exists('photo', $in)) {
        $newPhoto = $in['photo'];
        if ($newPhoto === null || $newPhoto === '') {
            $photo = null;
        } elseif (preg_match('#^data:image/(png|jpeg);base64,#', $newPhoto) && strlen($newPhoto) < 7000000) {
            $photo = $newPhoto;
        } else {
            reject($pdo, 'Inventory', $action, "Photo upload failed for $who (not a JPG or PNG, or over 5 MB)", 'Use a JPG or PNG up to 5 MB.');
        }
    }

    return [
        'name' => $name, 'model' => $model, 'price' => round($price, 2), 'disc' => $disc,
        'stock' => (int)$stock, 'warranty' => (int)$warranty, 'wsPrice' => round($wsPrice, 2),
        'wsMin' => (int)$wsMin, 'cat' => $cat, 'photo' => $photo
    ];
}

// ---------- GET: list of items ----------
if ($method === 'GET') {
    requireLogin();

    // Stock counts (audits) of one item, for the details window
    if (isset($_GET['audits'])) {
        requireAdmin();
        $sql = "SELECT m.created_at, e.full_name, m.stock_after, m.stock_before
                FROM stock_movements m
                JOIN employees e ON e.employee_id = m.employee_id
                WHERE m.item_id = :id AND m.notes = 'Stock count'
                ORDER BY m.created_at DESC LIMIT 30";
        $stmt = $pdo->prepare($sql);
        $stmt->execute([':id' => (int)$_GET['audits']]);
        $list = [];
        foreach ($stmt->fetchAll() as $row) {
            $list[] = ['date' => $row['created_at'], 'by' => $row['full_name'],
                       'counted' => (int)$row['stock_after'], 'expected' => (int)$row['stock_before']];
        }
        sendJson(["success" => true, "data" => $list]);
    }

    $rows = $pdo->query("SELECT * FROM items WHERE is_deleted = FALSE ORDER BY item_id")->fetchAll();
    $items = [];
    foreach ($rows as $row) {
        $items[] = makeItem($row);
    }

    // Date of the last sale of every item (returned sales do not count)
    $sql = "SELECT si.item_id, MAX(s.created_at) AS last_sold
            FROM sale_items si
            JOIN sales s ON s.sale_id = si.sale_id
            LEFT JOIN item_returns r ON r.sale_item_id = si.sale_item_id
            WHERE r.return_id IS NULL OR r.outcome = 'Refused'
            GROUP BY si.item_id";
    $lastSold = [];
    foreach ($pdo->query($sql)->fetchAll() as $row) {
        $lastSold[$row['item_id']] = $row['last_sold'];
    }
    for ($i = 0; $i < count($items); $i++) {
        $id = $items[$i]['item_id'];
        if (isset($lastSold[$id])) {
            $items[$i]['lastSold'] = $lastSold[$id];
        }
    }

    sendJson(["success" => true, "data" => $items, "next_order_no" => nextOrderNo($pdo)]);
}

// ---------- POST: add an item ----------
if ($method === 'POST') {
    requireAdmin();
    $f = checkItemForm($pdo, getJsonInput(), null);

    $pdo->beginTransaction();
    $sql = "INSERT INTO items (sku, item_name, price_tier, tier_code, regular_price, retail_price, wholesale_price, bulk_price,
                               wholesale_min_qty, discount_percent, stock_qty, warranty_months, warranty_days, photo_url)
            VALUES (:sku, :name, :cat, :tier, :price, :price, :ws, :ws, :wsmin, :disc, :stock, :wm, :wd, :photo)
            RETURNING item_id";
    $stmt = $pdo->prepare($sql);
    $wholesale = $f['price'];
    if ($f['wsPrice'] > 0) {
        $wholesale = $f['wsPrice'];
    }
    $wsMin = null;
    if ($f['wsMin'] > 0) {
        $wsMin = $f['wsMin'];
    }
    $stmt->execute([
        ':sku' => $f['model'], ':name' => $f['name'], ':cat' => $f['cat'], ':tier' => nextTierCode($pdo, $f['cat']),
        ':price' => $f['price'], ':ws' => $wholesale, ':wsmin' => $wsMin, ':disc' => $f['disc'], ':stock' => $f['stock'],
        ':wm' => $f['warranty'], ':wd' => $f['warranty'] * 30, ':photo' => $f['photo']
    ]);
    $newId = (int)$stmt->fetchColumn();

    if ($f['stock'] > 0) {
        saveMovement($pdo, $newId, 'Restock', 0, $f['stock'], 'Initial stock');
    }
    $eqm = 'EQM-' . str_pad($newId, 3, '0', STR_PAD_LEFT);
    writeAudit($pdo, 'Create', 'Inventory', 'Added new equipment', '', $f['name'] . ' (' . $eqm . ')');
    $pdo->commit();

    sendJson(["success" => true, "data" => getOneItem($pdo, $newId)], 201);
}

// ---------- PUT: edit, stock count, or clearance discount ----------
if ($method === 'PUT') {
    requireAdmin();
    $in = getJsonInput();
    $id = (int)($in['item_id'] ?? 0);
    $current = getOneItem($pdo, $id);
    if (!$current) {
        fail('That item no longer exists.');
    }

    // (1) Stock count
    if (array_key_exists('counted', $in)) {
        $counted = $in['counted'];
        if ($counted === '' || !ctype_digit((string)$counted)) {
            reject($pdo, 'Inventory', 'Update', 'Stock count not saved for ' . $current['name'] . ': invalid count "' . $counted . '"',
                   'Enter a whole number, 0 or higher.');
        }
        $counted = (int)$counted;
        $pdo->beginTransaction();
        $pdo->prepare("UPDATE items SET stock_qty = :q, updated_at = NOW() WHERE item_id = :id")->execute([':q' => $counted, ':id' => $id]);
        saveMovement($pdo, $id, 'Adjustment', $current['stock'], $counted, 'Stock count');
        writeAudit($pdo, 'Update', 'Inventory', 'Counted the stock of ' . $current['name'] . ' (audit)',
                   $current['stock'] . ' pcs expected', $counted . ' pcs counted');
        $pdo->commit();
        sendJson(["success" => true, "data" => getOneItem($pdo, $id)]);
    }

    // (2) Clearance discount (dead stock)
    if (array_key_exists('clearance', $in)) {
        $pct = $in['clearance'];
        if ($pct === '' || !ctype_digit((string)$pct) || (int)$pct > 90) {
            reject($pdo, 'Inventory', 'Update', 'Clearance discount not saved for ' . $current['name'] . ': invalid value "' . $pct . '"',
                   'Enter a whole number from 0 to 90.');
        }
        $pct = (int)$pct;
        $before = 'No discount';
        if ($current['disc'] > 0) {
            $before = $current['disc'] . '% off';
        }
        $after = 'No discount';
        if ($pct > 0) {
            $after = $pct . '% off, ' . money($current['price'] * (1 - $pct / 100));
        }
        $pdo->beginTransaction();
        $pdo->prepare("UPDATE items SET discount_percent = :d, updated_at = NOW() WHERE item_id = :id")->execute([':d' => $pct, ':id' => $id]);
        writeAudit($pdo, 'Update', 'Inventory', 'Changed the discount of ' . $current['name'] . ' (dead stock clearance)', $before, $after);
        $pdo->commit();
        sendJson(["success" => true, "data" => getOneItem($pdo, $id)]);
    }

    // (3) Normal edit from the form
    $f = checkItemForm($pdo, $in, $current);
    $tierCode = $current['tierId'];
    if ($f['cat'] !== $current['cat']) {
        $tierCode = nextTierCode($pdo, $f['cat']); // a new category gets a new tier code
    }
    $wholesale = $f['price'];
    if ($f['wsPrice'] > 0) {
        $wholesale = $f['wsPrice'];
    }
    $wsMin = null;
    if ($f['wsMin'] > 0) {
        $wsMin = $f['wsMin'];
    }

    $pdo->beginTransaction();
    $sql = "UPDATE items SET sku = :sku, item_name = :name, price_tier = :cat, tier_code = :tier,
                   regular_price = :price, retail_price = :price, wholesale_price = :ws, bulk_price = :ws,
                   wholesale_min_qty = :wsmin, discount_percent = :disc, stock_qty = :stock,
                   warranty_months = :wm, warranty_days = :wd, photo_url = :photo, updated_at = NOW()
            WHERE item_id = :id";
    $pdo->prepare($sql)->execute([
        ':sku' => $f['model'], ':name' => $f['name'], ':cat' => $f['cat'], ':tier' => $tierCode, ':price' => $f['price'],
        ':ws' => $wholesale, ':wsmin' => $wsMin, ':disc' => $f['disc'], ':stock' => $f['stock'], ':wm' => $f['warranty'],
        ':wd' => $f['warranty'] * 30, ':photo' => $f['photo'], ':id' => $id
    ]);
    if ($f['stock'] !== $current['stock']) {
        $type = 'Adjustment';
        if ($f['stock'] > $current['stock']) {
            $type = 'Restock';
        }
        saveMovement($pdo, $id, $type, $current['stock'], $f['stock'], 'Edited in Inventory');
    }

    // Write one audit row for every field that changed
    $oldWarranty = 'None';
    if ($current['warranty'] > 0) {
        $oldWarranty = warrantyLabel($current['warranty']);
    }
    $newWarranty = 'None';
    if ($f['warranty'] > 0) {
        $newWarranty = warrantyLabel($f['warranty']);
    }
    $oldWs = 'None';
    if ($current['wsMin'] > 0) {
        $oldWs = money($current['wsPrice']) . ' each from ' . $current['wsMin'];
    }
    $newWs = 'None';
    if ($f['wsMin'] > 0) {
        $newWs = money($f['wsPrice']) . ' each from ' . $f['wsMin'];
    }
    $oldPhoto = $current['photo'] ? 'Photo' : 'No photo';
    $newPhoto = $oldPhoto;
    if ($f['photo'] !== $current['photo']) {
        $newPhoto = $f['photo'] ? 'New photo' : 'No photo';
    }
    logChanges($pdo, 'Inventory', $current['name'], [
        ['name', $current['name'], $f['name']],
        ['model #', $current['model'], $f['model']],
        ['category', $current['cat'], $f['cat']],
        ['price', money($current['price']), money($f['price'])],
        ['discount', $current['disc'] . '%', $f['disc'] . '%'],
        ['stock', $current['stock'] . ' pcs', $f['stock'] . ' pcs'],
        ['warranty', $oldWarranty, $newWarranty],
        ['wholesale price', $oldWs, $newWs],
        ['photo', $oldPhoto, $newPhoto]
    ]);
    $pdo->commit();
    sendJson(["success" => true, "data" => getOneItem($pdo, $id)]);
}

// ---------- DELETE: remove an item (it is only hidden, so old sales keep their records) ----------
if ($method === 'DELETE') {
    requireAdmin();
    $id = (int)($_GET['item_id'] ?? 0);
    $current = getOneItem($pdo, $id);
    if (!$current) {
        fail('That item no longer exists.');
    }
    $pdo->beginTransaction();
    $pdo->prepare("UPDATE items SET is_deleted = TRUE, updated_at = NOW() WHERE item_id = :id")->execute([':id' => $id]);
    writeAudit($pdo, 'Delete', 'Inventory', 'Deleted ' . $current['name'] . ' (' . $current['eqm'] . ') from the inventory',
               $current['stock'] . ' pcs in stock', 'Deleted');
    $pdo->commit();
    sendJson(["success" => true, "message" => "Deleted"]);
}

sendJson(["success" => false, "message" => "Method not allowed"], 405);
