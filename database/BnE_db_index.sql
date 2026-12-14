-- =====================================================================
-- BnE_db_index.sql
-- Query optimization for transaction records (1,000,000 sold lines)
-- Run ONE PART AT A TIME in pgAdmin.
-- =====================================================================


-- =====================================================================
-- PART 0: Check the data
-- =====================================================================
SET TIME ZONE 'Asia/Manila';

SELECT (SELECT COUNT(*) FROM sales)        AS receipts,
       (SELECT COUNT(*) FROM sale_items)   AS sold_lines,
       (SELECT COUNT(*) FROM item_returns) AS returns;


-- =====================================================================
-- PART 1: Remove the indexes, so "before" is a true baseline
-- =====================================================================
DROP INDEX IF EXISTS idx_sales_created;
DROP INDEX IF EXISTS idx_sales_employee_created;
DROP INDEX IF EXISTS idx_sales_receipt_int;
DROP INDEX IF EXISTS idx_sale_items_sale;
DROP INDEX IF EXISTS idx_sale_items_item;
DROP INDEX IF EXISTS idx_sale_items_item_date;
DROP INDEX IF EXISTS idx_sale_items_search;
DROP INDEX IF EXISTS idx_item_returns_sale_item;

ANALYZE sales;
ANALYZE sale_items;
ANALYZE item_returns;


-- =====================================================================
-- PART 2: BEFORE (run each query separately)
-- =====================================================================

-- B1: Transaction page, newest 50
EXPLAIN (ANALYZE, BUFFERS)
SELECT si.sale_item_id, s.receipt_no, s.created_at, i.item_name, e.full_name, si.line_total
FROM sale_items si
JOIN sales s     ON s.sale_id = si.sale_id
JOIN items i     ON i.item_id = si.item_id
JOIN employees e ON e.employee_id = s.processed_by
ORDER BY s.created_at DESC, si.sale_item_id DESC
LIMIT 50;

-- B2: A cashier's own sales, newest 50
EXPLAIN (ANALYZE, BUFFERS)
SELECT si.sale_item_id, s.receipt_no, s.created_at, i.item_name, si.line_total
FROM sale_items si
JOIN sales s ON s.sale_id = si.sale_id
JOIN items i ON i.item_id = si.item_id
WHERE s.processed_by = 'EMP-002'
ORDER BY s.created_at DESC, si.sale_item_id DESC
LIMIT 50;

-- B3: Open one receipt
EXPLAIN (ANALYZE, BUFFERS)
SELECT si.sale_item_id, i.item_name, si.quantity, si.line_total
FROM sales s
JOIN sale_items si ON si.sale_id = s.sale_id
JOIN items i       ON i.item_id = si.item_id
WHERE s.receipt_no = '250000';

-- B4: Search by receipt number (the old way: join everything into one text)
EXPLAIN (ANALYZE, BUFFERS)
SELECT si.sale_item_id, s.receipt_no, s.created_at, i.item_name, si.line_total
FROM sale_items si
JOIN sales s     ON s.sale_id = si.sale_id
JOIN items i     ON i.item_id = si.item_id
JOIN employees e ON e.employee_id = s.processed_by
LEFT JOIN item_returns r ON r.sale_item_id = si.sale_item_id
WHERE strpos(lower(concat_ws(' ', i.item_name, i.sku, e.full_name, 'receipt #' || s.receipt_no,
             to_char(s.created_at, 'Mon FMDD, YYYY'), si.line_total, s.payment_ref)), '#250000') > 0
ORDER BY s.created_at DESC, si.sale_item_id DESC
LIMIT 50;

-- B5: Search by model number (old way)
EXPLAIN (ANALYZE, BUFFERS)
SELECT si.sale_item_id, s.receipt_no, s.created_at, i.item_name, si.line_total
FROM sale_items si
JOIN sales s     ON s.sale_id = si.sale_id
JOIN items i     ON i.item_id = si.item_id
JOIN employees e ON e.employee_id = s.processed_by
WHERE strpos(lower(concat_ws(' ', i.item_name, i.sku, e.full_name,
             'receipt #' || s.receipt_no, si.line_total)), 'ubsf-01') > 0
ORDER BY s.created_at DESC, si.sale_item_id DESC
LIMIT 50;

-- B6: Next order number
EXPLAIN (ANALYZE, BUFFERS)
SELECT MAX(CAST(receipt_no AS INTEGER)) FROM sales;


-- =====================================================================
-- PART 3: Searchable text for each sold line
-- =====================================================================
CREATE EXTENSION IF NOT EXISTS pg_trgm;

ALTER TABLE sale_items ADD COLUMN IF NOT EXISTS search_text TEXT;

