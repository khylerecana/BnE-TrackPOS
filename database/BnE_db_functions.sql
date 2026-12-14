/* =====================================================================
   BnE_db_functions.sql
   PostgreSQL stored FUNCTIONS for BnE TrackPOS:
     retrieving records, searching, filtering, calculating values and
     generating reports.

   INSTALL ORDER
     BnE_db_queries.sql -> BnE_db_migration.sql -> BnE_db_procedures.sql
     -> BnE_db_functions.sql  (this file)
     Optional: BnE_db_access_control.sql (this file grants itself to the
     bne_admin / bne_cashier roles only if those roles already exist, so
     it can be installed before or after the access-control file).

     psql -1 -U postgres -d bne_db -f database/BnE_db_functions.sql

   The file can be run again at any time: every function is dropped and
   created again.

   NAMING
     fn_calc_*      calculations (VAT, line total, price rule, warranty text)
     fn_get_*       read one record (item, receipt)
     fn_list_*      read a filtered, paged list (items)
     fn_search_*    word search over transactions
     fn_count_*     totals for the same filters as the search
     fn_dashboard_* / fn_monthly_* / fn_report_*   dashboard and reports

   RULES COPIED FROM THE APP (so the database and the PHP code agree)
     * Prices include 12% VAT.
     * Wholesale price is used when quantity >= wholesale_min_qty AND the
       wholesale price is cheaper; the item discount is taken off after.
     * A sold line is NOT counted as a sale when its return was Approved.
     * Low stock = stock <= low_stock_threshold (10). Dead stock = in stock
       but not sold for 90 days (3 months).
     * All dates are read in the Asia/Manila time zone.

   SECURITY
     Functions run with the rights of the caller (SECURITY INVOKER), so a
     cashier can still only read what the table grants allow. "Own sales
     only" for cashiers is done with the p_employee_id parameter, which
     the PHP API fills from the login session.
   ===================================================================== */


-- =====================================================================
-- PART 0: Remove old versions (makes the file safe to run again)
-- =====================================================================
DROP FUNCTION IF EXISTS fn_calc_vat(NUMERIC);
DROP FUNCTION IF EXISTS fn_calc_line_total(NUMERIC, INTEGER, NUMERIC);
DROP FUNCTION IF EXISTS fn_calc_warranty_label(INTEGER);
DROP FUNCTION IF EXISTS fn_calc_eqm_code(INTEGER);
DROP FUNCTION IF EXISTS fn_calc_price(INTEGER, INTEGER);
DROP FUNCTION IF EXISTS fn_get_item(INTEGER);
DROP FUNCTION IF EXISTS fn_list_items(TEXT, TEXT, TEXT, INTEGER, INTEGER);
DROP FUNCTION IF EXISTS fn_search_transactions(TEXT, VARCHAR, DATE, DATE, TEXT, INTEGER, INTEGER);
DROP FUNCTION IF EXISTS fn_count_transactions(TEXT, VARCHAR, DATE, DATE, TEXT);
DROP FUNCTION IF EXISTS fn_get_receipt(UUID);
DROP FUNCTION IF EXISTS fn_dashboard_summary(VARCHAR);
DROP FUNCTION IF EXISTS fn_monthly_sales(INTEGER, VARCHAR);
DROP FUNCTION IF EXISTS fn_report_sales_by_period(DATE, DATE, TEXT, VARCHAR);
DROP FUNCTION IF EXISTS fn_report_employee_sales(DATE, DATE);
DROP FUNCTION IF EXISTS fn_report_top_items(DATE, DATE, INTEGER, TEXT);
DROP FUNCTION IF EXISTS fn_report_low_stock();
DROP FUNCTION IF EXISTS fn_report_dead_stock(INTEGER);
DROP FUNCTION IF EXISTS fn_report_returns(DATE, DATE);
DROP FUNCTION IF EXISTS fn_get_stock_history(INTEGER, INTEGER);


-- =====================================================================
-- PART 1: Calculation functions
-- =====================================================================

-- 12% VAT that is already inside a VAT-inclusive total.
--   fn_calc_vat(112.00) -> 12.00
CREATE FUNCTION fn_calc_vat(p_total NUMERIC)
RETURNS NUMERIC
LANGUAGE sql IMMUTABLE STRICT
AS $$
    SELECT round(p_total - p_total / 1.12, 2);
$$;

-- Price of one sold line after the item discount.
--   fn_calc_line_total(100, 3, 10) -> 270.00
CREATE FUNCTION fn_calc_line_total(
    p_unit_price NUMERIC, p_quantity INTEGER, p_discount_percent NUMERIC
)
RETURNS NUMERIC
LANGUAGE sql IMMUTABLE STRICT
AS $$
    SELECT round(p_unit_price * p_quantity * (100 - p_discount_percent) / 100, 2);
$$;

-- Warranty days written in easy words (same rule as warrantyLabel() in PHP).
--   365 -> '1 year', 150 -> '5 months', 7 -> '1 week', 100 -> '100 days'
CREATE FUNCTION fn_calc_warranty_label(p_days INTEGER)
RETURNS TEXT
LANGUAGE sql IMMUTABLE
AS $$
    SELECT CASE
        WHEN p_days IS NULL OR p_days <= 0 THEN 'No warranty'
        WHEN p_days % 365 = 0 THEN (p_days / 365) || CASE WHEN p_days / 365 = 1 THEN ' year'  ELSE ' years'  END
        WHEN p_days % 30  = 0 THEN (p_days / 30)  || CASE WHEN p_days / 30  = 1 THEN ' month' ELSE ' months' END
        WHEN p_days % 7   = 0 THEN (p_days / 7)   || CASE WHEN p_days / 7   = 1 THEN ' week'  ELSE ' weeks'  END
        ELSE p_days || CASE WHEN p_days = 1 THEN ' day' ELSE ' days' END
    END;
