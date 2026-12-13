-- Employees: contact number
ALTER TABLE employees ADD COLUMN IF NOT EXISTS phone VARCHAR(11);

-- Audit: allow the action "Login" (failed logins are saved too)
ALTER TABLE audit_logs DROP CONSTRAINT IF EXISTS audit_logs_action_type_check;
ALTER TABLE audit_logs ADD CONSTRAINT audit_logs_action_type_check
    CHECK (action_type IN ('Create', 'Update', 'Delete', 'Login'));

-- Items: wholesale quantity, warranty in months, tier code (RT-001 / WLS-001)
ALTER TABLE items ADD COLUMN IF NOT EXISTS wholesale_min_qty INT;
ALTER TABLE items ADD COLUMN IF NOT EXISTS warranty_months INT NOT NULL DEFAULT 0;
ALTER TABLE items ADD COLUMN IF NOT EXISTS tier_code VARCHAR(12);
ALTER TABLE items ALTER COLUMN low_stock_threshold SET DEFAULT 10;
UPDATE items SET low_stock_threshold = 10;
UPDATE items SET tier_code = 'WLS-' || LPAD(item_id::TEXT, 3, '0') WHERE tier_code IS NULL AND price_tier = 'Wholesale';
UPDATE items SET tier_code = 'RT-' || LPAD(item_id::TEXT, 3, '0') WHERE tier_code IS NULL;
-- The PHP code checks that the Model # (sku) is unique, so a deleted item can free its Model #
ALTER TABLE items DROP CONSTRAINT IF EXISTS items_sku_key;

-- Items: allow the category "Both" (sold as Retail and Wholesale)
ALTER TABLE items DROP CONSTRAINT IF EXISTS items_price_tier_check;
ALTER TABLE items ADD CONSTRAINT items_price_tier_check
    CHECK (price_tier IN ('Regular', 'Retail', 'Wholesale', 'Bulk', 'Both'));

-- Sales: GCash reference number
ALTER TABLE sales ADD COLUMN IF NOT EXISTS payment_ref VARCHAR(60);

-- Sold lines: remember the discount and the warranty at the time of the sale
ALTER TABLE sale_items ADD COLUMN IF NOT EXISTS discount_percent NUMERIC(5, 2) NOT NULL DEFAULT 0;
ALTER TABLE sale_items ADD COLUMN IF NOT EXISTS warranty_months INT NOT NULL DEFAULT 0;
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
