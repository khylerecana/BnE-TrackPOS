/* =====================================================================
   BnE_db_access_control.sql
   Role-based access control: Admin and Cashier

   HOW TO RUN IT (pgAdmin, connected to bne_db as postgres)
     1. Install BnE_db_procedures.sql after the schema and migration.
     2. Highlight PART 0 to PART 4 together, then press F5.
     3. Configure the application connection to use the appropriate role.
     4. PART 5 and PART 6: highlight ONE test at a time, then F5.
        "permission denied" is the expected result where noted.
     5. If a test leaves an error state, run:  ROLLBACK; RESET ROLE;
   Do NOT run the whole file at once.
   ===================================================================== */


-- =====================================================================
-- PART 0: Remove the extra roles from the older version (if they exist)
-- =====================================================================
DO $$
DECLARE
    r TEXT;
BEGIN
    FOREACH r IN ARRAY ARRAY['bne_app', 'admin_user', 'cashier_user']
    LOOP
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
            EXECUTE format('DROP OWNED BY %I', r);
            EXECUTE format('DROP ROLE %I', r);
        END IF;
    END LOOP;
END $$;


-- =====================================================================
-- PART 1: Roles
-- =====================================================================
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'bne_admin') THEN
        CREATE ROLE bne_admin NOLOGIN;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'bne_cashier') THEN
        CREATE ROLE bne_cashier NOLOGIN;
    END IF;
END $$;


-- =====================================================================
-- PART 2: Remove default access first (least privilege)
-- =====================================================================
REVOKE CONNECT ON DATABASE bne_db FROM PUBLIC;
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM PUBLIC, bne_admin, bne_cashier;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM PUBLIC, bne_admin, bne_cashier;

GRANT CONNECT ON DATABASE bne_db TO bne_admin, bne_cashier;
GRANT USAGE ON SCHEMA public TO bne_admin, bne_cashier;


-- =====================================================================
-- PART 3: Functions and triggers
-- =====================================================================

-- A sale deducts stock even though cashiers can't edit stock
ALTER FUNCTION fn_deduct_stock_on_sale() SECURITY DEFINER SET search_path = public, pg_temp;

-- A restocked return adds the stock back
CREATE OR REPLACE FUNCTION fn_restock_on_return()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE
    v_item INT;
    v_qty INT;
    v_receipt VARCHAR(30);
    v_before INT;
BEGIN
    IF EXISTS (SELECT 1 FROM item_returns
               WHERE sale_item_id = NEW.sale_item_id AND return_id <> NEW.return_id) THEN
        RAISE EXCEPTION 'This sale line already has a return decision.';
    END IF;

    IF NEW.outcome <> 'Approved' OR NOT NEW.restock_item THEN
        RETURN NEW;
    END IF;

    SELECT si.item_id, si.quantity, s.receipt_no
    INTO v_item, v_qty, v_receipt
    FROM sale_items si
    JOIN sales s ON s.sale_id = si.sale_id
    WHERE si.sale_item_id = NEW.sale_item_id;

    SELECT stock_qty INTO v_before
    FROM items
    WHERE item_id = v_item AND is_deleted = FALSE
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN NEW;
    END IF;

    UPDATE items SET stock_qty = v_before + v_qty, updated_at = NOW() WHERE item_id = v_item;

    INSERT INTO stock_movements (item_id, employee_id, movement_type, qty_change,
                                 stock_before, stock_after, notes)
    VALUES (v_item, NEW.processed_by, 'Return', v_qty, v_before, v_before + v_qty,
            'Return from receipt #' || v_receipt);

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_restock_on_return ON item_returns;
CREATE TRIGGER trg_restock_on_return
AFTER INSERT ON item_returns
FOR EACH ROW EXECUTE FUNCTION fn_restock_on_return();

-- Functions are not executable by everyone
REVOKE EXECUTE ON FUNCTION
    fn_generate_employee_id(), fn_deduct_stock_on_sale(), fn_protect_audit_logs(),
    fn_label_employee_session(), fn_set_sale_item_search(), fn_refresh_search_on_return(),
    fn_restock_on_return(),
    fn_search_text(TEXT, INT, NUMERIC, NUMERIC, TEXT, TIMESTAMPTZ, TEXT, TEXT, TEXT, TEXT)
FROM PUBLIC;


-- =====================================================================
-- PART 4: Privileges (no role gets DELETE)
-- =====================================================================

-- Runtime roles read tables directly; procedures own all application writes.
GRANT SELECT ON employees, items, sales, sale_items, item_returns,
    stock_movements, audit_logs, employee_sessions TO bne_admin;
GRANT SELECT ON v_inventory_health, v_employee_daily_performance, v_item_warranty_status TO bne_admin;

-- CASHIER
GRANT SELECT (employee_id, full_name, username, role, phone, photo_url, is_active, created_at)
    ON employees TO bne_cashier;                      -- no password_hash
