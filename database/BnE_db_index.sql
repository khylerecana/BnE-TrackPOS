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

   --
-- ===== PART A: stored monthly totals (run once) =====
CREATE MATERIALIZED VIEW IF NOT EXISTS mv_monthly_sales AS
SELECT date_trunc('month', s.created_at AT TIME ZONE 'Asia/Manila')::DATE AS month_start,
       SUM(si.line_total) AS income
FROM sales s
JOIN sale_items si ON si.sale_id = s.sale_id
LEFT JOIN item_returns r ON r.sale_item_id = si.sale_item_id
WHERE r.return_id IS NULL OR r.outcome = 'Refused'
GROUP BY 1;

CREATE UNIQUE INDEX IF NOT EXISTS idx_mv_monthly_sales ON mv_monthly_sales (month_start);
GRANT SELECT ON mv_monthly_sales TO bne_admin, bne_cashier;


-- ===== PART B: fn_monthly_sales (same signature, the PHP does not change) =====
CREATE OR REPLACE FUNCTION fn_monthly_sales(
    p_year INTEGER DEFAULT NULL, p_employee_id VARCHAR DEFAULT NULL)
RETURNS TABLE (month_no INTEGER, income NUMERIC)
LANGUAGE plpgsql STABLE
AS $$
DECLARE
    v_yr        INTEGER := COALESCE(p_year, EXTRACT(YEAR FROM now() AT TIME ZONE 'Asia/Manila')::INTEGER);
    v_m0        DATE := date_trunc('month', now() AT TIME ZONE 'Asia/Manila')::DATE;
    v_y_from    TIMESTAMPTZ := make_date(v_yr, 1, 1)::TIMESTAMP AT TIME ZONE 'Asia/Manila';
    v_y_to      TIMESTAMPTZ := make_date(v_yr + 1, 1, 1)::TIMESTAMP AT TIME ZONE 'Asia/Manila';
    v_live_from TIMESTAMPTZ;
BEGIN
    -- whole store: finished months come from the stored totals, only this month is live
    IF p_employee_id IS NULL THEN
        v_live_from := GREATEST(v_y_from, v_m0::TIMESTAMP AT TIME ZONE 'Asia/Manila');
    ELSE
        v_live_from := v_y_from;
    END IF;

    RETURN QUERY
    WITH past AS (
        SELECT EXTRACT(MONTH FROM v.month_start)::INTEGER AS m, v.income AS amt
          FROM mv_monthly_sales v
         WHERE p_employee_id IS NULL
           AND v.month_start >= make_date(v_yr, 1, 1)
           AND v.month_start <  LEAST(make_date(v_yr + 1, 1, 1), v_m0)
    ), live AS (
        SELECT EXTRACT(MONTH FROM s.created_at AT TIME ZONE 'Asia/Manila')::INTEGER AS m,
               si.line_total AS amt
          FROM sales s
          JOIN sale_items si ON si.sale_id = s.sale_id
          LEFT JOIN item_returns x ON x.sale_item_id = si.sale_item_id
         WHERE s.created_at >= v_live_from
           AND s.created_at <  v_y_to
           AND (x.return_id IS NULL OR x.outcome = 'Refused')
           AND (p_employee_id IS NULL OR s.processed_by = p_employee_id)
    ), allm AS (
        SELECT m, amt FROM past UNION ALL SELECT m, amt FROM live
    )
    SELECT g.m, COALESCE(SUM(a.amt), 0)
      FROM generate_series(1, 12) AS g(m)
      LEFT JOIN allm a ON a.m = g.m
     GROUP BY g.m
     ORDER BY g.m;
END;
$$;


-- ===== PART C: fn_dashboard_summary (same columns) =====
CREATE OR REPLACE FUNCTION fn_dashboard_summary(p_employee_id VARCHAR DEFAULT NULL)
RETURNS TABLE (
    products INTEGER, today_lines BIGINT, today_income NUMERIC,
    month_lines BIGINT, month_income NUMERIC, month_sales_count BIGINT,
    last_month_income NUMERIC
)
LANGUAGE plpgsql STABLE
AS $$
DECLARE
    v_now        TIMESTAMP := now() AT TIME ZONE 'Asia/Manila';
    v_today_from TIMESTAMPTZ := date_trunc('day', v_now) AT TIME ZONE 'Asia/Manila';
    v_month_from TIMESTAMPTZ := date_trunc('month', v_now) AT TIME ZONE 'Asia/Manila';
    v_last_from  TIMESTAMPTZ := (date_trunc('month', v_now) - INTERVAL '1 month') AT TIME ZONE 'Asia/Manila';
BEGIN
    RETURN QUERY
    SELECT (SELECT COUNT(*)::INTEGER FROM items WHERE is_deleted = FALSE),
           COUNT(*) FILTER (WHERE s.created_at >= v_today_from),
           COALESCE(SUM(si.line_total) FILTER (WHERE s.created_at >= v_today_from), 0),
           COUNT(*) FILTER (WHERE s.created_at >= v_month_from),
           COALESCE(SUM(si.line_total) FILTER (WHERE s.created_at >= v_month_from), 0),
           COUNT(DISTINCT s.sale_id) FILTER (WHERE s.created_at >= v_month_from),
           COALESCE(SUM(si.line_total) FILTER (WHERE s.created_at < v_month_from), 0)
      FROM sales s
      JOIN sale_items si ON si.sale_id = s.sale_id
      LEFT JOIN item_returns r ON r.sale_item_id = si.sale_item_id
     WHERE s.created_at >= v_last_from
       AND (r.return_id IS NULL OR r.outcome = 'Refused')
       AND (p_employee_id IS NULL OR s.processed_by = p_employee_id);
END;
$$;

-------------
SET TIME ZONE 'Asia/Manila';
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM fn_dashboard_summary(NULL);
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM fn_monthly_sales(NULL, NULL);
SELECT * FROM fn_monthly_sales(NULL, NULL);   -- compare the numbers with the old output

-------------
SELECT SUM(si.line_total)
FROM sales s
JOIN sale_items si ON si.sale_id = s.sale_id
LEFT JOIN item_returns r ON r.sale_item_id = si.sale_item_id
WHERE s.created_at >= '2026-01-01' AND s.created_at < '2026-02-01'
  AND (r.return_id IS NULL OR r.outcome = 'Refused');

  /* =====================================================================
   BnE_db_performance.sql
   Dashboard performance: stored monthly totals + faster summary

   WHAT IT DOES
     - mv_monthly_sales: stored income per month (returns excluded)
     - fn_monthly_sales: reads stored totals for finished months,
       and only calculates the current month live
     - fn_dashboard_summary: month boundaries are computed first, so
       the planner uses idx_sales_created

   RUN ORDER
     schema > migration > functions > procedures > triggers >
     generate data > BnE_db_index.sql > THIS FILE

   HOW TO RUN IT (pgAdmin)
     1. Run PART A, then PART B, then PART C, one at a time.
     2. PART D: check that the numbers match.
     3. After any return on an older month, or after re-running the
        generate script, run PART E.
   ===================================================================== */