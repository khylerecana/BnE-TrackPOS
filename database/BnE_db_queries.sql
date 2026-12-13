
-- 1. Employees (ID is auto-generated and never reused; soft-deleted via is_active)
CREATE TABLE employees (
    employee_id VARCHAR(20) PRIMARY KEY, -- e.g., EMP-001
    full_name VARCHAR(120) NOT NULL,
    username VARCHAR(60) UNIQUE NOT NULL,
    password_hash TEXT NOT NULL,
    role VARCHAR(20) NOT NULL CHECK (role IN ('Admin', 'Cashier')),
    photo_url TEXT,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Separate sequence so deleted employee IDs are never reused
CREATE SEQUENCE employee_id_seq START 1;

-- 2. Employee Login/Logout Sessions (8:00 AM - 5:00 PM shift)
CREATE TABLE employee_sessions (
    session_id SERIAL PRIMARY KEY,
    employee_id VARCHAR(20) NOT NULL REFERENCES employees(employee_id),
    login_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    logout_at TIMESTAMPTZ,
    duration_minutes INT,
    attendance_label VARCHAR(20) CHECK (attendance_label IN ('Early', 'On time', 'Late', 'O.T.'))
);

-- 3. Inventory Items (with Regular, Retail, Wholesale, and Bulk prices)
CREATE TABLE items (
    item_id SERIAL PRIMARY KEY,
    sku VARCHAR(50) UNIQUE NOT NULL,
    item_name VARCHAR(120) NOT NULL,
        price_tier VARCHAR(20) NOT NULL DEFAULT 'Regular'
        CHECK (price_tier IN ('Regular', 'Retail', 'Wholesale', 'Bulk', 'Both')),
    regular_price NUMERIC(12, 2) NOT NULL CHECK (regular_price > 0),
    retail_price NUMERIC(12, 2) NOT NULL CHECK (retail_price > 0),
    wholesale_price NUMERIC(12, 2) NOT NULL CHECK (wholesale_price > 0),
    bulk_price NUMERIC(12, 2) NOT NULL CHECK (bulk_price > 0),
    discount_percent NUMERIC(5, 2) NOT NULL DEFAULT 0 CHECK (discount_percent >= 0 AND discount_percent <= 100),
    stock_qty INT NOT NULL DEFAULT 0 CHECK (stock_qty >= 0),
    low_stock_threshold INT NOT NULL DEFAULT 10 CHECK (low_stock_threshold >= 0), -- It sets the low-stock limit to 10 by default.
    warranty_days INT NOT NULL DEFAULT 365 CHECK (warranty_days >= 0),
    photo_url TEXT,
    is_deleted BOOLEAN NOT NULL DEFAULT FALSE,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 4. Sales / Receipts
CREATE TABLE sales (
    sale_id SERIAL PRIMARY KEY,
    receipt_no VARCHAR(30) UNIQUE NOT NULL,
    receipt_token UUID UNIQUE NOT NULL DEFAULT gen_random_uuid(), -- Unguessable QR link token
    register_no VARCHAR(20) NOT NULL DEFAULT 'Register 1',
    processed_by VARCHAR(20) NOT NULL REFERENCES employees(employee_id),
    subtotal NUMERIC(12, 2) NOT NULL CHECK (subtotal >= 0),
    discount_amount NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (discount_amount >= 0),
    vat_amount NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (vat_amount >= 0),
    total_amount NUMERIC(12, 2) NOT NULL CHECK (total_amount >= 0),
    payment_method VARCHAR(20) NOT NULL CHECK (payment_method IN ('Cash', 'E-wallet', 'Bank')),
    amount_received NUMERIC(12, 2) CHECK (amount_received >= 0),
    change_amount NUMERIC(12, 2) DEFAULT 0 CHECK (change_amount >= 0),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 5. Sold Items + Per-Item Warranty Details
CREATE TABLE sale_items (
    sale_item_id SERIAL PRIMARY KEY,
    sale_id INT NOT NULL REFERENCES sales(sale_id) ON DELETE CASCADE,
    item_id INT NOT NULL REFERENCES items(item_id),
    price_tier VARCHAR(20) NOT NULL CHECK (price_tier IN ('Regular', 'Retail', 'Wholesale', 'Bulk')),
    quantity INT NOT NULL CHECK (quantity > 0),
    unit_price NUMERIC(12, 2) NOT NULL CHECK (unit_price > 0),
    line_total NUMERIC(12, 2) NOT NULL CHECK (line_total >= 0),
    purchase_date DATE NOT NULL DEFAULT CURRENT_DATE,
    warranty_start_date DATE NOT NULL DEFAULT CURRENT_DATE,
    warranty_duration_days INT NOT NULL DEFAULT 365 CHECK (warranty_duration_days >= 0)
);

-- 6. Customer Returns (Defective Items)
CREATE TABLE item_returns (
    return_id SERIAL PRIMARY KEY,
    sale_item_id INT NOT NULL REFERENCES sale_items(sale_item_id),
    processed_by VARCHAR(20) NOT NULL REFERENCES employees(employee_id),
    return_qty INT NOT NULL CHECK (return_qty > 0),
    reason TEXT NOT NULL,
    restock_item BOOLEAN NOT NULL DEFAULT FALSE,
    returned_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 7. Stock Movements (Every stock change)
CREATE TABLE stock_movements (
    movement_id SERIAL PRIMARY KEY,
    item_id INT NOT NULL REFERENCES items(item_id),
    employee_id VARCHAR(20) NOT NULL REFERENCES employees(employee_id),
    movement_type VARCHAR(20) NOT NULL CHECK (movement_type IN ('Sale', 'Restock', 'Adjustment', 'Return')),
    qty_change INT NOT NULL, -- negative for deduction, positive for addition
    stock_before INT NOT NULL CHECK (stock_before >= 0),
    stock_after INT NOT NULL CHECK (stock_after >= 0),
    notes TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 8. Immutable Audit Logs (Inventory, Employee, Transaction)
CREATE TABLE audit_logs (
    audit_id SERIAL PRIMARY KEY,
    action_type VARCHAR(20) NOT NULL CHECK (action_type IN ('Create', 'Update', 'Delete')),
    module_name VARCHAR(30) NOT NULL CHECK (module_name IN ('Inventory', 'Employee', 'Transaction')),
    details TEXT NOT NULL,
    before_value TEXT,
    after_value TEXT,
    status VARCHAR(20) NOT NULL DEFAULT 'Success' CHECK (status IN ('Success', 'Failed')),
    changed_by VARCHAR(20) REFERENCES employees(employee_id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 9. Archived Sales (Optional: for archiving sales older than 1 year)
CREATE TABLE archived_sales (
    sale_id INT PRIMARY KEY,
    receipt_no VARCHAR(30) NOT NULL,
    register_no VARCHAR(20),
    processed_by VARCHAR(20),
    total_amount NUMERIC(12, 2),
    payment_method VARCHAR(20),
    sale_created_at TIMESTAMPTZ,
    archived_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 1. Employee Sales Today & Order Count (for Employee page)
CREATE OR REPLACE VIEW v_employee_daily_performance AS
SELECT
    e.employee_id,
    e.full_name,
    e.role,
    e.is_active,
    COUNT(s.sale_id) FILTER (WHERE (s.created_at AT TIME ZONE 'Asia/Manila')::date = (NOW() AT TIME ZONE 'Asia/Manila')::date) AS orders_today,
    COALESCE(SUM(s.total_amount) FILTER (WHERE (s.created_at AT TIME ZONE 'Asia/Manila')::date = (NOW() AT TIME ZONE 'Asia/Manila')::date), 0) AS sales_today
FROM employees e
LEFT JOIN sales s ON e.employee_id = s.processed_by
GROUP BY e.employee_id, e.full_name, e.role, e.is_active;

-- 2. Warranty Status & Expiring Soon (Active / Expired)
CREATE OR REPLACE VIEW v_item_warranty_status AS
SELECT
    si.sale_item_id,
    s.receipt_no,
    i.item_name,
    si.purchase_date,
    si.warranty_start_date,
    si.warranty_duration_days,
    (si.warranty_start_date + si.warranty_duration_days) AS warranty_end_date,
    CASE
        WHEN CURRENT_DATE <= (si.warranty_start_date + si.warranty_duration_days) THEN 'Active'
        ELSE 'Expired'
    END AS warranty_status,
    ((si.warranty_start_date + si.warranty_duration_days) - CURRENT_DATE) AS days_remaining
FROM sale_items si
JOIN sales s ON si.sale_id = s.sale_id
JOIN items i ON si.item_id = i.item_id;

-- 3. Inventory Health & Dead Stock Flag (no sale in last 90 days)
CREATE OR REPLACE VIEW v_inventory_health AS
SELECT
    i.item_id,
    i.sku,
    i.item_name,
    i.stock_qty,
    i.low_stock_threshold,
    CASE
        WHEN i.stock_qty = 0 THEN 'Out of stock'
        WHEN i.stock_qty <= i.low_stock_threshold THEN 'Low stock'
        ELSE 'In stock'
    END AS stock_status,
    MAX(s.created_at) AS last_sold_at,
    CASE
        WHEN MAX(s.created_at) IS NULL OR MAX(s.created_at) < NOW() - INTERVAL '90 days' THEN TRUE
        ELSE FALSE
    END AS is_dead_stock,
    CASE
        WHEN MAX(s.created_at) IS NULL OR MAX(s.created_at) < NOW() - INTERVAL '90 days' THEN 15
        ELSE 0
    END AS suggested_discount_percent
FROM items i
LEFT JOIN sale_items si ON i.item_id = si.item_id
LEFT JOIN sales s ON si.sale_id = s.sale_id
WHERE i.is_deleted = FALSE
GROUP BY i.item_id, i.sku, i.item_name, i.stock_qty, i.low_stock_threshold;

-- 4. Minimal Receipt View for Mobile QR Page (RA 10173 privacy-friendly)
CREATE OR REPLACE VIEW v_receipt_public AS
SELECT
    s.receipt_no,
    s.receipt_token,
    s.created_at AS purchase_timestamp,
    s.payment_method,
    s.subtotal,
    s.discount_amount,
    s.vat_amount,
    s.total_amount,
    i.item_name,
    si.price_tier,
    si.quantity,
    si.unit_price,
    si.line_total,
    si.purchase_date,
    si.warranty_start_date,
    (si.warranty_start_date + si.warranty_duration_days) AS warranty_end_date
FROM sales s
JOIN sale_items si ON s.sale_id = si.sale_id
JOIN items i ON si.item_id = i.item_id;

-- 1. Auto-generate Employee ID (EMP-001, EMP-002...) before insert
CREATE OR REPLACE FUNCTION fn_generate_employee_id()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.employee_id IS NULL OR NEW.employee_id = '' THEN
        NEW.employee_id := 'EMP-' || LPAD(nextval('employee_id_seq')::TEXT, 3, '0');
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_generate_employee_id
BEFORE INSERT ON employees
FOR EACH ROW
EXECUTE FUNCTION fn_generate_employee_id();

-- 2. Deduct stock safely on sale (prevents overselling) & log stock movement
CREATE OR REPLACE FUNCTION fn_deduct_stock_on_sale()
RETURNS TRIGGER AS $$
DECLARE
    current_stock INT;
    cashier_id VARCHAR(20);
    rec_no VARCHAR(30);
BEGIN
    SELECT stock_qty INTO current_stock
    FROM items
    WHERE item_id = NEW.item_id
    FOR UPDATE; -- Locks row during transaction so simultaneous sales don't oversell

    IF current_stock IS NULL THEN
        RAISE EXCEPTION 'Item % does not exist', NEW.item_id;
    END IF;

    IF current_stock < NEW.quantity THEN
        RAISE EXCEPTION 'Insufficient stock for item %. Available: %, Requested: %',
            NEW.item_id, current_stock, NEW.quantity;
    END IF;

    UPDATE items
    SET stock_qty = stock_qty - NEW.quantity,
        updated_at = NOW()
    WHERE item_id = NEW.item_id;

    SELECT processed_by, receipt_no INTO cashier_id, rec_no
    FROM sales
    WHERE sale_id = NEW.sale_id;

    INSERT INTO stock_movements (
        item_id, employee_id, movement_type, qty_change, stock_before, stock_after, notes
    ) VALUES (
        NEW.item_id,
        cashier_id,
        'Sale',
        -NEW.quantity,
        current_stock,
        current_stock - NEW.quantity,
        'Sale receipt ' || rec_no
    );

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_deduct_stock_on_sale
AFTER INSERT ON sale_items
FOR EACH ROW
EXECUTE FUNCTION fn_deduct_stock_on_sale();

-- 3. Prevent editing or deleting audit logs (Must Have security rule)
CREATE OR REPLACE FUNCTION fn_protect_audit_logs()
RETURNS TRIGGER AS $$
BEGIN
    RAISE EXCEPTION 'Audit logs cannot be modified or deleted.';
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_protect_audit_logs
BEFORE UPDATE OR DELETE ON audit_logs
FOR EACH ROW
EXECUTE FUNCTION fn_protect_audit_logs();

-- 4. Compute session duration & attendance label (8:00 AM - 5:00 PM work hours)
CREATE OR REPLACE FUNCTION fn_label_employee_session()
RETURNS TRIGGER AS $$
DECLARE
    login_time TIME;
    logout_time TIME;
BEGIN
    login_time := (NEW.login_at AT TIME ZONE 'Asia/Manila')::time;

    IF NEW.logout_at IS NOT NULL THEN
        NEW.duration_minutes := GREATEST(0, EXTRACT(EPOCH FROM (NEW.logout_at - NEW.login_at)) / 60)::INT;
        logout_time := (NEW.logout_at AT TIME ZONE 'Asia/Manila')::time;

        IF logout_time > TIME '17:00:00' THEN
            NEW.attendance_label := 'O.T.';
        ELSIF login_time < TIME '08:00:00' THEN
            NEW.attendance_label := 'Early';
        ELSIF login_time <= TIME '08:15:00' THEN
            NEW.attendance_label := 'On time';
        ELSE
            NEW.attendance_label := 'Late';
        END IF;
    ELSE
        IF login_time < TIME '08:00:00' THEN
            NEW.attendance_label := 'Early';
        ELSIF login_time <= TIME '08:15:00' THEN
            NEW.attendance_label := 'On time';
        ELSE
            NEW.attendance_label := 'Late';
        END IF;
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_label_employee_session
BEFORE INSERT OR UPDATE ON employee_sessions
FOR EACH ROW
EXECUTE FUNCTION fn_label_employee_session();