$$;

-- Equipment code shown on screen: item 7 -> 'EQM-007', item 1234 -> 'EQM-1234'.
CREATE FUNCTION fn_calc_eqm_code(p_item_id INTEGER)
RETURNS TEXT
LANGUAGE sql IMMUTABLE STRICT
AS $$
    SELECT 'EQM-' || lpad(p_item_id::TEXT, greatest(3, length(p_item_id::TEXT)), '0');
$$;

-- The POS price rule for one item and quantity: which price tier applies,
-- the discount, the line total and the VAT inside it. Raises an error for an
-- unknown item or a quantity below 1 (the same SQLSTATEs the procedures use).
--   SELECT * FROM fn_calc_price(5, 12);
CREATE FUNCTION fn_calc_price(p_item_id INTEGER, p_quantity INTEGER)
RETURNS TABLE (
    item_id          INTEGER,
    item_name        TEXT,
    quantity         INTEGER,
    price_tier       TEXT,
    unit_price       NUMERIC,
    discount_percent NUMERIC,
    subtotal         NUMERIC,
    line_total       NUMERIC,
    vat_amount       NUMERIC,
    stock_available  INTEGER,
    is_available     BOOLEAN
)
LANGUAGE plpgsql STABLE
AS $$
#variable_conflict use_column
DECLARE
    v_item items%ROWTYPE;
    v_tier TEXT := 'Retail';
    v_unit NUMERIC;
BEGIN
    IF p_quantity IS NULL OR p_quantity <= 0 THEN
        RAISE EXCEPTION 'Quantity must be at least 1.' USING ERRCODE = '22023';
    END IF;

    SELECT * INTO v_item FROM items i
     WHERE i.item_id = p_item_id AND i.is_deleted = FALSE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Active item not found.' USING ERRCODE = 'P0002';
    END IF;

    v_unit := v_item.retail_price;
    IF v_item.wholesale_min_qty IS NOT NULL
       AND p_quantity >= v_item.wholesale_min_qty
       AND v_item.wholesale_price < v_item.retail_price THEN
        v_tier := 'Wholesale';
        v_unit := v_item.wholesale_price;
    END IF;

    RETURN QUERY SELECT
        v_item.item_id,
        v_item.item_name::TEXT,
        p_quantity,
        v_tier,
        v_unit,
        v_item.discount_percent,
        round(v_unit * p_quantity, 2),
        fn_calc_line_total(v_unit, p_quantity, v_item.discount_percent),
        fn_calc_vat(fn_calc_line_total(v_unit, p_quantity, v_item.discount_percent)),
        v_item.stock_qty,
        v_item.stock_qty >= p_quantity;
END;
$$;


-- =====================================================================
-- PART 2: Retrieving records
-- =====================================================================

-- One item with its stock status, warranty text and last sale date.
--   SELECT * FROM fn_get_item(1);
CREATE FUNCTION fn_get_item(p_item_id INTEGER)
RETURNS TABLE (
    item_id           INTEGER,
    eqm_code          TEXT,
    tier_code         TEXT,
    sku               TEXT,
    item_name         TEXT,
    price_tier        TEXT,
    retail_price      NUMERIC,
    wholesale_price   NUMERIC,
    wholesale_min_qty INTEGER,
    discount_percent  NUMERIC,
    stock_qty         INTEGER,
    low_stock_threshold INTEGER,
    stock_status      TEXT,
    warranty_days     INTEGER,
    warranty_label    TEXT,
    last_sold_at      TIMESTAMPTZ
)
LANGUAGE sql STABLE
AS $$
    SELECT i.item_id,
           fn_calc_eqm_code(i.item_id),
           i.tier_code::TEXT,
           i.sku::TEXT,
           i.item_name::TEXT,
           i.price_tier::TEXT,
           i.retail_price,
           i.wholesale_price,
           i.wholesale_min_qty,
           i.discount_percent,
           i.stock_qty,
           i.low_stock_threshold,
           CASE WHEN i.stock_qty = 0 THEN 'Out of stock'
                WHEN i.stock_qty <= i.low_stock_threshold THEN 'Low stock'
                ELSE 'In stock' END,
           i.warranty_days,
           fn_calc_warranty_label(i.warranty_days),
           (SELECT MAX(s.created_at)
              FROM sale_items si JOIN sales s ON s.sale_id = si.sale_id
             WHERE si.item_id = i.item_id)
      FROM items i
     WHERE i.item_id = p_item_id AND i.is_deleted = FALSE;
$$;

-- The customer's digital receipt (opened from the QR code, no login).
-- Returns no rows when the token does not exist.
--   SELECT * FROM fn_get_receipt('123e4567-e89b-12d3-a456-426614174000');
CREATE FUNCTION fn_get_receipt(p_token UUID)
RETURNS TABLE (
    receipt_no             TEXT,
    created_at             TIMESTAMPTZ,
    total_amount           NUMERIC,
    payment_method         TEXT,
    payment_ref            TEXT,
    cashier                TEXT,
    item_name              TEXT,
    quantity               INTEGER,
    unit_price             NUMERIC,
    line_total             NUMERIC,
    discount_percent       NUMERIC,
    warranty_duration_days INTEGER,
    warranty_end           TIMESTAMPTZ
)
LANGUAGE sql STABLE
AS $$
    SELECT s.receipt_no::TEXT, s.created_at, s.total_amount, s.payment_method::TEXT,
           s.payment_ref::TEXT, e.full_name::TEXT,
           i.item_name::TEXT, si.quantity, si.unit_price, si.line_total,
           si.discount_percent, si.warranty_duration_days, si.warranty_end
      FROM sales s
      JOIN employees e  ON e.employee_id = s.processed_by
      JOIN sale_items si ON si.sale_id = s.sale_id
      JOIN items i       ON i.item_id = si.item_id
     WHERE s.receipt_token = p_token
     ORDER BY si.sale_item_id;
