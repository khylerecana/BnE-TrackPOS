/* =====================================================================
   BnE_db_triggers.sql
   Database TRIGGERS for BnE TrackPOS. They run inside the database, so
   the rules hold no matter which program writes the data (the PHP API,
   a script, or someone typing SQL in pgAdmin).

     1. Audit logging         every change to items and employees is
                              copied to db_audit_trail (append-only)
     2. Data validation       employees, items, sales, sold lines, stock
                              movements; no hard deletes of business data
     3. Automatic calculation VAT, cash change, warranty end date,
                              updated_at
     4. Inventory adjustments low / out-of-stock alerts that close
                              themselves when the item is restocked;
                              stock ledger must add up
     5. Transaction monitoring high-value sales, large discounts and
                              many returns by one employee are flagged

   ALREADY IN THE PROJECT (not repeated here)
     trg_generate_employee_id, trg_deduct_stock_on_sale (stock goes down on
     a sale + Sale movement), trg_protect_audit_logs, trg_label_employee_session
     (BnE_db_queries.sql) / trg_restock_on_return (BnE_db_access_control.sql) /
     trg_sale_item_search, trg_return_search (BnE_db_index.sql).
   The PHP API keeps writing the business-level entries to audit_logs
   ("Recorded sale #1001"). The triggers below add a second, lower-level
   record, so they never duplicate those entries.

   INSTALL ORDER
     BnE_db_queries.sql -> BnE_db_migration.sql -> BnE_db_procedures.sql
     -> BnE_db_triggers.sql (this file)
     BnE_db_functions.sql and BnE_db_access_control.sql can go before or after.

     psql -U postgres -d bne_db -f database/BnE_db_triggers.sql

   Safe to run again: tables use IF NOT EXISTS and every trigger is dropped
   and created again.

   WHO CHANGED IT?
     The API tells the database who is logged in with
         SELECT set_config('bne.employee_id', 'EMP-002', false);
     (done once per request in api/config/db.php). The triggers save that ID
     in changed_by. Direct SQL has no ID, so changed_by stays empty and
     db_user shows the PostgreSQL account that did it.

   SALES MADE BY THE GENERATOR
     Receipts with register_no = 'GENERATED' (BnE_db_generate.sql) are test
     data, so the monitoring trigger ignores them. The validation triggers
     still check them (they pass: the generator uses the same formulas).

   PART 9 at the end TESTS every trigger. Each test runs inside a DO block
   that is rolled back, so nothing is saved and it is safe to run the whole
   file or just one test. Read the results in the NOTICE messages.
   ===================================================================== */


-- =====================================================================
-- PART 1: Tables the triggers write to
-- =====================================================================

