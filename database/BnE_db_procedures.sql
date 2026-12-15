-- Application write operations. Install after BnE_db_queries.sql and
-- BnE_db_migration.sql.

DROP PROCEDURE IF EXISTS sp_create_item(
    VARCHAR, VARCHAR, VARCHAR, NUMERIC, NUMERIC, INTEGER, NUMERIC,
    INTEGER, INTEGER, TEXT, VARCHAR
);
DROP PROCEDURE IF EXISTS sp_create_employee(VARCHAR, TEXT, VARCHAR, VARCHAR, TEXT);
DROP PROCEDURE IF EXISTS sp_start_employee_session(VARCHAR);
DROP PROCEDURE IF EXISTS sp_create_sale(
    VARCHAR, NUMERIC, NUMERIC, NUMERIC, NUMERIC, VARCHAR,
    NUMERIC, NUMERIC, VARCHAR, JSONB
);

CREATE OR REPLACE PROCEDURE sp_write_audit(
    IN p_action_type VARCHAR,
    IN p_module_name VARCHAR,
    IN p_details TEXT,
    IN p_before_value TEXT,
    IN p_after_value TEXT,
    IN p_status VARCHAR,
    IN p_changed_by VARCHAR
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    INSERT INTO audit_logs (action_type, module_name, details, before_value, after_value, status, changed_by)
    VALUES (p_action_type, p_module_name, p_details, p_before_value, p_after_value, p_status, p_changed_by);
END;
$$;

CREATE OR REPLACE PROCEDURE sp_create_item(
    IN p_sku VARCHAR,
    IN p_item_name VARCHAR,
    IN p_price_tier VARCHAR,
    IN p_retail_price NUMERIC,
    IN p_wholesale_price NUMERIC,
    IN p_wholesale_min_qty INTEGER,
    IN p_discount_percent NUMERIC,
    IN p_stock_qty INTEGER,
    IN p_warranty_days INTEGER,
    IN p_photo_url TEXT,
    IN p_employee_id VARCHAR,
    INOUT o_item_id INTEGER
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_prefix TEXT;
    v_tier_number INTEGER;
    v_tier_code VARCHAR(12);
BEGIN
    IF p_sku IS NULL OR btrim(p_sku) = '' OR p_item_name IS NULL OR btrim(p_item_name) = '' THEN
        RAISE EXCEPTION 'Item model and name are required.' USING ERRCODE = '22023';
    END IF;
    IF p_price_tier NOT IN ('Retail', 'Wholesale', 'Both')
       OR p_retail_price <= 0 OR p_wholesale_price <= 0
       OR p_discount_percent < 0 OR p_discount_percent > 100
       OR p_stock_qty < 0 OR p_warranty_days < 0
       OR (p_wholesale_min_qty IS NOT NULL AND p_wholesale_min_qty < 2) THEN
        RAISE EXCEPTION 'Item values are invalid.' USING ERRCODE = '22023';
    END IF;
    PERFORM pg_advisory_xact_lock(7182401);
    IF NOT EXISTS (SELECT 1 FROM employees WHERE employee_id = p_employee_id AND is_active) THEN
        RAISE EXCEPTION 'Active employee not found.' USING ERRCODE = '22023';
    END IF;
    IF EXISTS (
        SELECT 1 FROM items i
        WHERE i.is_deleted = FALSE
          AND regexp_replace(lower(i.sku), '[^[:alnum:]]', '', 'g')
              = regexp_replace(lower(p_sku), '[^[:alnum:]]', '', 'g')
    ) THEN
        RAISE EXCEPTION 'An active item already uses this model number.' USING ERRCODE = '23505';
    END IF;
    IF EXISTS (
        SELECT 1 FROM items i
        WHERE i.is_deleted = FALSE
          AND regexp_replace(lower(i.item_name), '[^[:alnum:]]', '', 'g')
              = regexp_replace(lower(p_item_name), '[^[:alnum:]]', '', 'g')
    ) THEN
        RAISE EXCEPTION 'An active item already uses this name.' USING ERRCODE = '23505';
    END IF;

    v_prefix := CASE WHEN p_price_tier = 'Wholesale' THEN 'WLS' ELSE 'RT' END;
    SELECT COALESCE(MAX(substring(tier_code FROM length(v_prefix) + 2)::INTEGER), 0) + 1
      INTO v_tier_number
      FROM items
     WHERE tier_code ~ ('^' || v_prefix || '-[0-9]+$');
    v_tier_code := v_prefix || '-' || lpad(v_tier_number::TEXT, 3, '0');

    INSERT INTO items (
        sku, item_name, price_tier, tier_code, retail_price, wholesale_price,
        wholesale_min_qty, discount_percent, stock_qty, warranty_days, photo_url
    ) VALUES (
        p_sku, p_item_name, p_price_tier, v_tier_code, p_retail_price, p_wholesale_price,
        p_wholesale_min_qty, p_discount_percent, p_stock_qty, p_warranty_days, p_photo_url
    )
    RETURNING item_id INTO o_item_id;

    IF p_stock_qty > 0 THEN
        INSERT INTO stock_movements (
            item_id, employee_id, movement_type, qty_change, stock_before, stock_after, notes
        ) VALUES (
            o_item_id, p_employee_id, 'Restock', p_stock_qty, 0, p_stock_qty, 'Initial stock'
        );
    END IF;
END;
$$;

CREATE OR REPLACE PROCEDURE sp_set_item_stock(
    IN p_item_id INTEGER,
    IN p_new_stock INTEGER,
    IN p_employee_id VARCHAR,
    IN p_movement_type VARCHAR,
    IN p_note TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_before INTEGER;
BEGIN
    IF p_new_stock < 0 OR p_movement_type NOT IN ('Restock', 'Adjustment') THEN
        RAISE EXCEPTION 'Stock values are invalid.' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM employees WHERE employee_id = p_employee_id AND is_active) THEN
        RAISE EXCEPTION 'Active employee not found.' USING ERRCODE = '22023';
    END IF;
    SELECT stock_qty INTO v_before
      FROM items
     WHERE item_id = p_item_id AND is_deleted = FALSE
     FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Active item not found.' USING ERRCODE = 'P0002';
    END IF;

    UPDATE items SET stock_qty = p_new_stock, updated_at = NOW()
     WHERE item_id = p_item_id;
    INSERT INTO stock_movements (
        item_id, employee_id, movement_type, qty_change, stock_before, stock_after, notes
    ) VALUES (
        p_item_id, p_employee_id, p_movement_type, p_new_stock - v_before,
        v_before, p_new_stock, p_note
    );
END;
$$;

CREATE OR REPLACE PROCEDURE sp_set_item_discount(
    IN p_item_id INTEGER,
    IN p_discount_percent NUMERIC
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    IF p_discount_percent < 0 OR p_discount_percent > 90 THEN
        RAISE EXCEPTION 'Discount must be between 0 and 90.' USING ERRCODE = '22023';
    END IF;
    UPDATE items SET discount_percent = p_discount_percent, updated_at = NOW()
     WHERE item_id = p_item_id AND is_deleted = FALSE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Active item not found.' USING ERRCODE = 'P0002';
    END IF;
END;
$$;

CREATE OR REPLACE PROCEDURE sp_update_item(
    IN p_item_id INTEGER,
    IN p_sku VARCHAR,
    IN p_item_name VARCHAR,
    IN p_price_tier VARCHAR,
    IN p_retail_price NUMERIC,
    IN p_wholesale_price NUMERIC,
    IN p_wholesale_min_qty INTEGER,
    IN p_discount_percent NUMERIC,
    IN p_stock_qty INTEGER,
    IN p_warranty_days INTEGER,
    IN p_photo_url TEXT,
    IN p_employee_id VARCHAR
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_item items%ROWTYPE;
    v_prefix TEXT;
    v_tier_number INTEGER;
    v_tier_code VARCHAR(12);
BEGIN
    SELECT * INTO v_item
      FROM items
     WHERE item_id = p_item_id AND is_deleted = FALSE
     FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Active item not found.' USING ERRCODE = 'P0002';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM employees WHERE employee_id = p_employee_id AND is_active) THEN
        RAISE EXCEPTION 'Active employee not found.' USING ERRCODE = '22023';
    END IF;
    IF p_sku IS NULL OR btrim(p_sku) = '' OR p_item_name IS NULL OR btrim(p_item_name) = ''
       OR p_price_tier NOT IN ('Retail', 'Wholesale', 'Both')
       OR p_retail_price <= 0 OR p_wholesale_price <= 0
       OR p_discount_percent < 0 OR p_discount_percent > 100
       OR p_stock_qty < 0 OR p_warranty_days < 0
       OR (p_wholesale_min_qty IS NOT NULL AND p_wholesale_min_qty < 2) THEN
        RAISE EXCEPTION 'Item values are invalid.' USING ERRCODE = '22023';
    END IF;
    PERFORM pg_advisory_xact_lock(7182401);
    IF EXISTS (
        SELECT 1 FROM items i
        WHERE i.is_deleted = FALSE AND i.item_id <> p_item_id
          AND regexp_replace(lower(i.sku), '[^[:alnum:]]', '', 'g')
              = regexp_replace(lower(p_sku), '[^[:alnum:]]', '', 'g')
    ) THEN
        RAISE EXCEPTION 'An active item already uses this model number.' USING ERRCODE = '23505';
    END IF;
    IF EXISTS (
        SELECT 1 FROM items i
        WHERE i.is_deleted = FALSE AND i.item_id <> p_item_id
          AND regexp_replace(lower(i.item_name), '[^[:alnum:]]', '', 'g')
              = regexp_replace(lower(p_item_name), '[^[:alnum:]]', '', 'g')
    ) THEN
        RAISE EXCEPTION 'An active item already uses this name.' USING ERRCODE = '23505';
    END IF;

    v_tier_code := v_item.tier_code;
    IF p_price_tier <> v_item.price_tier THEN
        v_prefix := CASE WHEN p_price_tier = 'Wholesale' THEN 'WLS' ELSE 'RT' END;
        SELECT COALESCE(MAX(substring(tier_code FROM length(v_prefix) + 2)::INTEGER), 0) + 1
          INTO v_tier_number
          FROM items
         WHERE tier_code ~ ('^' || v_prefix || '-[0-9]+$');
        v_tier_code := v_prefix || '-' || lpad(v_tier_number::TEXT, 3, '0');
    END IF;

    UPDATE items SET
        sku = p_sku,
        item_name = p_item_name,
        price_tier = p_price_tier,
        tier_code = v_tier_code,
        retail_price = p_retail_price,
        wholesale_price = p_wholesale_price,
        wholesale_min_qty = p_wholesale_min_qty,
        discount_percent = p_discount_percent,
        stock_qty = p_stock_qty,
        warranty_days = p_warranty_days,
        photo_url = p_photo_url,
        updated_at = NOW()
    WHERE item_id = p_item_id;

    IF p_stock_qty <> v_item.stock_qty THEN
        INSERT INTO stock_movements (
            item_id, employee_id, movement_type, qty_change, stock_before, stock_after, notes
        ) VALUES (
            p_item_id, p_employee_id,
            CASE WHEN p_stock_qty > v_item.stock_qty THEN 'Restock' ELSE 'Adjustment' END,
            p_stock_qty - v_item.stock_qty, v_item.stock_qty, p_stock_qty, 'Edited in Inventory'
        );
    END IF;
END;
$$;

CREATE OR REPLACE PROCEDURE sp_soft_delete_item(IN p_item_id INTEGER)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    UPDATE items SET is_deleted = TRUE, updated_at = NOW()
     WHERE item_id = p_item_id AND is_deleted = FALSE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Active item not found.' USING ERRCODE = 'P0002';
    END IF;
END;
$$;

CREATE OR REPLACE PROCEDURE sp_create_employee(
    IN p_full_name VARCHAR,
    IN p_password_hash TEXT,
    IN p_role VARCHAR,
    IN p_phone VARCHAR,
    IN p_photo_url TEXT,
    INOUT o_employee_id VARCHAR
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_next_id INTEGER;
    v_max_id INTEGER;
    v_sequence_last INTEGER;
    v_sequence_called BOOLEAN;
BEGIN
    IF p_full_name IS NULL OR btrim(p_full_name) = ''
       OR p_password_hash IS NULL OR p_password_hash = ''
       OR p_role NOT IN ('Admin', 'Cashier')
       OR (p_phone IS NOT NULL AND p_phone !~ '^09[0-9]{9}$') THEN
        RAISE EXCEPTION 'Employee values are invalid.' USING ERRCODE = '22023';
    END IF;
    PERFORM pg_advisory_xact_lock(7182402);
    IF EXISTS (
        SELECT 1 FROM employees e
        WHERE regexp_replace(lower(e.full_name), '[^[:alnum:]]', '', 'g')
              = regexp_replace(lower(p_full_name), '[^[:alnum:]]', '', 'g')
    ) THEN
        RAISE EXCEPTION 'An employee already uses this name.' USING ERRCODE = '23505';
    END IF;
    IF p_phone IS NOT NULL AND EXISTS (SELECT 1 FROM employees WHERE phone = p_phone) THEN
        RAISE EXCEPTION 'An employee already uses this contact number.' USING ERRCODE = '23505';
    END IF;
    IF p_role = 'Admin' AND (SELECT COUNT(*) FROM employees WHERE role = 'Admin') >= 2 THEN
        RAISE EXCEPTION 'Only two admin accounts are allowed.' USING ERRCODE = '23514';
    END IF;

    SELECT COALESCE(MAX(substring(employee_id FROM 5)::INTEGER), 0)
      INTO v_max_id
      FROM employees
     WHERE employee_id ~ '^EMP-[0-9]+$';
    SELECT last_value, is_called INTO v_sequence_last, v_sequence_called
      FROM employee_id_seq;
    IF v_sequence_called THEN
        v_next_id := GREATEST(v_max_id, v_sequence_last) + 1;
    ELSE
        v_next_id := GREATEST(v_max_id + 1, v_sequence_last);
    END IF;
    PERFORM setval('employee_id_seq', v_next_id, TRUE);
    o_employee_id := 'EMP-' || lpad(v_next_id::TEXT, 3, '0');

    INSERT INTO employees (employee_id, full_name, username, password_hash, role, phone, photo_url)
    VALUES (o_employee_id, p_full_name, lower(o_employee_id), p_password_hash, p_role, p_phone, p_photo_url);
END;
$$;

CREATE OR REPLACE PROCEDURE sp_update_employee(
    IN p_employee_id VARCHAR,
    IN p_full_name VARCHAR,
    IN p_role VARCHAR,
    IN p_phone VARCHAR,
    IN p_photo_url TEXT,
    IN p_password_hash TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_employee employees%ROWTYPE;
BEGIN
    PERFORM pg_advisory_xact_lock(7182402);
    SELECT * INTO v_employee FROM employees
     WHERE employee_id = p_employee_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Employee not found.' USING ERRCODE = 'P0002';
    END IF;
    IF p_full_name IS NULL OR btrim(p_full_name) = ''
       OR p_password_hash IS NULL OR p_password_hash = ''
       OR p_role NOT IN ('Admin', 'Cashier')
       OR (p_phone IS NOT NULL AND p_phone !~ '^09[0-9]{9}$') THEN
        RAISE EXCEPTION 'Employee values are invalid.' USING ERRCODE = '22023';
    END IF;
    IF EXISTS (
        SELECT 1 FROM employees e
        WHERE e.employee_id <> p_employee_id
          AND regexp_replace(lower(e.full_name), '[^[:alnum:]]', '', 'g')
              = regexp_replace(lower(p_full_name), '[^[:alnum:]]', '', 'g')
    ) THEN
        RAISE EXCEPTION 'An employee already uses this name.' USING ERRCODE = '23505';
    END IF;
    IF p_phone IS NOT NULL AND EXISTS (
        SELECT 1 FROM employees WHERE employee_id <> p_employee_id AND phone = p_phone
    ) THEN
        RAISE EXCEPTION 'An employee already uses this contact number.' USING ERRCODE = '23505';
    END IF;
    IF p_role = 'Admin' AND v_employee.role <> 'Admin'
       AND (SELECT COUNT(*) FROM employees WHERE role = 'Admin') >= 2 THEN
        RAISE EXCEPTION 'Only two admin accounts are allowed.' USING ERRCODE = '23514';
    END IF;

    UPDATE employees SET
        full_name = p_full_name, role = p_role, phone = p_phone,
        photo_url = p_photo_url, password_hash = p_password_hash
    WHERE employee_id = p_employee_id;
END;
$$;

CREATE OR REPLACE PROCEDURE sp_set_employee_active(
    IN p_employee_id VARCHAR,
    IN p_is_active BOOLEAN
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    UPDATE employees SET is_active = p_is_active
     WHERE employee_id = p_employee_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Employee not found.' USING ERRCODE = 'P0002';
    END IF;
    IF NOT p_is_active THEN
        UPDATE employee_sessions SET logout_at = NOW()
         WHERE employee_id = p_employee_id AND logout_at IS NULL;
    END IF;
END;
$$;

CREATE OR REPLACE PROCEDURE sp_start_employee_session(
    IN p_employee_id VARCHAR,
    INOUT o_session_id INTEGER
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM employees WHERE employee_id = p_employee_id AND is_active) THEN
        RAISE EXCEPTION 'Active employee not found.' USING ERRCODE = 'P0002';
    END IF;
    UPDATE employee_sessions
    SET logout_at = NOW()
    WHERE employee_id = p_employee_id
    AND logout_at IS NULL;
    INSERT INTO employee_sessions (employee_id, login_at)
    VALUES (p_employee_id, NOW())
    RETURNING session_id INTO o_session_id;
END;
$$;

DROP PROCEDURE IF EXISTS sp_end_employee_session(INTEGER);

CREATE OR REPLACE PROCEDURE sp_end_employee_session(
    IN p_session_id INTEGER,
    IN p_employee_id VARCHAR
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
    UPDATE employee_sessions SET logout_at = NOW()
     WHERE session_id = p_session_id
       AND employee_id = p_employee_id
       AND logout_at IS NULL;
END;
$$;

CREATE OR REPLACE PROCEDURE sp_create_sale(
    IN p_processed_by VARCHAR,
    IN p_subtotal NUMERIC,
    IN p_discount_amount NUMERIC,
    IN p_vat_amount NUMERIC,
    IN p_total_amount NUMERIC,
    IN p_payment_method VARCHAR,
    IN p_amount_received NUMERIC,
    IN p_change_amount NUMERIC,
    IN p_payment_ref VARCHAR,
    IN p_lines JSONB,
    INOUT o_receipt_no VARCHAR,
    INOUT o_sale_id INTEGER,
    INOUT o_receipt_token UUID,
    INOUT o_created_at TIMESTAMPTZ
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_line RECORD;
    v_item items%ROWTYPE;
    v_expected_tier VARCHAR(20);
    v_expected_price NUMERIC(12, 2);
    v_expected_total NUMERIC(12, 2);
    v_subtotal NUMERIC := 0;
    v_total NUMERIC := 0;
    v_next_receipt BIGINT;
BEGIN
    IF jsonb_typeof(p_lines) IS DISTINCT FROM 'array' OR jsonb_array_length(p_lines) = 0 THEN
        RAISE EXCEPTION 'A sale must contain at least one item.' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM employees WHERE employee_id = p_processed_by AND is_active) THEN
        RAISE EXCEPTION 'Active cashier not found.' USING ERRCODE = '22023';
    END IF;
    IF p_payment_method NOT IN ('Cash', 'E-wallet') THEN
        RAISE EXCEPTION 'Payment method is invalid.' USING ERRCODE = '22023';
    END IF;
    IF EXISTS (
        SELECT item_id
        FROM jsonb_to_recordset(p_lines) AS x(item_id INTEGER, quantity INTEGER)
        GROUP BY item_id HAVING COUNT(*) > 1
    ) THEN
        RAISE EXCEPTION 'Sale lines must be grouped by item.' USING ERRCODE = '22023';
    END IF;

    FOR v_line IN
        SELECT * FROM jsonb_to_recordset(p_lines) AS x(
            item_id INTEGER,
            quantity INTEGER,
            price_tier VARCHAR(20),
            unit_price NUMERIC,
            line_total NUMERIC,
            discount_percent NUMERIC,
            warranty_duration_days INTEGER,
            warranty_end TIMESTAMPTZ
        )
        ORDER BY item_id
    LOOP
        IF v_line.item_id IS NULL OR v_line.quantity IS NULL OR v_line.quantity <= 0 THEN
            RAISE EXCEPTION 'Sale item or quantity is invalid.' USING ERRCODE = '22023';
        END IF;
        SELECT * INTO v_item FROM items
         WHERE item_id = v_line.item_id AND is_deleted = FALSE
         FOR UPDATE;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'A product in this order is unavailable.' USING ERRCODE = 'P0002';
        END IF;
        IF v_item.stock_qty < v_line.quantity THEN
            RAISE EXCEPTION 'Insufficient stock for item %.', v_line.item_id USING ERRCODE = '23514';
        END IF;

        v_expected_tier := 'Retail';
        v_expected_price := v_item.retail_price;
        IF v_item.wholesale_min_qty IS NOT NULL
           AND v_line.quantity >= v_item.wholesale_min_qty
           AND v_item.wholesale_price < v_item.retail_price THEN
            v_expected_tier := 'Wholesale';
            v_expected_price := v_item.wholesale_price;
        END IF;
        v_expected_total := round(v_expected_price * v_line.quantity
                                  * (100 - v_item.discount_percent) / 100, 2);
        IF v_line.price_tier IS DISTINCT FROM v_expected_tier
           OR v_line.unit_price IS DISTINCT FROM v_expected_price
           OR v_line.discount_percent IS DISTINCT FROM v_item.discount_percent
           OR v_line.line_total IS DISTINCT FROM v_expected_total
           OR v_line.warranty_duration_days IS DISTINCT FROM v_item.warranty_days
           OR v_line.warranty_end IS NULL THEN
            RAISE EXCEPTION 'Sale prices or warranty details no longer match the item.' USING ERRCODE = '22023';
        END IF;

        v_subtotal := v_subtotal + v_expected_price * v_line.quantity;
        v_total := v_total + v_expected_total;
    END LOOP;

    v_subtotal := round(v_subtotal, 2);
    v_total := round(v_total, 2);
    IF p_subtotal IS DISTINCT FROM v_subtotal
       OR p_total_amount IS DISTINCT FROM v_total
       OR p_discount_amount IS DISTINCT FROM round(v_subtotal - v_total, 2)
       OR p_vat_amount IS NULL
       OR abs(p_vat_amount - round(v_total - v_total / 1.12, 2)) > 0.01 THEN
        RAISE EXCEPTION 'Sale totals do not match the item lines.' USING ERRCODE = '22023';
    END IF;
    IF p_payment_method = 'Cash' THEN
        IF p_amount_received < v_total
           OR p_change_amount IS DISTINCT FROM round(p_amount_received - v_total, 2)
           OR p_payment_ref IS NOT NULL THEN
            RAISE EXCEPTION 'Cash payment values are invalid.' USING ERRCODE = '22023';
        END IF;
    ELSIF p_amount_received IS DISTINCT FROM v_total
       OR p_change_amount IS DISTINCT FROM 0
       OR p_payment_ref IS NULL OR btrim(p_payment_ref) = '' OR length(p_payment_ref) > 40 THEN
        RAISE EXCEPTION 'E-wallet payment values are invalid.' USING ERRCODE = '22023';
    END IF;

    PERFORM pg_advisory_xact_lock(7182403);
    SELECT COALESCE(MAX(receipt_no::INTEGER), 1000) + 1
      INTO v_next_receipt
      FROM sales;
    o_receipt_no := v_next_receipt::TEXT;

    INSERT INTO sales (
        receipt_no, processed_by, subtotal, discount_amount, vat_amount, total_amount,
        payment_method, amount_received, change_amount, payment_ref
    ) VALUES (
        o_receipt_no, p_processed_by, v_subtotal, p_discount_amount, p_vat_amount, v_total,
        p_payment_method, p_amount_received, p_change_amount, p_payment_ref
    )
    RETURNING sale_id, receipt_token, created_at
         INTO o_sale_id, o_receipt_token, o_created_at;

    FOR v_line IN
        SELECT * FROM jsonb_to_recordset(p_lines) AS x(
            item_id INTEGER,
            quantity INTEGER,
            price_tier VARCHAR(20),
            unit_price NUMERIC,
            line_total NUMERIC,
            discount_percent NUMERIC,
            warranty_duration_days INTEGER,
            warranty_end TIMESTAMPTZ
        )
        ORDER BY item_id
    LOOP
        INSERT INTO sale_items (
            sale_id, item_id, price_tier, quantity, unit_price, line_total,
            discount_percent, warranty_end, warranty_duration_days
        ) VALUES (
            o_sale_id, v_line.item_id, v_line.price_tier, v_line.quantity,
            v_line.unit_price, v_line.line_total, v_line.discount_percent,
            v_line.warranty_end, v_line.warranty_duration_days
        );
    END LOOP;
END;
$$;

CREATE OR REPLACE PROCEDURE sp_create_return(
    IN p_sale_item_id INTEGER,
    IN p_processed_by VARCHAR,
    IN p_reason TEXT,
    IN p_restock_item BOOLEAN,
    IN p_outcome VARCHAR
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
    v_line RECORD;
    v_employee RECORD;
BEGIN
    SELECT si.quantity, si.warranty_duration_days, si.warranty_end,
           s.processed_by AS seller_id, i.is_deleted
      INTO v_line
      FROM sale_items si
      JOIN sales s ON s.sale_id = si.sale_id
      JOIN items i ON i.item_id = si.item_id
     WHERE si.sale_item_id = p_sale_item_id
     FOR UPDATE OF si;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Sale item not found.' USING ERRCODE = 'P0002';
    END IF;
    SELECT role, is_active INTO v_employee
      FROM employees WHERE employee_id = p_processed_by;
    IF NOT FOUND OR NOT v_employee.is_active THEN
        RAISE EXCEPTION 'Active employee not found.' USING ERRCODE = '22023';
    END IF;
    IF v_employee.role <> 'Admin' AND v_line.seller_id <> p_processed_by THEN
        RAISE EXCEPTION 'Employee may only process their own sale.' USING ERRCODE = '42501';
    END IF;
    IF EXISTS (SELECT 1 FROM item_returns WHERE sale_item_id = p_sale_item_id) THEN
        RAISE EXCEPTION 'This sale can no longer be returned.' USING ERRCODE = '23505';
    END IF;
    IF v_line.warranty_duration_days <= 0
       OR v_line.warranty_end IS NULL OR v_line.warranty_end < NOW() THEN
        RAISE EXCEPTION 'The warranty is not active.' USING ERRCODE = '22023';
    END IF;
    IF p_reason IS NULL OR length(btrim(p_reason)) < 3 OR length(p_reason) > 300 THEN
        RAISE EXCEPTION 'A return reason is required.' USING ERRCODE = '22023';
    END IF;
    IF p_outcome NOT IN ('Approved', 'Refused')
       OR (p_outcome = 'Refused' AND p_restock_item) THEN
        RAISE EXCEPTION 'Return decision is invalid.' USING ERRCODE = '22023';
    END IF;

    INSERT INTO item_returns (
        sale_item_id, processed_by, return_qty, reason, restock_item, outcome
    ) VALUES (
        p_sale_item_id, p_processed_by, v_line.quantity, p_reason,
        p_restock_item AND p_outcome = 'Approved' AND NOT v_line.is_deleted, p_outcome
    );
END;
$$;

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
        EXECUTE format('REVOKE ALL ON PROCEDURE public.%I(%s) FROM PUBLIC',
                       v_proc.proname, v_proc.arguments);
    END LOOP;
END;
$$;