$$;

-- Stock movements of one item, newest first (Inventory page, admin).
--   SELECT * FROM fn_get_stock_history(1, 20);
CREATE FUNCTION fn_get_stock_history(p_item_id INTEGER, p_limit INTEGER DEFAULT 50)
RETURNS TABLE (
    movement_id   INTEGER,
    created_at    TIMESTAMPTZ,
    movement_type TEXT,
    qty_change    INTEGER,
    stock_before  INTEGER,
    stock_after   INTEGER,
    employee_id   TEXT,
    employee_name TEXT,
    notes         TEXT
)
LANGUAGE sql STABLE
AS $$
    SELECT m.movement_id, m.created_at, m.movement_type::TEXT, m.qty_change,
           m.stock_before, m.stock_after, m.employee_id::TEXT, e.full_name::TEXT, m.notes
      FROM stock_movements m
      JOIN employees e ON e.employee_id = m.employee_id
     WHERE m.item_id = p_item_id
     ORDER BY m.created_at DESC, m.movement_id DESC
     LIMIT LEAST(GREATEST(COALESCE(p_limit, 50), 1), 500);
$$;


-- =====================================================================
-- PART 3: Searching and filtering
-- =====================================================================

-- Items: every typed word must be found in the name, model, EQM code or
-- tier code. Filters: category (Retail / Wholesale / Both) and stock status
-- (Out of stock / Low stock / In stock). total_count is the number of rows
-- before paging, so the screen can show "page 1 of N".
--   SELECT * FROM fn_list_items('fan 18', 'Both', 'In stock', 20, 0);
--   SELECT * FROM fn_list_items(p_stock_status => 'Low stock');
CREATE FUNCTION fn_list_items(
    p_search       TEXT    DEFAULT NULL,
    p_price_tier   TEXT    DEFAULT NULL,
    p_stock_status TEXT    DEFAULT NULL,
    p_limit        INTEGER DEFAULT 50,
    p_offset       INTEGER DEFAULT 0
)
RETURNS TABLE (
    item_id          INTEGER,
    eqm_code         TEXT,
    tier_code        TEXT,
    sku              TEXT,
    item_name        TEXT,
    price_tier       TEXT,
    retail_price     NUMERIC,
    wholesale_price  NUMERIC,
    wholesale_min_qty INTEGER,
    discount_percent NUMERIC,
    stock_qty        INTEGER,
    stock_status     TEXT,
    warranty_days    INTEGER,
    warranty_label   TEXT,
    total_count      BIGINT
)
LANGUAGE plpgsql STABLE
AS $$
#variable_conflict use_column
BEGIN
    IF p_price_tier IS NOT NULL AND p_price_tier NOT IN ('Retail', 'Wholesale', 'Both') THEN
        RAISE EXCEPTION 'Category must be Retail, Wholesale or Both.' USING ERRCODE = '22023';
    END IF;
    IF p_stock_status IS NOT NULL AND p_stock_status NOT IN ('Out of stock', 'Low stock', 'In stock') THEN
        RAISE EXCEPTION 'Stock status must be Out of stock, Low stock or In stock.' USING ERRCODE = '22023';
    END IF;

    RETURN QUERY
    WITH listed AS (
        SELECT i.*,
               CASE WHEN i.stock_qty = 0 THEN 'Out of stock'
                    WHEN i.stock_qty <= i.low_stock_threshold THEN 'Low stock'
                    ELSE 'In stock' END AS status
          FROM items i
         WHERE i.is_deleted = FALSE
           AND (p_price_tier IS NULL OR i.price_tier = p_price_tier)
           AND NOT EXISTS (
                SELECT 1
                  FROM regexp_split_to_table(btrim(COALESCE(p_search, '')), '\s+') AS w(word)
                 WHERE w.word <> ''
                   AND strpos(lower(concat_ws(' ', i.item_name, i.sku,
                                              fn_calc_eqm_code(i.item_id), i.tier_code)),
                              lower(w.word)) = 0)
    )
    SELECT l.item_id, fn_calc_eqm_code(l.item_id), l.tier_code::TEXT, l.sku::TEXT,
           l.item_name::TEXT, l.price_tier::TEXT, l.retail_price, l.wholesale_price,
           l.wholesale_min_qty, l.discount_percent, l.stock_qty, l.status,
           l.warranty_days, fn_calc_warranty_label(l.warranty_days),
           COUNT(*) OVER ()
      FROM listed l
     WHERE p_stock_status IS NULL OR l.status = p_stock_status
     ORDER BY l.item_name, l.item_id
     LIMIT LEAST(GREATEST(COALESCE(p_limit, 50), 1), 500)
    OFFSET GREATEST(COALESCE(p_offset, 0), 0);
END;
$$;