GRANT SELECT ON items, sales, sale_items, item_returns, employee_sessions TO bne_cashier;

-- Only administrators receive the inventory and employee mutation procedures.
DO $$
DECLARE
    v_proc RECORD;
BEGIN
    FOR v_proc IN
        SELECT p.proname, oidvectortypes(p.proargtypes) AS arguments
          FROM pg_proc p
          JOIN pg_namespace n ON n.oid = p.pronamespace
         WHERE n.nspname = 'public' AND p.prokind = 'p' AND p.proname LIKE 'sp\_%' ESCAPE '\'
    LOOP
        EXECUTE format('GRANT EXECUTE ON PROCEDURE public.%I(%s) TO bne_admin',
                       v_proc.proname, v_proc.arguments);
        IF v_proc.proname IN (
            'sp_write_audit', 'sp_start_employee_session', 'sp_end_employee_session',
            'sp_create_sale', 'sp_create_return'
        ) THEN
            EXECUTE format('GRANT EXECUTE ON PROCEDURE public.%I(%s) TO bne_cashier',
                           v_proc.proname, v_proc.arguments);
        END IF;
    END LOOP;
END;
$$;


-- =====================================================================
-- PART 5: CASHIER tests (one at a time)
-- =====================================================================
SET ROLE bne_cashier; SELECT item_name, retail_price, stock_qty FROM items LIMIT 5;   -- works
SET ROLE bne_cashier; SELECT employee_id, full_name FROM employees;                   -- works
SET ROLE bne_cashier; SELECT password_hash FROM employees;                            -- denied
SET ROLE bne_cashier; SELECT * FROM audit_logs;                                       -- denied
SET ROLE bne_cashier; UPDATE items SET retail_price = 1 WHERE item_id = 1;            -- denied
SET ROLE bne_cashier; UPDATE items SET stock_qty = 999 WHERE item_id = 1;             -- denied
SET ROLE bne_cashier; DELETE FROM sales WHERE sale_id = 1;                            -- denied

-- A cashier sale works and stock goes down (rolled back, nothing is saved).
BEGIN;
SET LOCAL ROLE bne_cashier;
DO $$
DECLARE
    v_item RECORD;
    v_employee VARCHAR(20);
    v_subtotal NUMERIC(12, 2);
    v_total NUMERIC(12, 2);
    v_receipt VARCHAR(30);
    v_sale_id INTEGER;
    v_token UUID;
    v_created_at TIMESTAMPTZ;
BEGIN
    SELECT employee_id INTO v_employee
      FROM employees WHERE role = 'Cashier' AND is_active
     ORDER BY employee_id LIMIT 1;
    SELECT item_id, retail_price, discount_percent, warranty_days
      INTO v_item
      FROM items WHERE stock_qty > 1 AND is_deleted = FALSE
     ORDER BY item_id LIMIT 1;
    v_subtotal := v_item.retail_price;
    v_total := round(v_subtotal * (100 - v_item.discount_percent) / 100, 2);

    CALL sp_create_sale(
        v_employee, v_subtotal, round(v_subtotal - v_total, 2),
        round(v_total - v_total / 1.12, 2), v_total, 'Cash',
        ceil(v_total / 100) * 100, ceil(v_total / 100) * 100 - v_total, NULL,
        jsonb_build_array(jsonb_build_object(
            'item_id', v_item.item_id, 'quantity', 1, 'price_tier', 'Retail',
            'unit_price', v_item.retail_price, 'line_total', v_total,
            'discount_percent', v_item.discount_percent,
            'warranty_duration_days', v_item.warranty_days,
            'warranty_end', NOW() + v_item.warranty_days * INTERVAL '1 day'
        )),
        v_receipt, v_sale_id, v_token, v_created_at
    );
    RAISE NOTICE 'Test sale % created; stock deduction is rolled back with this transaction.', v_receipt;
END;
$$;

ROLLBACK;


-- =====================================================================
-- PART 6: ADMIN tests (one at a time)
-- =====================================================================
RESET ROLE;
SET ROLE bne_admin; SELECT * FROM audit_logs ORDER BY audit_id DESC LIMIT 5;          -- works
SET ROLE bne_admin; UPDATE audit_logs SET details = 'x' WHERE audit_id = 1;           -- denied
SET ROLE bne_admin; DELETE FROM employees WHERE employee_id = 'EMP-004';              -- denied
SET ROLE bne_admin; UPDATE items SET retail_price = 150 WHERE item_id = 1;            -- denied
BEGIN; SET LOCAL ROLE bne_admin; CALL sp_set_item_discount(1, 10); ROLLBACK;           -- works
RESET ROLE;

-- Proof of the grants
SELECT grantee, table_name, privilege_type
FROM information_schema.role_table_grants
WHERE grantee IN ('bne_admin', 'bne_cashier')
ORDER BY grantee, table_name, privilege_type;