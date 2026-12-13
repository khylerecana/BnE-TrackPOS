-- Employees: contact number
ALTER TABLE employees ADD COLUMN IF NOT EXISTS phone VARCHAR(11);

-- Audit: allow the action "Login" (failed logins are saved too)
ALTER TABLE audit_logs DROP CONSTRAINT IF EXISTS audit_logs_action_type_check;
ALTER TABLE audit_logs ADD CONSTRAINT audit_logs_action_type_check
    CHECK (action_type IN ('Create', 'Update', 'Delete', 'Login'));

-- Items: wholesale quantity, warranty in days, tier code (RT-001 / WLS-001)
ALTER TABLE items ADD COLUMN IF NOT EXISTS wholesale_min_qty INT;
ALTER TABLE items ADD COLUMN IF NOT EXISTS warranty_days INT NOT NULL DEFAULT 365 CHECK (warranty_days >= 0);
ALTER TABLE items ADD COLUMN IF NOT EXISTS tier_code VARCHAR(12);
ALTER TABLE items ALTER COLUMN low_stock_threshold SET DEFAULT 10;
UPDATE items SET low_stock_threshold = 10;
UPDATE items SET tier_code = 'WLS-' || LPAD(item_id::TEXT, 3, '0') WHERE tier_code IS NULL AND price_tier = 'Wholesale';
UPDATE items SET tier_code = 'RT-' || LPAD(item_id::TEXT, 3, '0') WHERE tier_code IS NULL;
-- The PHP code checks that the Model # (sku) is unique, so a deleted item can free its Model #
ALTER TABLE items DROP CONSTRAINT IF EXISTS items_sku_key;

-- Items: allow the category "Both" (sold as Retail and Wholesale)
ALTER TABLE items DROP CONSTRAINT IF EXISTS items_price_tier_check;
UPDATE items SET price_tier = 'Both' WHERE price_tier IN ('Regular', 'Bulk');
ALTER TABLE items ALTER COLUMN price_tier SET DEFAULT 'Retail';
ALTER TABLE items ADD CONSTRAINT items_price_tier_check
    CHECK (price_tier IN ('Retail', 'Wholesale', 'Both'));
ALTER TABLE items DROP COLUMN IF EXISTS regular_price;
ALTER TABLE items DROP COLUMN IF EXISTS bulk_price;

-- Keep historical sale tiers aligned with the two supported prices.
ALTER TABLE sale_items DROP CONSTRAINT IF EXISTS sale_items_price_tier_check;
UPDATE sale_items SET price_tier = 'Retail' WHERE price_tier = 'Regular';
UPDATE sale_items SET price_tier = 'Wholesale' WHERE price_tier = 'Bulk';
ALTER TABLE sale_items ADD CONSTRAINT sale_items_price_tier_check
    CHECK (price_tier IN ('Retail', 'Wholesale'));

-- Sales: GCash reference number
ALTER TABLE sales ADD COLUMN IF NOT EXISTS payment_ref VARCHAR(60);

-- Sold lines: remember the discount and the warranty at the time of the sale
ALTER TABLE sale_items ADD COLUMN IF NOT EXISTS discount_percent NUMERIC(5, 2) NOT NULL DEFAULT 0;
ALTER TABLE sale_items ADD COLUMN IF NOT EXISTS warranty_duration_days INT NOT NULL DEFAULT 365 CHECK (warranty_duration_days >= 0);
ALTER TABLE sale_items ADD COLUMN IF NOT EXISTS warranty_end TIMESTAMPTZ;
-- A 100% discount makes a price of 0, so allow 0
ALTER TABLE sale_items DROP CONSTRAINT IF EXISTS sale_items_unit_price_check;

-- Returns: the staff decision is either Approved or Refused
ALTER TABLE item_returns ADD COLUMN IF NOT EXISTS outcome VARCHAR(10) NOT NULL DEFAULT 'Approved';

-- Indexes (make the lists load faster when there is a lot of data)
CREATE INDEX IF NOT EXISTS idx_sale_items_item ON sale_items (item_id);
CREATE INDEX IF NOT EXISTS idx_sale_items_sale ON sale_items (sale_id);
CREATE INDEX IF NOT EXISTS idx_sales_created ON sales (created_at);
CREATE INDEX IF NOT EXISTS idx_sessions_employee ON employee_sessions (employee_id);

-- Inventory Health & Dead Stock Flag (no sale in last 90 days)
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

-- Default admin and cashiers
CREATE EXTENSION IF NOT EXISTS pgcrypto;

INSERT INTO employees (employee_id, full_name, username, password_hash, role)
VALUES
    ('EMP-001', 'Mara Tolentino',   'emp-001', crypt('admin001', gen_salt('bf', 10)), 'Admin'),
    ('EMP-002', 'Christine Pineda', 'emp-002', crypt('cash0002', gen_salt('bf', 10)), 'Cashier'),
    ('EMP-003', 'Khyle Recana',     'emp-003', crypt('cash0003', gen_salt('bf', 10)), 'Cashier'),
    ('EMP-004', 'Emmanuel Managa',  'emp-004', crypt('cash0004', gen_salt('bf', 10)), 'Cashier')
ON CONFLICT (employee_id) DO UPDATE
    SET full_name = EXCLUDED.full_name
    WHERE employees.full_name = employees.employee_id;  -- only replaces a name like "EMP-001"

SELECT setval('employee_id_seq', MAX(SUBSTRING(employee_id FROM 5)::INT)) FROM employees;