-- Transaction list: one row for every item sold, newest first.
--   p_query        words; every word must match the receipt number, item name,
--                  model, EQM code, cashier name/role, payment reference or
--                  "cash"/"gcash"
--   p_employee_id  only this cashier's sales (NULL = everyone)
--   p_date_from / p_date_to   inclusive Manila dates (NULL = no limit)
--   p_status       Completed | Returned | Refused (NULL = all)
--   SELECT * FROM fn_search_transactions('gcash fan', NULL, '2025-03-01', '2025-03-31');
CREATE FUNCTION fn_search_transactions(
    p_query       TEXT    DEFAULT NULL,
    p_employee_id VARCHAR DEFAULT NULL,
    p_date_from   DATE    DEFAULT NULL,
    p_date_to     DATE    DEFAULT NULL,
    p_status      TEXT    DEFAULT NULL,
    p_limit       INTEGER DEFAULT 50,
    p_offset      INTEGER DEFAULT 0
)
RETURNS TABLE (
    sale_item_id     INTEGER,
    sale_id          INTEGER,
    receipt_no       TEXT,
    receipt_token    UUID,
    created_at       TIMESTAMPTZ,
    item_id          INTEGER,
    item_name        TEXT,
    sku              TEXT,
    price_tier       TEXT,
    quantity         INTEGER,
    unit_price       NUMERIC,
    discount_percent NUMERIC,
    line_total       NUMERIC,
    payment_method   TEXT,
    payment_ref      TEXT,
    cashier_id       TEXT,
    cashier_name     TEXT,
    status           TEXT,
    return_reason    TEXT,
    returned_at      TIMESTAMPTZ
)
LANGUAGE plpgsql STABLE
AS $$
#variable_conflict use_column
BEGIN
    IF p_status IS NOT NULL AND p_status NOT IN ('Completed', 'Returned', 'Refused') THEN
        RAISE EXCEPTION 'Status must be Completed, Returned or Refused.' USING ERRCODE = '22023';
    END IF;

    RETURN QUERY
    SELECT si.sale_item_id, s.sale_id, s.receipt_no::TEXT, s.receipt_token, s.created_at,
           i.item_id, i.item_name::TEXT, i.sku::TEXT, si.price_tier::TEXT, si.quantity,
           si.unit_price, si.discount_percent, si.line_total,
           s.payment_method::TEXT, s.payment_ref::TEXT,
           s.processed_by::TEXT, e.full_name::TEXT,
           (CASE r.outcome WHEN 'Approved' THEN 'Returned'
                           WHEN 'Refused'  THEN 'Refused'
                           ELSE 'Completed' END)::TEXT,
           r.reason::TEXT, r.returned_at
      FROM sale_items si
      JOIN sales s     ON s.sale_id = si.sale_id
      JOIN items i     ON i.item_id = si.item_id
      JOIN employees e ON e.employee_id = s.processed_by
      LEFT JOIN item_returns r ON r.sale_item_id = si.sale_item_id
     WHERE (p_employee_id IS NULL OR s.processed_by = p_employee_id)
       AND (p_date_from IS NULL OR s.created_at >= p_date_from::TIMESTAMP AT TIME ZONE 'Asia/Manila')
       AND (p_date_to   IS NULL OR s.created_at <  (p_date_to + 1)::TIMESTAMP AT TIME ZONE 'Asia/Manila')
       AND (p_status IS NULL
            OR p_status = CASE r.outcome WHEN 'Approved' THEN 'Returned'
                                         WHEN 'Refused'  THEN 'Refused'
                                         ELSE 'Completed' END)
       AND NOT EXISTS (
            SELECT 1
              FROM regexp_split_to_table(btrim(COALESCE(p_query, '')), '\s+') AS w(word)
             WHERE w.word <> ''
               AND strpos(lower(concat_ws(' ',
                        s.receipt_no, '#' || s.receipt_no,
                        i.item_name, i.sku, fn_calc_eqm_code(i.item_id), i.tier_code,
                        e.full_name, e.role, s.payment_ref,
                        CASE WHEN s.payment_method = 'Cash' THEN 'cash' ELSE 'gcash' END)),
                          lower(w.word)) = 0)
     ORDER BY s.created_at DESC, si.sale_item_id DESC
     LIMIT LEAST(GREATEST(COALESCE(p_limit, 50), 1), 500)
    OFFSET GREATEST(COALESCE(p_offset, 0), 0);
END;
$$;

