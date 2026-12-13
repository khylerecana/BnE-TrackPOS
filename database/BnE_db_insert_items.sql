INSERT INTO items (
    sku,
    item_name,
    price_tier,
    regular_price,
    retail_price,
    wholesale_price,
    bulk_price,
    discount_percent,
    stock_qty,
    low_stock_threshold,
    warranty_days
) VALUES
    -- Universal Blade Stand Fan rows (wholesale qty: 20)
    ('UBSF-01', 'Universal Blade Stand Fan (Var. 1)', 'Regular', 120.00, 120.00, 100.00, 100.00, 0.00, 0, 5, 0),
    ('UBSF-02', 'Universal Blade Stand Fan (Var. 2)', 'Regular', 100.00, 100.00,  80.00,  80.00, 0.00, 0, 5, 0),
    ('UBSF-03', 'Universal Blade Stand Fan (Var. 3)', 'Regular', 100.00, 100.00,  80.00,  80.00, 0.00, 0, 5, 0),
    ('UBSF-04', 'Universal Blade Stand Fan (Var. 4)', 'Regular', 100.00, 100.00,  80.00,  80.00, 0.00, 0, 5, 0),

    -- Asahi Blade Original rows (wholesale qty: 30, warranty: 7 days)
    ('ABO-16',  'Asahi Blade Original - 16" (PF 620, RB 6004, CF 644)', 'Regular', 200.00, 200.00, 150.00, 150.00, 0.00, 0, 5, 7),
    ('ABO-18',  'Asahi Blade Original - 18" (PG-8083, PF-810)',        'Regular', 300.00, 300.00, 250.00, 250.00, 0.00, 0, 5, 7),
    ('ABO-20',  'Asahi Blade Original - 20" (PF 2010)',               'Regular', 350.00, 350.00, 300.00, 300.00, 0.00, 0, 5, 7),

    -- Exhaust Fan Blade rows (wholesale qty: 20)
    ('EFB-06',  'Exhaust Fan Blade - 6"',  'Regular', 250.00, 250.00, 230.00, 230.00, 0.00, 0, 5, 0),
    ('EFB-08',  'Exhaust Fan Blade - 8"',  'Regular', 250.00, 250.00, 230.00, 230.00, 0.00, 0, 5, 0),
    ('EFB-10',  'Exhaust Fan Blade - 10"', 'Regular', 250.00, 250.00, 230.00, 230.00, 0.00, 0, 5, 0),
    ('EFB-12',  'Exhaust Fan Blade - 12"', 'Regular', 250.00, 250.00, 230.00, 230.00, 0.00, 0, 5, 0);