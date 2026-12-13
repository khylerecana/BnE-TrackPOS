-- generate 1,000,000 sold lines (500,000 receipts) with generate_series()
-- Generated receipts are marked register_no = 'GENERATED'.

BEGIN;

-- 1. Stop if the data was already generated, or if there is nothing to sell
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM sales WHERE register_no = 'GENERATED') THEN
        RAISE EXCEPTION 'The sales data was already generated. Nothing was changed.';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM items WHERE is_deleted = FALSE) THEN
        RAISE EXCEPTION 'No items found. Insert the items first.';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM employees WHERE is_active) THEN
        RAISE EXCEPTION 'No active employees found. Add them first.';
    END IF;
END $$;

-- 2. Numbered lists of products and cashiers, so one can be picked at random
CREATE TEMP TABLE gen_items ON COMMIT DROP AS
SELECT ROW_NUMBER() OVER (ORDER BY item_id) AS rn, item_id, retail_price, wholesale_price,
       COALESCE(wholesale_min_qty, 10) AS ws_min, discount_percent, warranty_days
FROM items
WHERE is_deleted = FALSE;

CREATE TEMP TABLE gen_staff ON COMMIT DROP AS
SELECT ROW_NUMBER() OVER (ORDER BY employee_id) AS rn, employee_id
FROM employees
WHERE is_active;

-- 3. Receipts have 1, 2, 2, 3 items in turn, which adds up to exactly 1,000,000 lines.
CREATE TEMP TABLE gen_sales ON COMMIT DROP AS
SELECT n,
       b.last_no + n AS receipt_no,
       (DATE '2025-01-01' + ((n - 1) * 711 / 500000)
        + TIME '08:00'
        + (((n - 1) * 711 % 500000) / 500000.0) * INTERVAL '9 hours') AT TIME ZONE 'Asia/Manila' AS sold_at,
       CASE n % 4 WHEN 0 THEN 1 WHEN 3 THEN 3 ELSE 2 END AS line_count,
       1 + FLOOR(random() * c.staff_count)::INT AS staff_rn,
       FLOOR(random() * c.item_count)::INT AS first_item,
       random() < 0.70 AS is_cash
FROM generate_series(1, 500000) AS n
CROSS JOIN (SELECT COALESCE(MAX(receipt_no::INT), 1000) AS last_no FROM sales) AS b
CROSS JOIN (SELECT (SELECT COUNT(*) FROM gen_staff) AS staff_count,
                   (SELECT COUNT(*) FROM gen_items) AS item_count) AS c;

-- 4. 1,000,000 sold lines. Quantities: mostly 1 to 3, sometimes wholesale.
CREATE TEMP TABLE gen_lines ON COMMIT DROP AS
SELECT x.n,
       x.line_no,
       i.item_id,
       x.qty,
       p.tier,
       p.unit_price,
       ROUND(p.unit_price * x.qty * (100 - i.discount_percent) / 100, 2) AS line_total,
       i.discount_percent,
       i.warranty_days
FROM (
    SELECT n, line_no, item_rn,
           CASE
               WHEN r < 0.75 THEN 1 + FLOOR(random() * 3)::INT     -- 1 to 3
               WHEN r < 0.95 THEN 4 + FLOOR(random() * 6)::INT     -- 4 to 9
               ELSE 10 + FLOOR(random() * 21)::INT                 -- 10 to 30
           END AS qty
    FROM (
        SELECT s.n, l.line_no,
               1 + (s.first_item + (l.line_no - 1) * 37) % (SELECT COUNT(*) FROM gen_items) AS item_rn,
               random() AS r
        FROM gen_sales s
        CROSS JOIN LATERAL generate_series(1, s.line_count) AS l(line_no)
    ) AS picked
) AS x
JOIN gen_items i ON i.rn = x.item_rn
CROSS JOIN LATERAL (
    -- same rule as checkout.php: wholesale only if the quantity is enough AND it is cheaper
    SELECT CASE WHEN x.qty >= i.ws_min AND i.wholesale_price < i.retail_price
                THEN 'Wholesale' ELSE 'Retail' END AS tier,
           CASE WHEN x.qty >= i.ws_min AND i.wholesale_price < i.retail_price
                THEN i.wholesale_price ELSE i.retail_price END AS unit_price
) AS p;