-- Totals for the same filters as fn_search_transactions (for paging and the
-- "Sales / Returned" boxes). Net sales do not include Approved returns.
--   SELECT * FROM fn_count_transactions('gcash', NULL, '2025-03-01', '2025-03-31');
CREATE FUNCTION fn_count_transactions(
    p_query       TEXT    DEFAULT NULL,
    p_employee_id VARCHAR DEFAULT NULL,
    p_date_from   DATE    DEFAULT NULL,
    p_date_to     DATE    DEFAULT NULL,
    p_status      TEXT    DEFAULT NULL
)
RETURNS TABLE (total_lines BIGINT, net_sales NUMERIC, returned_lines BIGINT)
LANGUAGE plpgsql STABLE
AS $$
BEGIN
    IF p_status IS NOT NULL AND p_status NOT IN ('Completed', 'Returned', 'Refused') THEN
        RAISE EXCEPTION 'Status must be Completed, Returned or Refused.' USING ERRCODE = '22023';
    END IF;

    RETURN QUERY
    SELECT COUNT(*),
           COALESCE(SUM(si.line_total) FILTER (WHERE r.outcome IS DISTINCT FROM 'Approved'), 0),
           COUNT(*) FILTER (WHERE r.outcome = 'Approved')
      FROM sale_items si
      JOIN sales s     ON s.sale_id = si.sale_id
      JOIN items i     ON i.item_id = si.item_id
      JOIN employees e ON e.employee_id = s.processed_by
      LEFT JOIN item_returns r ON r.sale_item_id = si.sale_item_id
     WHERE (p_employee_id IS NULL OR s.processed_by = p_employee_id)
       AND (p_date_from IS NULL OR s.created_at >= p_date_from::TIMESTAMP AT TIME ZONE 'Asia/Manila')
       AND (p_date_to   IS NULL OR s.created_at <  (p_date_to + 1)::TIMESTAMP AT TIME ZONE 'Asia/Manila')
       AND (p_status IS NULL
            OR p_status = CASE r.outcome WHEN 'Approved' THEN 'Returned'
                                         WHEN 'Refused'  THEN 'Refused'
                                         ELSE 'Completed' END)
       AND NOT EXISTS (
            SELECT 1
              FROM regexp_split_to_table(btrim(COALESCE(p_query, '')), '\s+') AS w(word)
             WHERE w.word <> ''
               AND strpos(lower(concat_ws(' ',
                        s.receipt_no, '#' || s.receipt_no,
                        i.item_name, i.sku, fn_calc_eqm_code(i.item_id), i.tier_code,
                        e.full_name, e.role, s.payment_ref,
                        CASE WHEN s.payment_method = 'Cash' THEN 'cash' ELSE 'gcash' END)),
                          lower(w.word)) = 0);
END;
$$;


-- =====================================================================
-- PART 4: Dashboard and reports
-- =====================================================================

-- The Dashboard numbers in ONE row (replaces five separate queries in
-- api/reports/index.php). p_employee_id = NULL means the whole store;
-- a cashier passes their own ID. Returned items are not counted.
--   SELECT * FROM fn_dashboard_summary();          -- admin
--   SELECT * FROM fn_dashboard_summary('EMP-002'); -- cashier
CREATE FUNCTION fn_dashboard_summary(p_employee_id VARCHAR DEFAULT NULL)
RETURNS TABLE (
    products           INTEGER,
    today_lines        BIGINT,
    today_income       NUMERIC,
    month_lines        BIGINT,
    month_income       NUMERIC,
    month_sales_count  BIGINT,
    last_month_income  NUMERIC
)
LANGUAGE sql STABLE
AS $$
    WITH d AS (
        SELECT (now() AT TIME ZONE 'Asia/Manila')::DATE AS today,
               date_trunc('month', now() AT TIME ZONE 'Asia/Manila')::DATE AS month_start
    ), bounds AS (
        SELECT today,
               month_start::TIMESTAMP AT TIME ZONE 'Asia/Manila' AS month_from,
               (month_start - INTERVAL '1 month')::TIMESTAMP AT TIME ZONE 'Asia/Manila' AS last_from
          FROM d
    ), kept AS (
        SELECT s.sale_id, s.created_at, si.line_total
          FROM sales s
          JOIN sale_items si ON si.sale_id = s.sale_id
          LEFT JOIN item_returns r ON r.sale_item_id = si.sale_item_id
         WHERE s.created_at >= (SELECT last_from FROM bounds)
           AND (r.return_id IS NULL OR r.outcome = 'Refused')
           AND (p_employee_id IS NULL OR s.processed_by = p_employee_id)
    )
    SELECT (SELECT COUNT(*)::INTEGER FROM items WHERE is_deleted = FALSE),
           COUNT(*) FILTER (WHERE (k.created_at AT TIME ZONE 'Asia/Manila')::DATE = b.today),
           COALESCE(SUM(k.line_total) FILTER (WHERE (k.created_at AT TIME ZONE 'Asia/Manila')::DATE = b.today), 0),
           COUNT(*) FILTER (WHERE k.created_at >= b.month_from),
           COALESCE(SUM(k.line_total) FILTER (WHERE k.created_at >= b.month_from), 0),
           COUNT(DISTINCT k.sale_id) FILTER (WHERE k.created_at >= b.month_from),
           COALESCE(SUM(k.line_total) FILTER (WHERE k.created_at < b.month_from), 0)
      FROM bounds b
      LEFT JOIN kept k ON TRUE
     GROUP BY b.today, b.month_from;
$$;

-- Income for each of the 12 months of a year (always 12 rows, 0 if no sales).
--   SELECT * FROM fn_monthly_sales(2025);
CREATE FUNCTION fn_monthly_sales(
    p_year        INTEGER DEFAULT NULL,
    p_employee_id VARCHAR DEFAULT NULL
)
RETURNS TABLE (month_no INTEGER, income NUMERIC)
LANGUAGE sql STABLE
AS $$
    WITH y AS (
        SELECT COALESCE(p_year, EXTRACT(YEAR FROM now() AT TIME ZONE 'Asia/Manila')::INTEGER) AS yr
    ), kept AS (
        SELECT EXTRACT(MONTH FROM s.created_at AT TIME ZONE 'Asia/Manila')::INTEGER AS m,
               si.line_total
          FROM sales s
          JOIN sale_items si ON si.sale_id = s.sale_id
          LEFT JOIN item_returns r ON r.sale_item_id = si.sale_item_id
         WHERE s.created_at >= make_date((SELECT yr FROM y), 1, 1)::TIMESTAMP AT TIME ZONE 'Asia/Manila'
           AND s.created_at <  make_date((SELECT yr FROM y) + 1, 1, 1)::TIMESTAMP AT TIME ZONE 'Asia/Manila'
           AND (r.return_id IS NULL OR r.outcome = 'Refused')
           AND (p_employee_id IS NULL OR s.processed_by = p_employee_id)
    )
    SELECT g.m, COALESCE(SUM(k.line_total), 0)
      FROM generate_series(1, 12) AS g(m)
      LEFT JOIN kept k ON k.m = g.m
     GROUP BY g.m
     ORDER BY g.m;