-- Row-level audit trail for items and employees.
-- old_data / new_data hold only the columns that changed (the whole row for
-- INSERT and DELETE). Passwords and photos are never copied: they show as
-- "[redacted]".
CREATE TABLE IF NOT EXISTS db_audit_trail (
    trail_id       BIGSERIAL PRIMARY KEY,
    table_name     VARCHAR(40) NOT NULL,
    operation      VARCHAR(10) NOT NULL CHECK (operation IN ('INSERT', 'UPDATE', 'DELETE')),
    record_id      VARCHAR(40) NOT NULL,
    changed_fields TEXT[],
    old_data       JSONB,
    new_data       JSONB,
    changed_by     VARCHAR(20),                       -- employee from bne.employee_id
    db_user        TEXT NOT NULL DEFAULT session_user, -- PostgreSQL account
    changed_at     TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_db_audit_trail_record
    ON db_audit_trail (table_name, record_id, changed_at DESC);

-- Low-stock and out-of-stock alerts. resolved_at is filled by the trigger
-- when the item is restocked.
CREATE TABLE IF NOT EXISTS stock_alerts (
    alert_id    SERIAL PRIMARY KEY,
    item_id     INTEGER NOT NULL REFERENCES items(item_id),
    alert_type  VARCHAR(20) NOT NULL CHECK (alert_type IN ('Low stock', 'Out of stock')),
    stock_qty   INTEGER NOT NULL,
    threshold   INTEGER NOT NULL,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    resolved_at TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_stock_alerts_open
    ON stock_alerts (item_id) WHERE resolved_at IS NULL;

-- Suspicious or unusual transactions for an admin to review.
CREATE TABLE IF NOT EXISTS transaction_alerts (
    alert_id        SERIAL PRIMARY KEY,
    alert_type      VARCHAR(30) NOT NULL
                    CHECK (alert_type IN ('High value sale', 'Large discount', 'Frequent returns')),
    severity        VARCHAR(10) NOT NULL CHECK (severity IN ('Info', 'Warning', 'High')),
    sale_id         INTEGER REFERENCES sales(sale_id),
    return_id       INTEGER REFERENCES item_returns(return_id),
    employee_id     VARCHAR(20) REFERENCES employees(employee_id),
    details         TEXT NOT NULL,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    acknowledged_at TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_transaction_alerts_open
    ON transaction_alerts (created_at DESC) WHERE acknowledged_at IS NULL;


-- =====================================================================
-- PART 2: Audit logging
-- =====================================================================

-- One generic function for every audited table.
--   TG_ARGV[0] = name of the primary key column
--   TG_ARGV[1] = columns to ignore, comma separated (optional)
-- An UPDATE that changes nothing except ignored columns is not logged.
CREATE OR REPLACE FUNCTION fn_trg_audit_row()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_pk      TEXT   := TG_ARGV[0];
    v_ignore  TEXT[] := string_to_array(COALESCE(TG_ARGV[1], ''), ',');
    v_redact  TEXT[] := ARRAY['password_hash', 'photo_url'];
    v_old     JSONB;
    v_new     JSONB;
    v_row     JSONB;
    v_changed TEXT[];
    v_old_out JSONB;
    v_new_out JSONB;
BEGIN
    v_old := CASE WHEN TG_OP <> 'INSERT' THEN to_jsonb(OLD) END;
    v_new := CASE WHEN TG_OP <> 'DELETE' THEN to_jsonb(NEW) END;
    v_row := COALESCE(v_new, v_old);

    IF TG_OP = 'UPDATE' THEN
        SELECT array_agg(n.key ORDER BY n.key) INTO v_changed
          FROM jsonb_each(v_new) AS n
         WHERE v_old -> n.key IS DISTINCT FROM n.value
           AND n.key <> ALL (v_ignore);
        IF v_changed IS NULL THEN
            RETURN NULL;              -- only ignored columns changed
        END IF;
        SELECT jsonb_object_agg(k, CASE WHEN k = ANY (v_redact) THEN to_jsonb('[redacted]'::TEXT)
                                        ELSE v_old -> k END),
               jsonb_object_agg(k, CASE WHEN k = ANY (v_redact) THEN to_jsonb('[redacted]'::TEXT)
                                        ELSE v_new -> k END)
          INTO v_old_out, v_new_out
          FROM unnest(v_changed) AS k;
    ELSE
        SELECT jsonb_object_agg(r.key, CASE WHEN r.key = ANY (v_redact)
                                            THEN to_jsonb('[redacted]'::TEXT) ELSE r.value END)
          INTO v_new_out
          FROM jsonb_each(v_row) AS r;
        IF TG_OP = 'DELETE' THEN
            v_old_out := v_new_out;
            v_new_out := NULL;
        END IF;
    END IF;

    INSERT INTO db_audit_trail (table_name, operation, record_id, changed_fields,
                                old_data, new_data, changed_by)
    VALUES (TG_TABLE_NAME, TG_OP, v_row ->> v_pk, v_changed, v_old_out, v_new_out,
            NULLIF(current_setting('bne.employee_id', TRUE), ''));
    RETURN NULL;
END;
$$;

-- Items: stock_qty is left out on purpose (every change is already in
-- stock_movements); updated_at changes alone are not worth a row.
DROP TRIGGER IF EXISTS trg_audit_items_insdel ON items;
CREATE TRIGGER trg_audit_items_insdel
AFTER INSERT OR DELETE ON items
FOR EACH ROW EXECUTE FUNCTION fn_trg_audit_row('item_id', 'updated_at,stock_qty');

DROP TRIGGER IF EXISTS trg_audit_items_upd ON items;
CREATE TRIGGER trg_audit_items_upd
AFTER UPDATE ON items
FOR EACH ROW WHEN (OLD.* IS DISTINCT FROM NEW.*)
EXECUTE FUNCTION fn_trg_audit_row('item_id', 'updated_at,stock_qty');

DROP TRIGGER IF EXISTS trg_audit_employees_insdel ON employees;
CREATE TRIGGER trg_audit_employees_insdel
AFTER INSERT OR DELETE ON employees
FOR EACH ROW EXECUTE FUNCTION fn_trg_audit_row('employee_id', '');

DROP TRIGGER IF EXISTS trg_audit_employees_upd ON employees;
CREATE TRIGGER trg_audit_employees_upd
AFTER UPDATE ON employees
FOR EACH ROW WHEN (OLD.* IS DISTINCT FROM NEW.*)
EXECUTE FUNCTION fn_trg_audit_row('employee_id', '');

-- Append-only tables: no UPDATE and no DELETE, for anyone (same idea as
-- trg_protect_audit_logs). Also used for the stock ledger.
CREATE OR REPLACE FUNCTION fn_trg_block_change()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION '% is append-only: rows cannot be updated or deleted.', TG_TABLE_NAME
        USING ERRCODE = '42501';
END;
$$;

DROP TRIGGER IF EXISTS trg_protect_db_audit_trail ON db_audit_trail;
CREATE TRIGGER trg_protect_db_audit_trail
BEFORE UPDATE OR DELETE ON db_audit_trail
FOR EACH ROW EXECUTE FUNCTION fn_trg_block_change();

DROP TRIGGER IF EXISTS trg_protect_stock_movements ON stock_movements;
CREATE TRIGGER trg_protect_stock_movements
BEFORE UPDATE OR DELETE ON stock_movements
FOR EACH ROW EXECUTE FUNCTION fn_trg_block_change();


-- =====================================================================
-- PART 3: Data validation (and the automatic values that go with it)
-- =====================================================================

-- 3.1 No hard deletes of business records. The app removes things softly:
--     items.is_deleted, employees.is_active. Sales and returns are never removed.
--     (To clean up test data on purpose:  ALTER TABLE x DISABLE TRIGGER trg_no_delete_x;)
CREATE OR REPLACE FUNCTION fn_trg_block_delete()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION 'Rows of % cannot be deleted. Use the soft-delete / pause rule instead.', TG_TABLE_NAME
        USING ERRCODE = '42501';
END;
$$;

DROP TRIGGER IF EXISTS trg_no_delete_sales ON sales;
CREATE TRIGGER trg_no_delete_sales
BEFORE DELETE ON sales FOR EACH ROW EXECUTE FUNCTION fn_trg_block_delete();

DROP TRIGGER IF EXISTS trg_no_delete_sale_items ON sale_items;
CREATE TRIGGER trg_no_delete_sale_items
BEFORE DELETE ON sale_items FOR EACH ROW EXECUTE FUNCTION fn_trg_block_delete();

DROP TRIGGER IF EXISTS trg_no_delete_item_returns ON item_returns;
CREATE TRIGGER trg_no_delete_item_returns
BEFORE DELETE ON item_returns FOR EACH ROW EXECUTE FUNCTION fn_trg_block_delete();

DROP TRIGGER IF EXISTS trg_no_delete_items ON items;
CREATE TRIGGER trg_no_delete_items
BEFORE DELETE ON items FOR EACH ROW EXECUTE FUNCTION fn_trg_block_delete();

DROP TRIGGER IF EXISTS trg_no_delete_employees ON employees;
CREATE TRIGGER trg_no_delete_employees
BEFORE DELETE ON employees FOR EACH ROW EXECUTE FUNCTION fn_trg_block_delete();

-- 3.2 Employees: clean name, valid phone, unique name and phone, at most 2
--     admins, and the last active admin can never be removed or paused.
--     (The procedures check the same rules first; this is the safety net.)
CREATE OR REPLACE FUNCTION fn_trg_validate_employee()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    NEW.full_name := btrim(regexp_replace(NEW.full_name, '\s+', ' ', 'g'));
    IF NEW.full_name = '' THEN
        RAISE EXCEPTION 'Employee name is required.' USING ERRCODE = '22023';
    END IF;

    NEW.phone := NULLIF(btrim(NEW.phone), '');
    IF NEW.phone IS NOT NULL AND NEW.phone !~ '^09[0-9]{9}$' THEN
        RAISE EXCEPTION 'Contact number must be 11 digits and start with 09.' USING ERRCODE = '22023';
    END IF;

    PERFORM pg_advisory_xact_lock(7182402);   -- same lock the procedures use

    IF EXISTS (SELECT 1 FROM employees e
                WHERE e.employee_id <> NEW.employee_id
                  AND regexp_replace(lower(e.full_name), '[^[:alnum:]]', '', 'g')
                    = regexp_replace(lower(NEW.full_name), '[^[:alnum:]]', '', 'g')) THEN
        RAISE EXCEPTION 'An employee already uses this name.' USING ERRCODE = '23505';
    END IF;
    IF NEW.phone IS NOT NULL
       AND EXISTS (SELECT 1 FROM employees e
                    WHERE e.employee_id <> NEW.employee_id AND e.phone = NEW.phone) THEN
        RAISE EXCEPTION 'An employee already uses this contact number.' USING ERRCODE = '23505';
    END IF;

    IF NEW.role = 'Admin'
       AND (SELECT COUNT(*) FROM employees e
             WHERE e.role = 'Admin' AND e.employee_id <> NEW.employee_id) >= 2 THEN
        RAISE EXCEPTION 'Only two admin accounts are allowed.' USING ERRCODE = '23514';
    END IF;

    IF TG_OP = 'UPDATE' AND OLD.role = 'Admin' AND OLD.is_active
       AND (NEW.role <> 'Admin' OR NOT NEW.is_active)
       AND NOT EXISTS (SELECT 1 FROM employees e
                        WHERE e.role = 'Admin' AND e.is_active
                          AND e.employee_id <> NEW.employee_id) THEN
        RAISE EXCEPTION 'At least one active admin must remain.' USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_validate_employee ON employees;
CREATE TRIGGER trg_validate_employee
BEFORE INSERT OR UPDATE ON employees
FOR EACH ROW EXECUTE FUNCTION fn_trg_validate_employee();

-- 3.3 Items: clean name and model, valid wholesale minimum, unique name and
--     model among active items, and updated_at is set automatically.
CREATE OR REPLACE FUNCTION fn_trg_validate_item()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    NEW.sku       := btrim(regexp_replace(NEW.sku, '\s+', ' ', 'g'));
    NEW.item_name := btrim(regexp_replace(NEW.item_name, '\s+', ' ', 'g'));
    IF NEW.sku = '' OR NEW.item_name = '' THEN
        RAISE EXCEPTION 'Item model and name are required.' USING ERRCODE = '22023';
    END IF;
    IF NEW.wholesale_min_qty IS NOT NULL AND NEW.wholesale_min_qty < 2 THEN
        RAISE EXCEPTION 'Wholesale minimum quantity must be at least 2.' USING ERRCODE = '22023';
    END IF;

    IF NOT NEW.is_deleted THEN
        PERFORM pg_advisory_xact_lock(7182401);   -- same lock the procedures use
        IF EXISTS (SELECT 1 FROM items i
                    WHERE i.is_deleted = FALSE AND i.item_id IS DISTINCT FROM NEW.item_id
                      AND regexp_replace(lower(i.sku), '[^[:alnum:]]', '', 'g')
                        = regexp_replace(lower(NEW.sku), '[^[:alnum:]]', '', 'g')) THEN
            RAISE EXCEPTION 'An active item already uses this model number.' USING ERRCODE = '23505';
        END IF;
        IF EXISTS (SELECT 1 FROM items i
                    WHERE i.is_deleted = FALSE AND i.item_id IS DISTINCT FROM NEW.item_id
                      AND regexp_replace(lower(i.item_name), '[^[:alnum:]]', '', 'g')
                        = regexp_replace(lower(NEW.item_name), '[^[:alnum:]]', '', 'g')) THEN
            RAISE EXCEPTION 'An active item already uses this name.' USING ERRCODE = '23505';
        END IF;
    END IF;

    IF TG_OP = 'UPDATE' THEN
        NEW.updated_at := now();
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_validate_item ON items;
CREATE TRIGGER trg_validate_item
BEFORE INSERT OR UPDATE ON items
FOR EACH ROW EXECUTE FUNCTION fn_trg_validate_item();

-- 3.4 Sales (receipts).
--     INSERT: fills the VAT and the cash change when they are missing, then
--             checks that the numbers agree:
--               subtotal - discount = total, VAT = 12% inside the total,
--               Cash: received >= total and change = received - total,
--               E-wallet / Bank: received = total, no change, reference required.
--     UPDATE: the money columns of a recorded sale can never be changed.
CREATE OR REPLACE FUNCTION fn_trg_validate_sale()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_vat NUMERIC;
BEGIN
    IF TG_OP = 'UPDATE' THEN
        IF (OLD.subtotal, OLD.discount_amount, OLD.vat_amount, OLD.total_amount,
            OLD.payment_method, OLD.amount_received, OLD.change_amount)
           IS DISTINCT FROM
           (NEW.subtotal, NEW.discount_amount, NEW.vat_amount, NEW.total_amount,
            NEW.payment_method, NEW.amount_received, NEW.change_amount) THEN
            RAISE EXCEPTION 'The amounts of a recorded sale cannot be changed.' USING ERRCODE = '42501';
        END IF;
        RETURN NEW;
    END IF;

    v_vat := round(NEW.total_amount - NEW.total_amount / 1.12, 2);
    IF NEW.vat_amount IS NULL OR (NEW.vat_amount = 0 AND NEW.total_amount > 0) THEN
        NEW.vat_amount := v_vat;                                  -- automatic VAT
    END IF;
    IF NEW.payment_method = 'Cash' AND NEW.amount_received IS NOT NULL THEN
        NEW.change_amount := round(NEW.amount_received - NEW.total_amount, 2);  -- automatic change
    END IF;

    IF abs((NEW.subtotal - NEW.discount_amount) - NEW.total_amount) > 0.01 THEN
        RAISE EXCEPTION 'Sale totals do not match: subtotal - discount must equal the total.'
            USING ERRCODE = '22023';
    END IF;
    IF abs(NEW.vat_amount - v_vat) > 0.01 THEN
        RAISE EXCEPTION 'Sale VAT does not match the total.' USING ERRCODE = '22023';
    END IF;

    IF NEW.payment_method = 'Cash' THEN
        IF NEW.amount_received IS NULL OR NEW.amount_received < NEW.total_amount THEN
            RAISE EXCEPTION 'Cash received is less than the total.' USING ERRCODE = '22023';
        END IF;
    ELSE
        IF NEW.payment_ref IS NULL OR btrim(NEW.payment_ref) = '' THEN
            RAISE EXCEPTION 'A payment reference is required for non-cash payments.' USING ERRCODE = '22023';
        END IF;
        IF NEW.amount_received IS NULL THEN
            NEW.amount_received := NEW.total_amount;
        END IF;
        IF NEW.amount_received <> NEW.total_amount OR COALESCE(NEW.change_amount, 0) <> 0 THEN
            RAISE EXCEPTION 'Non-cash payments must be exact, with no change.' USING ERRCODE = '22023';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_validate_sale ON sales;
CREATE TRIGGER trg_validate_sale
BEFORE INSERT OR UPDATE OF subtotal, discount_amount, vat_amount, total_amount,
                           payment_method, amount_received, change_amount ON sales
FOR EACH ROW EXECUTE FUNCTION fn_trg_validate_sale();

-- 3.5 Sold lines: the line total must equal unit price x quantity less the
--     discount, and the warranty end date is filled in when it is missing
--     (sale time + warranty days).
CREATE OR REPLACE FUNCTION fn_trg_validate_sale_item()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_sold_at TIMESTAMPTZ;
BEGIN
    IF NEW.line_total IS DISTINCT FROM
       round(NEW.unit_price * NEW.quantity * (100 - NEW.discount_percent) / 100, 2) THEN
        RAISE EXCEPTION 'Line total does not match price x quantity less discount.'
            USING ERRCODE = '22023';
    END IF;

    IF NEW.warranty_end IS NULL THEN
        SELECT created_at INTO v_sold_at FROM sales WHERE sale_id = NEW.sale_id;
        NEW.warranty_end := COALESCE(v_sold_at, now())
                            + NEW.warranty_duration_days * INTERVAL '1 day';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_validate_sale_item ON sale_items;
CREATE TRIGGER trg_validate_sale_item
BEFORE INSERT OR UPDATE OF sale_id, quantity, unit_price, discount_percent, line_total,
                           warranty_duration_days ON sale_items
FOR EACH ROW EXECUTE FUNCTION fn_trg_validate_sale_item();

-- 3.6 Stock ledger: every movement must add up, and its direction must make
--     sense (a Sale takes stock out, a Return puts it back).
CREATE OR REPLACE FUNCTION fn_trg_validate_stock_movement()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.qty_change <> NEW.stock_after - NEW.stock_before THEN
        RAISE EXCEPTION 'Stock movement does not add up: % -> % is not a change of %.',
            NEW.stock_before, NEW.stock_after, NEW.qty_change USING ERRCODE = '23514';
    END IF;
    IF NEW.movement_type = 'Sale' AND NEW.qty_change >= 0 THEN
        RAISE EXCEPTION 'A Sale movement must take stock out.' USING ERRCODE = '23514';
    END IF;
    IF NEW.movement_type = 'Return' AND NEW.qty_change <= 0 THEN
        RAISE EXCEPTION 'A Return movement must put stock back.' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_validate_stock_movement ON stock_movements;
CREATE TRIGGER trg_validate_stock_movement
BEFORE INSERT ON stock_movements
FOR EACH ROW EXECUTE FUNCTION fn_trg_validate_stock_movement();


-- =====================================================================
-- PART 4: Inventory adjustments - stock alerts
-- =====================================================================
-- Fires after ANY change of items.stock_qty (sale, return, restock, count).
--   stock = 0                      -> "Out of stock"
--   stock <= low_stock_threshold   -> "Low stock"
--   stock above the threshold      -> open alerts of the item are resolved
-- Only one open alert per item exists at a time; going from Low to Out of
-- stock closes the Low alert and opens the Out alert.
CREATE OR REPLACE FUNCTION fn_trg_stock_alert()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_type TEXT;
BEGIN
    IF NEW.is_deleted THEN
        RETURN NULL;
    END IF;

    IF NEW.stock_qty = 0 THEN
        v_type := 'Out of stock';
    ELSIF NEW.stock_qty <= NEW.low_stock_threshold THEN
        v_type := 'Low stock';
    END IF;

    UPDATE stock_alerts SET resolved_at = now()
     WHERE item_id = NEW.item_id AND resolved_at IS NULL
       AND (v_type IS NULL OR alert_type <> v_type);

    IF v_type IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM stock_alerts
                        WHERE item_id = NEW.item_id AND resolved_at IS NULL) THEN
        INSERT INTO stock_alerts (item_id, alert_type, stock_qty, threshold)
        VALUES (NEW.item_id, v_type, NEW.stock_qty, NEW.low_stock_threshold);
    END IF;
    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_stock_alert ON items;
CREATE TRIGGER trg_stock_alert
AFTER UPDATE OF stock_qty ON items
FOR EACH ROW WHEN (OLD.stock_qty IS DISTINCT FROM NEW.stock_qty)
EXECUTE FUNCTION fn_trg_stock_alert();


-- =====================================================================
-- PART 5: Transaction monitoring
-- =====================================================================

-- 5.1 New receipt: flag a high-value sale and a large discount.
--     Limits (change them here): total >= 50,000 pesos, discount >= 30% of the subtotal.
CREATE OR REPLACE FUNCTION fn_trg_monitor_sale()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    c_high_value     CONSTANT NUMERIC := 50000;
    c_discount_ratio CONSTANT NUMERIC := 0.30;
BEGIN
    IF NEW.register_no = 'GENERATED' THEN
        RETURN NULL;                      -- test data from BnE_db_generate.sql
    END IF;

    IF NEW.total_amount >= c_high_value THEN
        INSERT INTO transaction_alerts (alert_type, severity, sale_id, employee_id, details)
        VALUES ('High value sale', 'Warning', NEW.sale_id, NEW.processed_by,
                'Receipt #' || NEW.receipt_no || ' total P' || to_char(NEW.total_amount, 'FM999,999,990.00'));
    END IF;

    IF NEW.subtotal > 0 AND NEW.discount_amount / NEW.subtotal >= c_discount_ratio THEN
        INSERT INTO transaction_alerts (alert_type, severity, sale_id, employee_id, details)
        VALUES ('Large discount', 'Warning', NEW.sale_id, NEW.processed_by,
                'Receipt #' || NEW.receipt_no || ' discount ' ||
                round(NEW.discount_amount / NEW.subtotal * 100, 1) || '% (P' ||
                to_char(NEW.discount_amount, 'FM999,999,990.00') || ')');
    END IF;
    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_monitor_sale ON sales;
CREATE TRIGGER trg_monitor_sale
AFTER INSERT ON sales
FOR EACH ROW EXECUTE FUNCTION fn_trg_monitor_sale();

-- 5.2 New return decision: flag an employee who decides 3 or more returns
--     within 24 hours (one open alert per employee at a time).
CREATE OR REPLACE FUNCTION fn_trg_monitor_return()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    c_limit CONSTANT INTEGER := 3;
    v_count INTEGER;
BEGIN
    SELECT COUNT(*) INTO v_count
      FROM item_returns
     WHERE processed_by = NEW.processed_by
       AND returned_at >= NEW.returned_at - INTERVAL '24 hours'
       AND returned_at <= NEW.returned_at;

    IF v_count >= c_limit
       AND NOT EXISTS (SELECT 1 FROM transaction_alerts
                        WHERE alert_type = 'Frequent returns'
                          AND employee_id = NEW.processed_by
                          AND acknowledged_at IS NULL
                          AND created_at >= now() - INTERVAL '24 hours') THEN
        INSERT INTO transaction_alerts (alert_type, severity, return_id, employee_id, details)
        VALUES ('Frequent returns', 'High', NEW.return_id, NEW.processed_by,
                v_count || ' returns decided by ' || NEW.processed_by || ' in 24 hours');
    END IF;
    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_monitor_return ON item_returns;
CREATE TRIGGER trg_monitor_return
AFTER INSERT ON item_returns
FOR EACH ROW EXECUTE FUNCTION fn_trg_monitor_return();


-- =====================================================================
-- PART 6: Reading the alerts (used by api/reports/index.php?report=alerts)
-- =====================================================================
DROP FUNCTION IF EXISTS fn_get_open_alerts();

-- Open stock alerts and unacknowledged transaction alerts in one list,
-- newest first.   SELECT * FROM fn_get_open_alerts();
CREATE FUNCTION fn_get_open_alerts()
RETURNS TABLE (
    alert_source TEXT,
    alert_id     INTEGER,
    alert_type   TEXT,
    severity     TEXT,
    item_id      INTEGER,
    item_name    TEXT,
    employee_id  TEXT,
    details      TEXT,
    created_at   TIMESTAMPTZ
)
LANGUAGE sql STABLE
AS $$
    SELECT 'Stock'::TEXT, a.alert_id, a.alert_type::TEXT,
           CASE a.alert_type WHEN 'Out of stock' THEN 'High' ELSE 'Warning' END,
           i.item_id, i.item_name::TEXT, NULL::TEXT,
           'Stock is ' || a.stock_qty || ' (limit ' || a.threshold || ')',
           a.created_at
      FROM stock_alerts a
      JOIN items i ON i.item_id = a.item_id
     WHERE a.resolved_at IS NULL
    UNION ALL
    SELECT 'Transaction', t.alert_id, t.alert_type::TEXT, t.severity::TEXT,
           NULL, NULL, t.employee_id::TEXT, t.details, t.created_at
      FROM transaction_alerts t
     WHERE t.acknowledged_at IS NULL
    ORDER BY created_at DESC;
$$;


-- =====================================================================
-- PART 7: Permissions (only when the Admin / Cashier roles exist)
-- =====================================================================
DO $$
DECLARE
    v_fn TEXT;
BEGIN
    -- Trigger functions are never called by users.
    FOREACH v_fn IN ARRAY ARRAY[
        'fn_trg_audit_row()', 'fn_trg_block_change()', 'fn_trg_block_delete()',
        'fn_trg_validate_employee()', 'fn_trg_validate_item()', 'fn_trg_validate_sale()',
        'fn_trg_validate_sale_item()', 'fn_trg_validate_stock_movement()',
        'fn_trg_stock_alert()', 'fn_trg_monitor_sale()', 'fn_trg_monitor_return()',
        'fn_get_open_alerts()']
    LOOP
        EXECUTE format('REVOKE EXECUTE ON FUNCTION public.%s FROM PUBLIC', v_fn);
    END LOOP;

    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'bne_admin') THEN
        GRANT SELECT ON db_audit_trail, stock_alerts, transaction_alerts TO bne_admin;
        GRANT EXECUTE ON FUNCTION fn_get_open_alerts() TO bne_admin;
    END IF;
END;
$$;


-- =====================================================================
-- PART 8: Existing data check (run once after installing, read-only)
-- =====================================================================
-- The validation triggers only look at NEW rows, but this shows whether any
-- old row would be rejected if it were saved again. Both should return 0.
--   SELECT COUNT(*) AS lines_with_wrong_total FROM sale_items
--    WHERE line_total <> round(unit_price * quantity * (100 - discount_percent) / 100, 2);
--   SELECT COUNT(*) AS movements_that_do_not_add_up FROM stock_movements
--    WHERE qty_change <> stock_after - stock_before;


-- =====================================================================
-- PART 9: TRIGGER TESTS
-- Each DO block changes data, prints what happened as NOTICE messages, and
-- then undoes everything (the SQLSTATE 'BN001' exception rolls the block back).
-- Nothing is saved. "PASS" = the trigger did what it should.
-- Run them in pgAdmin one at a time, or all together with psql.
-- They need at least one active admin (EMP-001), one active cashier (EMP-002)
-- and three active items with stock of 20 or more.
-- =====================================================================

-- ---------------------------------------------------------------------
-- TEST 1: Audit logging
--   Expect: price + discount change -> 1 row in db_audit_trail listing only
--           the changed fields; a stock-only change -> no new row; a password
--           change -> row with the value "[redacted]"; changed_by = EMP-001;
--           the audit trail itself cannot be edited or deleted.
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_item   INTEGER;
    v_before BIGINT;
    v_row    db_audit_trail%ROWTYPE;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM items WHERE is_deleted = FALSE)
       OR (SELECT COUNT(*) FROM employees WHERE employee_id IN ('EMP-001', 'EMP-002') AND is_active) < 2 THEN
        RAISE NOTICE 'TEST 1 skipped: add the items (BnE_db_insert_items.sql) and employees EMP-001/EMP-002, then run it again.';
        RETURN;
    END IF;
    BEGIN
        PERFORM set_config('bne.employee_id', 'EMP-001', TRUE);
        SELECT item_id INTO v_item FROM items WHERE is_deleted = FALSE ORDER BY item_id LIMIT 1;

        UPDATE items SET retail_price = retail_price + 10, discount_percent = 5 WHERE item_id = v_item;
        SELECT * INTO v_row FROM db_audit_trail
         WHERE table_name = 'items' AND record_id = v_item::TEXT ORDER BY trail_id DESC LIMIT 1;
        RAISE NOTICE 'T1a % item update logged: fields=% old=% new=% by=%',
            CASE WHEN v_row.changed_fields = ARRAY['discount_percent', 'retail_price'] THEN 'PASS' ELSE 'FAIL' END,
            v_row.changed_fields, v_row.old_data, v_row.new_data, v_row.changed_by;

        SELECT COUNT(*) INTO v_before FROM db_audit_trail;
        UPDATE items SET stock_qty = stock_qty + 1 WHERE item_id = v_item;
        RAISE NOTICE 'T1b % stock-only change is not logged here (it is in stock_movements)',
            CASE WHEN (SELECT COUNT(*) FROM db_audit_trail) = v_before THEN 'PASS' ELSE 'FAIL' END;

        UPDATE employees SET password_hash = 'x' || password_hash WHERE employee_id = 'EMP-002';
        SELECT * INTO v_row FROM db_audit_trail
         WHERE table_name = 'employees' AND record_id = 'EMP-002' ORDER BY trail_id DESC LIMIT 1;
        RAISE NOTICE 'T1c % password change logged without the password: new=%',
            CASE WHEN v_row.new_data = '{"password_hash": "[redacted]"}'::JSONB THEN 'PASS' ELSE 'FAIL' END,
            v_row.new_data;

        BEGIN
            UPDATE db_audit_trail SET changed_by = 'EMP-004' WHERE trail_id = v_row.trail_id;
            RAISE NOTICE 'T1d FAIL audit trail row was edited';
        EXCEPTION WHEN OTHERS THEN
            RAISE NOTICE 'T1d PASS audit trail cannot be edited: %', SQLERRM;
        END;

        RAISE EXCEPTION 'rollback test' USING ERRCODE = 'BN001';
    EXCEPTION WHEN SQLSTATE 'BN001' THEN
        RAISE NOTICE 'TEST 1 finished, changes rolled back.';
    END;