-- Item and employee details are NOT copied here. They are searched in their
-- own small tables, so renaming an item or employee shows up right away.
CREATE OR REPLACE FUNCTION fn_search_text(
    p_tier TEXT, p_qty INT, p_unit NUMERIC, p_total NUMERIC,
    p_receipt TEXT, p_created TIMESTAMPTZ, p_method TEXT, p_ref TEXT,
    p_outcome TEXT, p_reason TEXT
) RETURNS TEXT
LANGUAGE sql STABLE
AS $$
    SELECT lower(concat_ws(' ',
        p_tier,
        'receipt #' || p_receipt,
        to_char(p_created AT TIME ZONE 'Asia/Manila', 'Mon FMDD, YYYY'),
        to_char(p_created AT TIME ZONE 'Asia/Manila', 'FMMonth FMDD, YYYY'),
        to_char(p_created AT TIME ZONE 'Asia/Manila', 'FMHH12:MI AM'),
        p_qty || ' pcs',
        '₱' || to_char(p_total, 'FM999,999,990.00'),
        p_total,
        '₱' || to_char(p_unit, 'FM999,999,990.00'),
        CASE WHEN p_method = 'Cash' THEN 'Cash' ELSE 'GCash' END,
        p_ref,
        CASE WHEN p_outcome = 'Approved' THEN 'returned ' || p_reason ELSE 'completed' END,
        CASE WHEN p_outcome = 'Refused' THEN 'return refused' END
    ));
$$;

-- New sales fill the column automatically
CREATE OR REPLACE FUNCTION fn_set_sale_item_search()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER SET search_path = public, pg_temp
AS $$
BEGIN
    SELECT fn_search_text(NEW.price_tier, NEW.quantity, NEW.unit_price, NEW.line_total,
                          s.receipt_no, s.created_at, s.payment_method, s.payment_ref,
                          r.outcome, r.reason)
    INTO NEW.search_text
    FROM sales s
    LEFT JOIN item_returns r ON r.sale_item_id = NEW.sale_item_id
    WHERE s.sale_id = NEW.sale_id;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_sale_item_search ON sale_items;
CREATE TRIGGER trg_sale_item_search
BEFORE INSERT OR UPDATE OF sale_id, price_tier, quantity, unit_price, line_total ON sale_items
FOR EACH ROW EXECUTE FUNCTION fn_set_sale_item_search();

-- Returns and refusals update the column too
CREATE OR REPLACE FUNCTION fn_refresh_search_on_return()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER SET search_path = public, pg_temp
AS $$
BEGIN
    UPDATE sale_items si
    SET search_text = fn_search_text(si.price_tier, si.quantity, si.unit_price, si.line_total,
                                     s.receipt_no, s.created_at, s.payment_method, s.payment_ref,
                                     NEW.outcome, NEW.reason)
    FROM sales s
    WHERE s.sale_id = si.sale_id
      AND si.sale_item_id = NEW.sale_item_id;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_return_search ON item_returns;
CREATE TRIGGER trg_return_search
AFTER INSERT OR UPDATE ON item_returns
FOR EACH ROW EXECUTE FUNCTION fn_refresh_search_on_return();

-- One-time fill of the existing rows (this takes a while)
UPDATE sale_items si
SET search_text = x.txt
FROM (
    SELECT l.sale_item_id,
           fn_search_text(l.price_tier, l.quantity, l.unit_price, l.line_total,
                          s.receipt_no, s.created_at, s.payment_method, s.payment_ref,
                          r.outcome, r.reason) AS txt
    FROM sale_items l
    JOIN sales s ON s.sale_id = l.sale_id
    LEFT JOIN item_returns r ON r.sale_item_id = l.sale_item_id
    WHERE l.search_text IS NULL
) AS x
WHERE si.sale_item_id = x.sale_item_id;


-- =====================================================================
-- PART 4: Create the indexes
-- =====================================================================

-- Newest first, and date ranges
CREATE INDEX idx_sales_created ON sales (created_at);

-- A cashier's own sales, newest first
CREATE INDEX idx_sales_employee_created ON sales (processed_by, created_at DESC);

-- Next order number
CREATE INDEX idx_sales_receipt_int ON sales ((CAST(receipt_no AS INTEGER)));

-- Lines of a receipt
CREATE INDEX idx_sale_items_sale ON sale_items (sale_id);

-- Sales of an item, and its latest sale date
CREATE INDEX idx_sale_items_item_date ON sale_items (item_id, purchase_date DESC);

-- Return status of a line
CREATE INDEX idx_item_returns_sale_item ON item_returns (sale_item_id);

-- Partial word search
CREATE INDEX idx_sale_items_search ON sale_items USING gin (search_text gin_trgm_ops);


-- =====================================================================
-- PART 5: Clean up and refresh statistics (run ONE LINE at a time)
-- =====================================================================
VACUUM (FULL, ANALYZE) sale_items;
VACUUM ANALYZE sales;
VACUUM ANALYZE item_returns;


-- =====================================================================
-- PART 6: AFTER (run each query separately)
-- =====================================================================
SET TIME ZONE 'Asia/Manila';

-- A1
EXPLAIN (ANALYZE, BUFFERS)
SELECT si.sale_item_id, s.receipt_no, s.created_at, i.item_name, e.full_name, si.line_total
FROM sale_items si
JOIN sales s     ON s.sale_id = si.sale_id
JOIN items i     ON i.item_id = si.item_id
JOIN employees e ON e.employee_id = s.processed_by
ORDER BY s.created_at DESC, si.sale_item_id DESC
LIMIT 50;