$$;

-- Sales grouped by day, week, month or year between two dates.
--   SELECT * FROM fn_report_sales_by_period('2025-01-01', '2025-03-31', 'month');
CREATE FUNCTION fn_report_sales_by_period(
    p_from        DATE,
    p_to          DATE,
    p_group       TEXT    DEFAULT 'day',
    p_employee_id VARCHAR DEFAULT NULL
)
RETURNS TABLE (
    period_start DATE,
    receipts     BIGINT,
    units        BIGINT,
    net_sales    NUMERIC,
    vat_amount   NUMERIC
)
LANGUAGE plpgsql STABLE
AS $$
BEGIN
    IF p_from IS NULL OR p_to IS NULL OR p_to < p_from THEN
        RAISE EXCEPTION 'Choose a valid date range.' USING ERRCODE = '22023';
    END IF;
    IF p_group NOT IN ('day', 'week', 'month', 'year') THEN
        RAISE EXCEPTION 'Group must be day, week, month or year.' USING ERRCODE = '22023';
    END IF;

    RETURN QUERY
    SELECT date_trunc(p_group, s.created_at AT TIME ZONE 'Asia/Manila')::DATE,
           COUNT(DISTINCT s.sale_id),
           COALESCE(SUM(si.quantity), 0)::BIGINT,
           COALESCE(SUM(si.line_total), 0),
           fn_calc_vat(COALESCE(SUM(si.line_total), 0))
      FROM sales s
      JOIN sale_items si ON si.sale_id = s.sale_id
      LEFT JOIN item_returns r ON r.sale_item_id = si.sale_item_id
     WHERE s.created_at >= p_from::TIMESTAMP AT TIME ZONE 'Asia/Manila'
       AND s.created_at <  (p_to + 1)::TIMESTAMP AT TIME ZONE 'Asia/Manila'
       AND (r.return_id IS NULL OR r.outcome = 'Refused')
       AND (p_employee_id IS NULL OR s.processed_by = p_employee_id)
     GROUP BY 1
     ORDER BY 1;
END;
$$;

-- Sales of each employee between two dates (Employee page / admin report).
-- Employees without sales are listed with zeros.
--   SELECT * FROM fn_report_employee_sales('2025-01-01', '2025-12-31');
CREATE FUNCTION fn_report_employee_sales(p_from DATE, p_to DATE)
RETURNS TABLE (
    employee_id     TEXT,
    full_name       TEXT,
    role            TEXT,
    receipts        BIGINT,
    units           BIGINT,
    gross_sales     NUMERIC,
    returned_amount NUMERIC,
    net_sales       NUMERIC,
    average_sale    NUMERIC
)
LANGUAGE plpgsql STABLE
AS $$
#variable_conflict use_column
BEGIN
    IF p_from IS NULL OR p_to IS NULL OR p_to < p_from THEN
        RAISE EXCEPTION 'Choose a valid date range.' USING ERRCODE = '22023';
    END IF;

    RETURN QUERY
    WITH lines AS (
        SELECT s.processed_by, s.sale_id, si.quantity, si.line_total,
               (r.outcome IS NOT DISTINCT FROM 'Approved') AS is_returned
          FROM sales s
          JOIN sale_items si ON si.sale_id = s.sale_id
          LEFT JOIN item_returns r ON r.sale_item_id = si.sale_item_id
         WHERE s.created_at >= p_from::TIMESTAMP AT TIME ZONE 'Asia/Manila'
           AND s.created_at <  (p_to + 1)::TIMESTAMP AT TIME ZONE 'Asia/Manila'
    )
    SELECT e.employee_id::TEXT, e.full_name::TEXT, e.role::TEXT,
           COUNT(DISTINCT l.sale_id) FILTER (WHERE NOT l.is_returned),
           COALESCE(SUM(l.quantity) FILTER (WHERE NOT l.is_returned), 0)::BIGINT,
           COALESCE(SUM(l.line_total), 0),
           COALESCE(SUM(l.line_total) FILTER (WHERE l.is_returned), 0),
           COALESCE(SUM(l.line_total) FILTER (WHERE NOT l.is_returned), 0),
           COALESCE(round(SUM(l.line_total) FILTER (WHERE NOT l.is_returned)
                    / NULLIF(COUNT(DISTINCT l.sale_id) FILTER (WHERE NOT l.is_returned), 0), 2), 0)
      FROM employees e
      LEFT JOIN lines l ON l.processed_by = e.employee_id
     GROUP BY e.employee_id, e.full_name, e.role
     ORDER BY 8 DESC, e.employee_id;
END;
$$;