END;
$$;

-- ---------------------------------------------------------------------
-- TEST 2: Data validation
--   Expect: every "bad" statement is blocked (PASS) and the error text says why.
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_item INTEGER;
    v_sale INTEGER;
BEGIN
    IF (SELECT COUNT(*) FROM items WHERE is_deleted = FALSE) < 2
       OR (SELECT COUNT(*) FROM employees WHERE employee_id IN ('EMP-001', 'EMP-002') AND is_active) < 2 THEN
        RAISE NOTICE 'TEST 2 skipped: add the items (BnE_db_insert_items.sql) and employees EMP-001/EMP-002, then run it again.';
        RETURN;
    END IF;
    BEGIN
        SELECT item_id INTO v_item FROM items WHERE is_deleted = FALSE ORDER BY item_id LIMIT 1;

        BEGIN
            INSERT INTO sales (receipt_no, processed_by, subtotal, discount_amount, vat_amount,
                               total_amount, payment_method, amount_received)
            VALUES ('TEST-A', 'EMP-002', 1000, 0, 107.14, 900, 'Cash', 1000);
            RAISE NOTICE 'T2a FAIL wrong sale total accepted';
        EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'T2a PASS sale totals checked: %', SQLERRM; END;

        BEGIN
            INSERT INTO sales (receipt_no, processed_by, subtotal, discount_amount, total_amount,
                               payment_method, amount_received)
            VALUES ('TEST-B', 'EMP-002', 500, 0, 500, 'Cash', 400);
            RAISE NOTICE 'T2b FAIL short cash accepted';
        EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'T2b PASS short cash blocked: %', SQLERRM; END;

        BEGIN
            INSERT INTO sales (receipt_no, processed_by, subtotal, discount_amount, total_amount,
                               payment_method, amount_received)
            VALUES ('TEST-C', 'EMP-002', 500, 0, 500, 'E-wallet', 500);
            RAISE NOTICE 'T2c FAIL e-wallet sale without a reference accepted';
        EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'T2c PASS reference required: %', SQLERRM; END;

        INSERT INTO sales (receipt_no, processed_by, subtotal, discount_amount, total_amount,
                           payment_method, amount_received)
        VALUES ('TEST-D', 'EMP-002', 500, 0, 500, 'Cash', 500) RETURNING sale_id INTO v_sale;

        BEGIN
            UPDATE sales SET total_amount = 1 WHERE sale_id = v_sale;
            RAISE NOTICE 'T2d FAIL recorded sale amount was changed';
        EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'T2d PASS recorded sale is locked: %', SQLERRM; END;

        BEGIN
            INSERT INTO sale_items (sale_id, item_id, price_tier, quantity, unit_price, line_total)
            VALUES (v_sale, v_item, 'Retail', 2, 100, 150);
            RAISE NOTICE 'T2e FAIL wrong line total accepted';
        EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'T2e PASS line total checked: %', SQLERRM; END;

        BEGIN
            UPDATE items SET item_name = '   ' WHERE item_id = v_item;
            RAISE NOTICE 'T2f FAIL blank item name accepted';
        EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'T2f PASS blank name blocked: %', SQLERRM; END;

        BEGIN
            UPDATE items SET item_name = (SELECT upper(item_name) FROM items
                                           WHERE is_deleted = FALSE AND item_id <> v_item
                                           ORDER BY item_id LIMIT 1)
             WHERE item_id = v_item;
            RAISE NOTICE 'T2g FAIL duplicate item name accepted';
        EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'T2g PASS duplicate name blocked: %', SQLERRM; END;

        BEGIN
            UPDATE employees SET phone = '12345' WHERE employee_id = 'EMP-002';
            RAISE NOTICE 'T2h FAIL bad phone number accepted';
        EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'T2h PASS phone format checked: %', SQLERRM; END;

        BEGIN
            INSERT INTO employees (employee_id, full_name, username, password_hash, role)
            VALUES ('EMP-900', 'Test Third Admin', 'emp-900', 'x', 'Admin'),
                   ('EMP-901', 'Test Fourth Admin', 'emp-901', 'x', 'Admin'),
                   ('EMP-902', 'Test Fifth Admin', 'emp-902', 'x', 'Admin');
            RAISE NOTICE 'T2i FAIL more than two admins accepted';
        EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'T2i PASS admin limit: %', SQLERRM; END;

        BEGIN
            UPDATE employees SET is_active = FALSE WHERE role = 'Admin';
            RAISE NOTICE 'T2j FAIL all admins were paused';
        EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'T2j PASS last admin protected: %', SQLERRM; END;

        BEGIN
            INSERT INTO stock_movements (item_id, employee_id, movement_type, qty_change, stock_before, stock_after)
            VALUES (v_item, 'EMP-001', 'Adjustment', 5, 10, 12);
            RAISE NOTICE 'T2k FAIL stock movement that does not add up accepted';
        EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'T2k PASS stock ledger checked: %', SQLERRM; END;

        BEGIN
            DELETE FROM sales WHERE sale_id = v_sale;
            RAISE NOTICE 'T2l FAIL a sale was deleted';
        EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'T2l PASS sales cannot be deleted: %', SQLERRM; END;

        BEGIN
            DELETE FROM items WHERE item_id = v_item;
            RAISE NOTICE 'T2m FAIL an item was deleted';
        EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'T2m PASS items cannot be hard-deleted: %', SQLERRM; END;

        RAISE EXCEPTION 'rollback test' USING ERRCODE = 'BN001';
    EXCEPTION WHEN SQLSTATE 'BN001' THEN
        RAISE NOTICE 'TEST 2 finished, changes rolled back.';
    END;