-- 5. Save the receipts (totals are added up from their lines; prices include 12% VAT)
INSERT INTO sales (receipt_no, register_no, processed_by, subtotal, discount_amount, vat_amount,
                   total_amount, payment_method, amount_received, change_amount, payment_ref, created_at)
SELECT s.receipt_no::TEXT,
       'GENERATED',
       e.employee_id,
       t.subtotal,
       t.subtotal - t.total,
       ROUND(t.total - t.total / 1.12, 2),
       t.total,
       CASE WHEN s.is_cash THEN 'Cash' ELSE 'E-wallet' END,
       CASE WHEN s.is_cash THEN CEIL(t.total / 100) * 100 ELSE t.total END,
       CASE WHEN s.is_cash THEN CEIL(t.total / 100) * 100 - t.total ELSE 0 END,
       CASE WHEN s.is_cash THEN NULL ELSE LPAD(s.n::TEXT, 13, '0') END,
       s.sold_at
FROM gen_sales s
JOIN gen_staff e ON e.rn = s.staff_rn
JOIN (SELECT n, SUM(unit_price * qty) AS subtotal, SUM(line_total) AS total
      FROM gen_lines
      GROUP BY n) AS t ON t.n = s.n
ORDER BY s.n;

-- 6. Save the sold lines. Stock must not go down for past sales, so the trigger is paused.
ALTER TABLE sale_items DISABLE TRIGGER trg_deduct_stock_on_sale;

INSERT INTO sale_items (sale_id, item_id, price_tier, quantity, unit_price, line_total, discount_percent,
                        purchase_date, warranty_start_date, warranty_duration_days, warranty_end)
SELECT sa.sale_id, l.item_id, l.tier, l.qty, l.unit_price, l.line_total, l.discount_percent,
       (s.sold_at AT TIME ZONE 'Asia/Manila')::DATE,
       (s.sold_at AT TIME ZONE 'Asia/Manila')::DATE,
       l.warranty_days,
       s.sold_at + l.warranty_days * INTERVAL '1 day'
FROM gen_lines l
JOIN gen_sales s ON s.n = l.n
JOIN sales sa ON sa.receipt_no = s.receipt_no::TEXT
ORDER BY l.n, l.line_no;

ALTER TABLE sale_items ENABLE TRIGGER trg_deduct_stock_on_sale;

COMMIT;

-- Update stock levels based on generated sales
WITH sold AS (
    SELECT si.item_id, SUM(si.quantity)::INT AS qty
    FROM sale_items si
    JOIN sales s ON s.sale_id = si.sale_id
    WHERE s.register_no = 'GENERATED'
    GROUP BY si.item_id
),
stock_plan AS (
    SELECT i.item_id, i.stock_qty AS old_qty, sold.qty AS sold_qty,
           (ROW_NUMBER() OVER (ORDER BY random()) + 2)::INT AS left_qty
    FROM items i
    JOIN sold ON sold.item_id = i.item_id
    WHERE i.is_deleted = FALSE
      AND NOT EXISTS (SELECT 1 FROM stock_movements WHERE notes LIKE 'Generated history%')
),
changed AS (
    UPDATE items i
    SET stock_qty = p.left_qty, updated_at = NOW()
    FROM stock_plan p
    WHERE i.item_id = p.item_id
)
INSERT INTO stock_movements (item_id, employee_id, movement_type, qty_change, stock_before, stock_after, notes)
SELECT item_id, 'EMP-001', 'Restock', left_qty + sold_qty - old_qty, old_qty, left_qty + sold_qty,
       'Generated history: total restocked'
FROM stock_plan
UNION ALL
SELECT item_id, 'EMP-001', 'Sale', -sold_qty, left_qty + sold_qty, left_qty,
       'Generated history: total sold'
FROM stock_plan;

-- 7. Refresh the database statistics, then show the result
ANALYZE sales;
ANALYZE sale_items;

SELECT (SELECT COUNT(*) FROM sales      WHERE register_no = 'GENERATED') AS receipts,
       (SELECT COUNT(*) FROM sale_items si JOIN sales s ON s.sale_id = si.sale_id
         WHERE s.register_no = 'GENERATED')                              AS sold_lines,
       (SELECT MIN(created_at) FROM sales WHERE register_no = 'GENERATED') AS first_sale,
       (SELECT MAX(created_at) FROM sales WHERE register_no = 'GENERATED') AS last_sale;