-- Best sellers between two dates, by revenue or by units sold.
--   SELECT * FROM fn_report_top_items('2025-01-01', '2025-12-31', 10, 'units');
CREATE FUNCTION fn_report_top_items(
    p_from     DATE,
    p_to       DATE,
    p_limit    INTEGER DEFAULT 10,
    p_order_by TEXT    DEFAULT 'revenue'
)
RETURNS TABLE (
    rank        BIGINT,
    item_id     INTEGER,
    eqm_code    TEXT,
    item_name   TEXT,
    units_sold  BIGINT,
    receipts    BIGINT,
    revenue     NUMERIC
)
LANGUAGE plpgsql STABLE
AS $$
BEGIN
    IF p_from IS NULL OR p_to IS NULL OR p_to < p_from THEN
        RAISE EXCEPTION 'Choose a valid date range.' USING ERRCODE = '22023';
    END IF;
    IF p_order_by NOT IN ('revenue', 'units') THEN
        RAISE EXCEPTION 'Order must be revenue or units.' USING ERRCODE = '22023';
    END IF;

    RETURN QUERY
    SELECT ROW_NUMBER() OVER (ORDER BY
               CASE WHEN p_order_by = 'units' THEN t.units ELSE t.revenue END DESC, t.item_id),
           t.item_id, fn_calc_eqm_code(t.item_id), t.item_name, t.units, t.receipts, t.revenue
      FROM (
        SELECT i.item_id, i.item_name::TEXT AS item_name,
               SUM(si.quantity)::BIGINT AS units,
               COUNT(DISTINCT si.sale_id) AS receipts,
               SUM(si.line_total) AS revenue
          FROM sale_items si
          JOIN sales s ON s.sale_id = si.sale_id
          JOIN items i ON i.item_id = si.item_id
          LEFT JOIN item_returns r ON r.sale_item_id = si.sale_item_id
         WHERE s.created_at >= p_from::TIMESTAMP AT TIME ZONE 'Asia/Manila'
           AND s.created_at <  (p_to + 1)::TIMESTAMP AT TIME ZONE 'Asia/Manila'
           AND (r.return_id IS NULL OR r.outcome = 'Refused')
         GROUP BY i.item_id, i.item_name
      ) t
     ORDER BY 1
     LIMIT LEAST(GREATEST(COALESCE(p_limit, 10), 1), 200);
END;
$$;

-- Items that are out of stock or at/below their low-stock limit, with the
-- quantity needed to reach twice the limit (a simple restock suggestion).
--   SELECT * FROM fn_report_low_stock();
CREATE FUNCTION fn_report_low_stock()
RETURNS TABLE (
    item_id             INTEGER,
    eqm_code            TEXT,
    item_name           TEXT,
    stock_qty           INTEGER,
    low_stock_threshold INTEGER,
    stock_status        TEXT,
    suggested_restock   INTEGER
)
LANGUAGE sql STABLE
AS $$
    SELECT i.item_id, fn_calc_eqm_code(i.item_id), i.item_name::TEXT,
           i.stock_qty, i.low_stock_threshold,
           CASE WHEN i.stock_qty = 0 THEN 'Out of stock' ELSE 'Low stock' END,
           GREATEST(i.low_stock_threshold * 2 - i.stock_qty, 0)
      FROM items i
     WHERE i.is_deleted = FALSE
       AND i.stock_qty <= i.low_stock_threshold
     ORDER BY i.stock_qty, i.item_name;
$$;

-- Dead stock: in stock but not sold for p_days days (default 90 = 3 months).
-- Same rule as the v_inventory_health view, with the value of the stock.
--   SELECT * FROM fn_report_dead_stock(90);
CREATE FUNCTION fn_report_dead_stock(p_days INTEGER DEFAULT 90)
RETURNS TABLE (
    item_id                    INTEGER,
    eqm_code                   TEXT,
    item_name                  TEXT,
    stock_qty                  INTEGER,
    last_sold_at               TIMESTAMPTZ,
    days_since_sale            INTEGER,
    stock_value                NUMERIC,
    suggested_discount_percent INTEGER
)
LANGUAGE plpgsql STABLE
AS $$
BEGIN
    IF p_days IS NULL OR p_days < 1 THEN
        RAISE EXCEPTION 'Days must be at least 1.' USING ERRCODE = '22023';
    END IF;

    RETURN QUERY
    SELECT i.item_id, fn_calc_eqm_code(i.item_id), i.item_name::TEXT, i.stock_qty,
           ls.last_sold_at,
           CASE WHEN ls.last_sold_at IS NULL THEN NULL
                ELSE (CURRENT_DATE - (ls.last_sold_at AT TIME ZONE 'Asia/Manila')::DATE) END,
           round(i.stock_qty * i.retail_price, 2),
           15
      FROM items i
      LEFT JOIN LATERAL (
            SELECT MAX(s.created_at) AS last_sold_at
              FROM sale_items si JOIN sales s ON s.sale_id = si.sale_id
             WHERE si.item_id = i.item_id
      ) ls ON TRUE
     WHERE i.is_deleted = FALSE
       AND i.stock_qty > 0
       AND (ls.last_sold_at IS NULL OR ls.last_sold_at < now() - make_interval(days => p_days))
     ORDER BY i.stock_qty * i.retail_price DESC, i.item_name;
END;
$$;