END;
$$;

-- ---------------------------------------------------------------------
-- TEST 3: Automatic calculations, inventory adjustments and monitoring
--   Expect: VAT, change and warranty end are filled in by the database;
--           a sale lowers the stock and writes a Sale movement; stock alerts
--           open at "Low stock", change to "Out of stock", and close on restock;
--           a P60,000 sale with 40% discount and three quick returns create
--           transaction alerts. (No data is kept.)
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_items  INTEGER[];
    v_item   INTEGER;
    v_stock  INTEGER;
    v_sale   INTEGER;
    v_row    RECORD;
    v_lines  INTEGER[];
    i        INTEGER;
BEGIN
    IF (SELECT COUNT(*) FROM items WHERE is_deleted = FALSE AND stock_qty >= 20) < 3
       OR (SELECT COUNT(*) FROM employees WHERE employee_id IN ('EMP-001', 'EMP-002') AND is_active) < 2 THEN
        RAISE NOTICE 'TEST 3 skipped: needs three items with stock of 20 or more and employees EMP-001/EMP-002.';
        RETURN;
    END IF;
    BEGIN
        SELECT array_agg(item_id) INTO v_items FROM (
            SELECT item_id FROM items WHERE is_deleted = FALSE AND stock_qty >= 20
             ORDER BY item_id LIMIT 3) x;
        v_item := v_items[1];

        -- 3a: automatic VAT, cash change, warranty end date
        INSERT INTO sales (receipt_no, processed_by, subtotal, discount_amount, total_amount,
                           payment_method, amount_received)
        VALUES ('TEST-E', 'EMP-002', 1120, 0, 1120, 'Cash', 1500) RETURNING sale_id INTO v_sale;
        SELECT vat_amount, change_amount INTO v_row FROM sales WHERE sale_id = v_sale;
        RAISE NOTICE 'T3a % VAT filled in = % (expect 120.00), change = % (expect 380.00)',
            CASE WHEN v_row.vat_amount = 120.00 AND v_row.change_amount = 380.00 THEN 'PASS' ELSE 'FAIL' END,
            v_row.vat_amount, v_row.change_amount;

        -- 3b: a sold line lowers the stock (existing trigger) and the ledger shows it
        SELECT stock_qty INTO v_stock FROM items WHERE item_id = v_item;
        INSERT INTO sale_items (sale_id, item_id, price_tier, quantity, unit_price, line_total,
                                warranty_duration_days)
        VALUES (v_sale, v_item, 'Retail', 2, 560, 1120, 30) RETURNING sale_item_id INTO i;
        SELECT warranty_end - s.created_at AS span INTO v_row
          FROM sale_items si JOIN sales s USING (sale_id) WHERE si.sale_item_id = i;
        RAISE NOTICE 'T3b % warranty_end filled in: sale time + % (expect 30 days)',
            CASE WHEN v_row.span = INTERVAL '30 days' THEN 'PASS' ELSE 'FAIL' END, v_row.span;
        RAISE NOTICE 'T3c % stock went % -> % and ledger row = %', 
            CASE WHEN (SELECT stock_qty FROM items WHERE item_id = v_item) = v_stock - 2 THEN 'PASS' ELSE 'FAIL' END,
            v_stock, (SELECT stock_qty FROM items WHERE item_id = v_item),
            (SELECT qty_change || ' (' || movement_type || ')' FROM stock_movements
              WHERE item_id = v_item ORDER BY movement_id DESC LIMIT 1);

        -- 3d: stock falls to the limit -> "Low stock"; to 0 -> "Out of stock"; restock -> closed
        UPDATE items SET stock_qty = low_stock_threshold WHERE item_id = v_item;
        RAISE NOTICE 'T3d % open alert after stock = limit: %', 
            CASE WHEN (SELECT alert_type FROM stock_alerts WHERE item_id = v_item AND resolved_at IS NULL) = 'Low stock'
                 THEN 'PASS' ELSE 'FAIL' END,
            (SELECT alert_type FROM stock_alerts WHERE item_id = v_item AND resolved_at IS NULL);
        UPDATE items SET stock_qty = 0 WHERE item_id = v_item;
        RAISE NOTICE 'T3e % open alert after stock = 0: % (Low alert closed: %)',
            CASE WHEN (SELECT alert_type FROM stock_alerts WHERE item_id = v_item AND resolved_at IS NULL) = 'Out of stock'
                 THEN 'PASS' ELSE 'FAIL' END,
            (SELECT alert_type FROM stock_alerts WHERE item_id = v_item AND resolved_at IS NULL),
            EXISTS (SELECT 1 FROM stock_alerts WHERE item_id = v_item AND alert_type = 'Low stock' AND resolved_at IS NOT NULL);
        UPDATE items SET stock_qty = low_stock_threshold + 20 WHERE item_id = v_item;
        RAISE NOTICE 'T3f % open alerts after restock: % (expect 0)',
            CASE WHEN NOT EXISTS (SELECT 1 FROM stock_alerts WHERE item_id = v_item AND resolved_at IS NULL)
                 THEN 'PASS' ELSE 'FAIL' END,
            (SELECT COUNT(*) FROM stock_alerts WHERE item_id = v_item AND resolved_at IS NULL);

        -- 3g: monitoring - high value sale with a 40% discount
        INSERT INTO sales (receipt_no, processed_by, subtotal, discount_amount, total_amount,
                           payment_method, amount_received)
        VALUES ('TEST-F', 'EMP-002', 100000, 40000, 60000, 'Cash', 60000) RETURNING sale_id INTO v_sale;
        RAISE NOTICE 'T3g % alerts for the big sale: %',
            CASE WHEN (SELECT COUNT(*) FROM transaction_alerts WHERE sale_id = v_sale) = 2 THEN 'PASS' ELSE 'FAIL' END,
            (SELECT string_agg(alert_type || ' [' || severity || ']', ', ' ORDER BY alert_id)
               FROM transaction_alerts WHERE sale_id = v_sale);

        -- 3h: monitoring - three returns by one employee inside 24 hours
        INSERT INTO sales (receipt_no, processed_by, subtotal, discount_amount, total_amount,
                           payment_method, amount_received)
        VALUES ('TEST-G', 'EMP-002', 3000, 0, 3000, 'Cash', 3000) RETURNING sale_id INTO v_sale;
        FOR i IN 1..3 LOOP
            INSERT INTO sale_items (sale_id, item_id, price_tier, quantity, unit_price, line_total)
            VALUES (v_sale, v_items[i], 'Retail', 1, 1000, 1000);
        END LOOP;
        SELECT array_agg(sale_item_id ORDER BY sale_item_id) INTO v_lines
          FROM sale_items WHERE sale_id = v_sale;
        FOR i IN 1..3 LOOP
            INSERT INTO item_returns (sale_item_id, processed_by, return_qty, reason, restock_item, outcome)
            VALUES (v_lines[i], 'EMP-001', 1, 'Test return ' || i, FALSE, 'Approved');
        END LOOP;
        RAISE NOTICE 'T3h % frequent-returns alerts: % (expect exactly 1, raised on the 3rd return)',
            CASE WHEN (SELECT COUNT(*) FROM transaction_alerts
                        WHERE alert_type = 'Frequent returns' AND employee_id = 'EMP-001') = 1
                 THEN 'PASS' ELSE 'FAIL' END,
            (SELECT COUNT(*) FROM transaction_alerts
              WHERE alert_type = 'Frequent returns' AND employee_id = 'EMP-001');

        RAISE NOTICE 'T3i open alerts through fn_get_open_alerts(): %',
            (SELECT string_agg(alert_source || ':' || alert_type, ', ') FROM fn_get_open_alerts()
              WHERE created_at >= now() - INTERVAL '1 minute');

        RAISE EXCEPTION 'rollback test' USING ERRCODE = 'BN001';
    EXCEPTION WHEN SQLSTATE 'BN001' THEN
        RAISE NOTICE 'TEST 3 finished, changes rolled back.';
    END;
END;
$$;