-- A2
EXPLAIN (ANALYZE, BUFFERS)
SELECT si.sale_item_id, s.receipt_no, s.created_at, i.item_name, si.line_total
FROM sale_items si
JOIN sales s ON s.sale_id = si.sale_id
JOIN items i ON i.item_id = si.item_id
WHERE s.processed_by = 'EMP-002'
ORDER BY s.created_at DESC, si.sale_item_id DESC
LIMIT 50;

-- A3
EXPLAIN (ANALYZE, BUFFERS)
SELECT si.sale_item_id, i.item_name, si.quantity, si.line_total
FROM sales s
JOIN sale_items si ON si.sale_id = s.sale_id
JOIN items i       ON i.item_id = si.item_id
WHERE s.receipt_no = '250000';

-- A4: Search by receipt number (new way: each part uses its own index)
EXPLAIN (ANALYZE, BUFFERS)
SELECT si.sale_item_id, s.receipt_no, s.created_at, i.item_name, si.line_total
FROM sale_items si
JOIN sales s ON s.sale_id = si.sale_id
JOIN items i ON i.item_id = si.item_id
WHERE si.sale_item_id IN (
    SELECT sale_item_id FROM sale_items WHERE search_text LIKE '%#250000%'
    UNION
    SELECT sale_item_id FROM sale_items WHERE item_id IN (
        SELECT item_id FROM items
        WHERE strpos(lower(concat_ws(' ', item_name, sku,
              'EQM-' || lpad(item_id::text, greatest(3, length(item_id::text)), '0'), tier_code)), '#250000') > 0)
    UNION
    SELECT l.sale_item_id FROM sales t JOIN sale_items l ON l.sale_id = t.sale_id
    WHERE t.processed_by IN (
        SELECT employee_id FROM employees
        WHERE strpos(lower(concat_ws(' ', role, full_name)), '#250000') > 0)
)
ORDER BY s.created_at DESC, si.sale_item_id DESC
LIMIT 50;

-- A5: Search by model number (new way)
EXPLAIN (ANALYZE, BUFFERS)
SELECT si.sale_item_id, s.receipt_no, s.created_at, i.item_name, si.line_total
FROM sale_items si
JOIN sales s ON s.sale_id = si.sale_id
JOIN items i ON i.item_id = si.item_id
WHERE si.sale_item_id IN (
    SELECT sale_item_id FROM sale_items WHERE search_text LIKE '%ubsf-01%'
    UNION
    SELECT sale_item_id FROM sale_items WHERE item_id IN (
        SELECT item_id FROM items
        WHERE strpos(lower(concat_ws(' ', item_name, sku,
              'EQM-' || lpad(item_id::text, greatest(3, length(item_id::text)), '0'), tier_code)), 'ubsf-01') > 0)
    UNION
    SELECT l.sale_item_id FROM sales t JOIN sale_items l ON l.sale_id = t.sale_id
    WHERE t.processed_by IN (
        SELECT employee_id FROM employees
        WHERE strpos(lower(concat_ws(' ', role, full_name)), 'ubsf-01') > 0)
)
ORDER BY s.created_at DESC, si.sale_item_id DESC
LIMIT 50;

-- A6
EXPLAIN (ANALYZE, BUFFERS)
SELECT MAX(CAST(receipt_no AS INTEGER)) FROM sales;


-- =====================================================================
-- PART 7: Proof of the indexes
-- =====================================================================
SELECT tablename, indexname, indexdef,
       pg_size_pretty(pg_relation_size(indexname::regclass)) AS size
FROM pg_indexes
WHERE schemaname = 'public'
  AND tablename IN ('sales', 'sale_items', 'item_returns')
ORDER BY tablename, indexname;


/* =====================================================================
   HOW TO RUN THIS FILE (pgAdmin)

   IMPORTANT: Do NOT run the whole file at once.
   Highlight only the part or query you want, then press F5.
   With nothing highlighted, pgAdmin runs everything.

   Before you start:
     - Back up the database (right-click it > Backup > Format: Custom).
     - Stop using the app, since parts of this file lock the tables.

   Steps:
     1. PART 0: Run it. You should see about 500,000 receipts and
        1,000,000 sold lines. If not, run the generate script first.
     2. PART 1: Run once. It removes the indexes for a true "before".
     3. PART 2: Run B1 to B6 one at a time. Run each query twice and
        screenshot the second result, so caching affects before and
        after alike.
     4. PART 3: Run as one block. Wait for it to finish.
     5. PART 4: Run as one block.
     6. PART 5: Run each VACUUM line by itself, or pgAdmin will
        return an error.
     7. PART 6: Run A1 to A6 the same way as PART 2.
     8. PART 7: Screenshot the list of indexes.

   Record for each pair (B1 and A1, B2 and A2, and so on):
     - Scan type (Seq Scan, Index Scan, Bitmap Scan)
     - Actual rows
     - Execution Time
     - Which index was used

   Notes:
     - A Seq Scan on items or employees is normal (small tables).
     - The app's search is not faster until the PHP is updated too.
   ===================================================================== */