-- Returns report: per item, how many returns were approved or refused and
-- the money given back, for returns decided between two dates.
--   SELECT * FROM fn_report_returns('2025-01-01', '2025-12-31');
CREATE FUNCTION fn_report_returns(p_from DATE, p_to DATE)
RETURNS TABLE (
    item_id          INTEGER,
    item_name        TEXT,
    approved_returns BIGINT,
    refused_returns  BIGINT,
    units_returned   BIGINT,
    amount_returned  NUMERIC,
    restocked_units  BIGINT
)
LANGUAGE plpgsql STABLE
AS $$
BEGIN
    IF p_from IS NULL OR p_to IS NULL OR p_to < p_from THEN
        RAISE EXCEPTION 'Choose a valid date range.' USING ERRCODE = '22023';
    END IF;

    RETURN QUERY
    SELECT i.item_id, i.item_name::TEXT,
           COUNT(*) FILTER (WHERE r.outcome = 'Approved'),
           COUNT(*) FILTER (WHERE r.outcome = 'Refused'),
           COALESCE(SUM(r.return_qty) FILTER (WHERE r.outcome = 'Approved'), 0)::BIGINT,
           COALESCE(SUM(si.line_total) FILTER (WHERE r.outcome = 'Approved'), 0),
           COALESCE(SUM(r.return_qty) FILTER (WHERE r.outcome = 'Approved' AND r.restock_item), 0)::BIGINT
      FROM item_returns r
      JOIN sale_items si ON si.sale_item_id = r.sale_item_id
      JOIN items i       ON i.item_id = si.item_id
     WHERE r.returned_at >= p_from::TIMESTAMP AT TIME ZONE 'Asia/Manila'
       AND r.returned_at <  (p_to + 1)::TIMESTAMP AT TIME ZONE 'Asia/Manila'
     GROUP BY i.item_id, i.item_name
     ORDER BY 6 DESC, i.item_name;
END;
$$;


-- =====================================================================
-- PART 5: Permissions (only when the Admin / Cashier roles exist)
-- =====================================================================
-- Functions are executable by PUBLIC by default. Remove that, then give:
--   bne_admin   every function
--   bne_cashier the functions that only need tables a cashier can read
--               (no stock history / reports that need admin-only tables)
DO $$
DECLARE
    v_fn RECORD;
BEGIN
    FOR v_fn IN
        SELECT p.proname, oidvectortypes(p.proargtypes) AS args
          FROM pg_proc p
          JOIN pg_namespace n ON n.oid = p.pronamespace
         WHERE n.nspname = 'public' AND p.prokind = 'f'
           AND (p.proname LIKE 'fn\_calc\_%' ESCAPE '\'
             OR p.proname LIKE 'fn\_get\_%' ESCAPE '\'
             OR p.proname LIKE 'fn\_list\_%' ESCAPE '\'
             OR p.proname LIKE 'fn\_search\_transactions' ESCAPE '\'
             OR p.proname LIKE 'fn\_count\_%' ESCAPE '\'
             OR p.proname LIKE 'fn\_dashboard\_%' ESCAPE '\'
             OR p.proname LIKE 'fn\_monthly\_%' ESCAPE '\'
             OR p.proname LIKE 'fn\_report\_%' ESCAPE '\')
    LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION public.%I(%s) FROM PUBLIC', v_fn.proname, v_fn.args);
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'bne_admin') THEN
            EXECUTE format('GRANT EXECUTE ON FUNCTION public.%I(%s) TO bne_admin', v_fn.proname, v_fn.args);
        END IF;
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'bne_cashier')
           AND v_fn.proname IN (
               'fn_calc_vat', 'fn_calc_line_total', 'fn_calc_warranty_label', 'fn_calc_eqm_code',
               'fn_calc_price', 'fn_get_item', 'fn_get_receipt', 'fn_list_items',
               'fn_search_transactions', 'fn_count_transactions',
               'fn_dashboard_summary', 'fn_monthly_sales')
        THEN
            EXECUTE format('GRANT EXECUTE ON FUNCTION public.%I(%s) TO bne_cashier', v_fn.proname, v_fn.args);
        END IF;
    END LOOP;
END;
$$;


-- =====================================================================
-- PART 6: Try them (read-only; run one at a time, like the other files)
-- =====================================================================
-- Calculations
-- SELECT fn_calc_vat(112.00) AS vat, fn_calc_line_total(100, 3, 10) AS line_total,
--        fn_calc_warranty_label(365) AS one_year, fn_calc_warranty_label(150) AS five_months,
--        fn_calc_eqm_code(7) AS code;
-- SELECT * FROM fn_calc_price((SELECT MIN(item_id) FROM items WHERE is_deleted = FALSE), 12);
--
-- Retrieve
-- SELECT * FROM fn_get_item((SELECT MIN(item_id) FROM items WHERE is_deleted = FALSE));
-- SELECT * FROM fn_get_stock_history((SELECT MIN(item_id) FROM items), 10);
--
-- Search and filter
-- SELECT item_name, stock_qty, stock_status, total_count FROM fn_list_items('fan 18', 'Both', NULL, 10, 0);
-- SELECT item_name, stock_qty FROM fn_list_items(p_stock_status => 'Low stock');
-- SELECT receipt_no, item_name, line_total, status
--   FROM fn_search_transactions('gcash', NULL, CURRENT_DATE - 30, CURRENT_DATE, NULL, 20, 0);
-- SELECT * FROM fn_count_transactions('gcash', NULL, CURRENT_DATE - 30, CURRENT_DATE);
--
-- Dashboard and reports
-- SELECT * FROM fn_dashboard_summary();
-- SELECT * FROM fn_monthly_sales();
-- SELECT * FROM fn_report_sales_by_period(CURRENT_DATE - 90, CURRENT_DATE, 'week');
-- SELECT * FROM fn_report_employee_sales(date_trunc('month', CURRENT_DATE)::DATE, CURRENT_DATE);
-- SELECT * FROM fn_report_top_items(CURRENT_DATE - 365, CURRENT_DATE, 5, 'units');
-- SELECT * FROM fn_report_low_stock();
-- SELECT * FROM fn_report_dead_stock(90);
-- SELECT * FROM fn_report_returns(CURRENT_DATE - 365, CURRENT_DATE);