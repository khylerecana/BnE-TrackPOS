/* =====================================================================
   BnE_db_access_control.sql
   Role-based access control: Admin and Cashier

   HOW TO RUN IT (pgAdmin, connected to bne_db as postgres)
     1. Highlight PART 0 to PART 4 together, then press F5.
     2. Apply the PHP changes before using the app again.
     3. PART 5 and PART 6: highlight ONE test at a time, then F5.
        "permission denied" is the expected result where noted.
     4. If a test leaves an error state, run:  ROLLBACK; RESET ROLE;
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

-- ADMIN
GRANT SELECT, INSERT, UPDATE ON employees, items TO bne_admin;
GRANT SELECT, INSERT ON sales, sale_items, item_returns, stock_movements, audit_logs TO bne_admin;
GRANT SELECT, UPDATE (logout_at) ON employee_sessions TO bne_admin;
GRANT SELECT ON v_inventory_health, v_employee_daily_performance, v_item_warranty_status TO bne_admin;
GRANT USAGE ON SEQUENCE employee_id_seq, items_item_id_seq, sales_sale_id_seq,
    sale_items_sale_item_id_seq, item_returns_return_id_seq,
    stock_movements_movement_id_seq, audit_logs_audit_id_seq TO bne_admin;

-- CASHIER
GRANT SELECT (employee_id, full_name, username, role, phone, photo_url, is_active, created_at)
    ON employees TO bne_cashier;                      -- no password_hash
GRANT SELECT ON items TO bne_cashier;
GRANT UPDATE (updated_at) ON items TO bne_cashier;    -- needed to lock rows at checkout
GRANT SELECT, INSERT ON sales, sale_items, item_returns TO bne_cashier;
GRANT SELECT, UPDATE (logout_at) ON employee_sessions TO bne_cashier;
GRANT INSERT ON audit_logs TO bne_cashier;            -- can add, cannot view
GRANT USAGE ON SEQUENCE sales_sale_id_seq, sale_items_sale_item_id_seq,
    item_returns_return_id_seq, audit_logs_audit_id_seq TO bne_cashier;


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

-- A cashier sale works and stock goes down (rolled back, nothing is saved)
-- A cashier sale works and stock goes down (rolled back, nothing is saved)

-- STEP 1: Stock BEFORE (highlight and run)
SELECT item_id, item_name, stock_qty FROM items
WHERE item_id = (SELECT MIN(item_id) FROM items WHERE stock_qty > 1 AND is_deleted = FALSE);

-- STEP 2: Sell one as cashier; the result is the stock AFTER (highlight and run)
BEGIN;
SET LOCAL ROLE bne_cashier;
INSERT INTO sales (receipt_no, processed_by, subtotal, total_amount, payment_method)
VALUES ('999999999', 'EMP-002', 100, 100, 'Cash');
INSERT INTO sale_items (sale_id, item_id, price_tier, quantity, unit_price, line_total)
SELECT currval('sales_sale_id_seq'), item_id, 'Retail', 1, retail_price, retail_price
FROM items WHERE stock_qty > 1 AND is_deleted = FALSE ORDER BY item_id LIMIT 1;
SELECT item_id, item_name, stock_qty FROM items
WHERE item_id = (SELECT item_id FROM sale_items WHERE sale_id = currval('sales_sale_id_seq'));

-- STEP 3: Undo the test sale (highlight and run)
ROLLBACK;


-- =====================================================================
-- PART 6: ADMIN tests (one at a time)
-- =====================================================================
RESET ROLE;
SET ROLE bne_admin; SELECT * FROM audit_logs ORDER BY audit_id DESC LIMIT 5;          -- works
SET ROLE bne_admin; UPDATE audit_logs SET details = 'x' WHERE audit_id = 1;           -- denied
SET ROLE bne_admin; DELETE FROM employees WHERE employee_id = 'EMP-004';              -- denied
BEGIN; SET LOCAL ROLE bne_admin; UPDATE items SET retail_price = 150 WHERE item_id = 1; ROLLBACK;  -- works
RESET ROLE;

-- Proof of the grants
SELECT grantee, table_name, privilege_type
FROM information_schema.role_table_grants
WHERE grantee IN ('bne_admin', 'bne_cashier')
ORDER BY grantee, table_name, privilege_type;