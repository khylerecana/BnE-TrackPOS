INSERT INTO items (
    sku,
    item_name,
    price_tier,
    retail_price,
    wholesale_price,
    discount_percent,
    stock_qty,
    low_stock_threshold,
    warranty_days
) VALUES
    --ELECTRIC FAN BLADES (14 products)
    ('UBSF-01',       'Universal Blade Stand Fan - 18"',    'Both',   120.00,   100.00, 0.00, 50, 10,    0),
    ('UBSF-02',       'Universal Blade Stand Fan - 16"',    'Both',   100.00,    80.00, 0.00, 50, 10,    0),
    ('UBSF-03',       'Universal Blade Stand Fan - 14"',    'Both',   100.00,    80.00, 0.00, 50, 10,    0),
    ('UBSF-04',       'Universal Blade Stand Fan - 12"',    'Both',   100.00,    80.00, 0.00, 50, 10,    0),
    ('ABO-16-PF620',  'Asahi Blade Original - 16" (PF 620)',     'Both',   200.00,   150.00, 0.00, 50, 10,    7),
    ('ABO-16-RB6004', 'Asahi Blade Original - 16" (RB 6004)',    'Both',   200.00,   150.00, 0.00, 50, 10,    7),
    ('ABO-16-CF644',  'Asahi Blade Original - 16" (CF 644)',     'Both',   200.00,   150.00, 0.00, 50, 10,    7),
    ('ABO-18-PG8083', 'Asahi Blade Original - 18" (PG-8083)',    'Both',   300.00,   250.00, 0.00, 50, 10,    7),
    ('ABO-18-PF810',  'Asahi Blade Original - 18" (PF-810)',     'Both',   300.00,   250.00, 0.00, 50, 10,    7),
    ('ABO-20-PF2010', 'Asahi Blade Original - 20" (PF 2010)',    'Both',   350.00,   300.00, 0.00, 50, 10,    7),
    ('EFB-06',        'Exhaust Fan Blade - 6"',                  'Both',   250.00,   230.00, 0.00, 50, 10,    0),
    ('EFB-08',        'Exhaust Fan Blade - 8"',                  'Both',   250.00,   230.00, 0.00, 50, 10,    0),
    ('EFB-10',        'Exhaust Fan Blade - 10"',                 'Both',   250.00,   230.00, 0.00, 50, 10,    0),
    ('EFB-12',        'Exhaust Fan Blade - 12"',                 'Both',   250.00,   230.00, 0.00, 50, 10,    0),

    --ELECTRIC FAN OTHER PARTS (23 products)
    ('MOT-UNI-01',    'Universal Motor',                         'Both',   300.00,   280.00, 0.00, 50, 10,    0),
    ('MOT-IND-01',    'Industrial Motor',                        'Both',   750.00,   730.00, 0.00, 50, 10,    3),
    ('GRD-LCK-01',    'Universal Guard Lock',                    'Both',    20.00,    10.00, 0.00, 50, 10,    0),
    ('FAN-CAP-01',    'Fan Cap',                                 'Both',    20.00,    10.00, 0.00, 50, 10,    0),
    ('OSC-KNB-01',    'Oscillation Knob',                        'Both',    20.00,    10.00, 0.00, 50, 10,    0),
    ('BSH-STD-01',    'Bushing',                                 'Both',    10.00,     5.00, 0.00, 50, 10,    0),
    ('SHF-STD-01',    'Shafting',                                'Both',    40.00,    30.00, 0.00, 50, 10,    0),
    ('CAP-15UF',      'Capacitor 1.5 UF(450V)',                  'Both',    40.00,    30.00, 0.00, 50, 10,    7),
    ('CAP-20UF',      'Capacitor 2.0 UF(400V)',                  'Both',    40.00,    30.00, 0.00, 50, 10,    7),
    ('CAP-25UF',      'Capacitor 2.5 UF(400V)',                  'Both',    75.00,    50.00, 0.00, 50, 10,    7),
    ('CAP-30UF',      'Capacitor 3.0 UF(250V)',                  'Both',    75.00,    50.00, 0.00, 50, 10,    7),
    ('FUS-2A-250V',   'Universal Fuse (2A-250V)',                'Both',    20.00,    15.00, 0.00, 50, 10,    3),
    ('SWB-STD-01',    'Standard Switch Box',                     'Both',   250.00,   200.00, 0.00, 50, 10,    0),
    ('SB-ROYCLA',     'Hanabishi Switch Box (SB-ROYCLA)',        'Both',   250.00,   200.00, 0.00, 50, 10,    0),
    ('FC-PF620',      'Asahi Front Cover (PF-620)',              'Both',   120.00,    80.00, 0.00, 50, 10,    0),
    ('FC-PF840',      'Asahi Front Cover (PF-840)',              'Both',   120.00,    80.00, 0.00, 50, 10,    0),
    ('FC-STD-01',     'Standard Front Cover',                    'Both',   120.00,    80.00, 0.00, 50, 10,    0),
    ('GB-STD-01',     'Standard Gear Box',                       'Both',   120.00,    80.00, 0.00, 50, 10,    3),
    ('GB-NIK-01',     'Nikon Gear Box',                          'Both',   120.00,    80.00, 0.00, 50, 10,    3),
    ('GB-HAN-01',     'Hanabishi Gear Box',                      'Both',   120.00,    80.00, 0.00, 50, 10,    3),
    ('BC-STD-01',     'Standard Back Cover',                     'Both',   120.00,    80.00, 0.00, 50, 10,    0),
    ('BC-PF620',      'Asahi Back Cover (PF-620)',               'Both',   150.00,   100.00, 0.00, 50, 10,    0),
    ('BC-PF840',      'Asahi Back Cover (PF-840)',               'Both',   150.00,   100.00, 0.00, 50, 10,    0),

    --WASHING MACHINE (29 products)
    ('WM-COP-01',     'Wash Motor Copper',                       'Both',   900.00,   900.00, 0.00, 50, 10,    7),
    ('SM-COP-01',     'Spin Motor Copper',                       'Both',   800.00,   800.00, 0.00, 50, 10,    7),
    ('GC-PAN-11T',    'Panasonic Gear Case (11T)',               'Both',   280.00,   280.00, 0.00, 50, 10,    0),
    ('GCA-LG-11T',    'LG Gear Case (GCA LG 11T)',               'Both',   280.00,   280.00, 0.00, 50, 10,    0),
    ('GCA-SHP11T',    'Sharp 11-teeth (GCA-SHP11T)',             'Both',   280.00,   250.00, 0.00, 50, 10,    0),
    ('GCA-SHP10T',    'Sharp 10-teeth (GCA-SHP10T)',             'Both',   280.00,   250.00, 0.00, 50, 10,    0),
    ('GCA-CAM11T',    'Camel 11-teeth (GCA-CAM11T)',             'Both',   280.00,   250.00, 0.00, 50, 10,    0),
    ('GCA-CAM11TAF',  'Camel 11-teeth (GCA-CAM11TAF)',           'Both',   280.00,   250.00, 0.00, 50, 10,    0),
    ('GCA-CAM10T',    'Camel 10-teeth (GCA-CAM10T)',             'Both',   280.00,   250.00, 0.00, 50, 10,    0),
    ('GCA-CAM10TF',   'Camel 10-teeth (GCA-CAM10TF)',            'Both',   280.00,   250.00, 0.00, 50, 10,    0),
    ('CAP-4UF',       'Capacitor 4-uf',                          'Both',   180.00,   150.00, 0.00, 50, 10,   14),
    ('CAP-5UF',       'Capacitor 5-uf',                          'Both',   180.00,   150.00, 0.00, 50, 10,   14),
    ('CAP-6UF',       'Capacitor 6-uf',                          'Both',   200.00,   180.00, 0.00, 50, 10,   14),
    ('CAP-7UF',       'Capacitor 7-uf',                          'Both',   200.00,   180.00, 0.00, 50, 10,   14),
    ('CAP-8UF',       'Capacitor 8-uf',                          'Both',   200.00,   180.00, 0.00, 50, 10,   14),
    ('CAP-9UF',       'Capacitor 9-uf',                          'Both',   200.00,   180.00, 0.00, 50, 10,   14),
    ('CAP-10UF',      'Capacitor 10-uf',                         'Both',   200.00,   180.00, 0.00, 50, 10,   14),
    ('WM-ALY-01',     'Wash Motor Alloy',                        'Both',   800.00,   700.00, 0.00, 50, 10,   30),
    ('SM-ALY-01',     'Spin Motor Alloy',                        'Both',   700.00,   600.00, 0.00, 50, 10,   30),
    ('BW-SHP-JN06A9', 'Sharp Board Wash (ES-JN06A9)',            'Both',  2000.00,  1800.00, 0.00, 50, 10,  365),
    ('BW-SHP-JN07A9', 'Sharp Board Wash (ES-JN07A9)',          'Both',  2000.00,  1800.00, 0.00, 50, 10,  365),
    ('BW-SHP-FA650P', 'Sharp Board Wash (ES-FA / ES-PG series (ES-FA650P))',          'Both',  2000.00,  1800.00, 0.00, 50, 10,  365),
    ('BW-PAN-F65S7',  'Panasonic Board Wash (NA-F65S7)',         'Both',  2000.00,  1800.00, 0.00, 50, 10,  365),
    ('BW-PAN-F70B3',  'Panasonic Board Wash (NA-F70B3)',         'Both',  2000.00,  1800.00, 0.00, 50, 10,  365),
    ('BW-PAN-F70S',   'Panasonic Board Wash (NA-F70S10 board code ETS-510)',          'Both',  2000.00,  1800.00, 0.00, 50, 10,  365),
    ('BW-LG-36858802','LG Board Wash (EBR36858802)',             'Both',  2000.00,  1800.00, 0.00, 50, 10,  365),
    ('BW-LG-2',       'LG Board Wash (LG 2 / LG 6)',                    'Both',  2000.00,  1800.00, 0.00, 50, 10,  365),
    ('BW-WHP-LFP580', 'Whirlpool Board Wash (LFP580GR / LFG580R)','Both', 3500.00, 3200.00, 0.00, 50, 10,  365),
    ('BW-WHP-XQB70',  'Whirlpool Board Wash (XQB70/DB7056SN)',            'Both',  3500.00,  3200.00, 0.00, 50, 10,  365),

    --MICROPHONE (14 products)
    ('BAL-VA9000',       'Ballantines (Ballantines VA-9000)',          'Both',   500.00,   400.00, 0.00, 50, 10,  365),
    ('BAL-VA9000B',       'Ballantines (Ballantines VA-9000B)',          'Both',   500.00,   400.00, 0.00, 50, 10,  365),
    ('BOS-BS222',     'Bosca (Bosca BS-222)',                    'Both',   500.00,   500.00, 0.00, 50, 10,  365),
    ('BOS-BS777',   'Bosca (Bosca BS-777)',                  'Both',   500.00,   500.00, 0.00, 50, 10,  365),
    ('MIC-BS10DH',    'Lapel Microphone (Bosca BS-10DH)',        'Both',  1000.00,   900.00, 0.00, 50, 10,  365),
    ('LPL-WIR-01',    'Lapel Wires',                               'Both',  1500.00,  1500.00, 0.00, 50, 10,    0),
    ('WLS-SG800',     'Wireless Shure (SG-800)',                 'Both',  2500.00,  2500.00, 0.00, 50, 10,  365),
    ('WLS-SH200',     'Wireless Shure (SH-200)',                 'Both',  2500.00,  2500.00, 0.00, 50, 10,  365),
    ('WLS-UGX10II',   'Wireless Shure (UGX-10 II)',               'Both',  2500.00,  2500.00, 0.00, 50, 10,  365),
    ('WLS-DM300S',    'Wireless Shure OF (DM-300S)',             'Both',  1200.00,  1200.00, 0.00, 50, 10,  365),
    ('WLS-SH388',      'Wireless Shure OF (SH-388)',               'Both',  1200.00,  1200.00, 0.00, 50, 10,  365),
    ('WLS-JBL-30S',   'Wireless JBL (30S)',                      'Both',  1500.00,  1500.00, 0.00, 50, 10,  365),
    ('WLS-JBL-50S',   'Wireless JBL (50S)',                      'Both',  1500.00,  1500.00, 0.00, 50, 10,  365),
    ('WLS-JBL-200S',  'Wireless JBL (200S)',                     'Both',  1500.00,  1500.00, 0.00, 50, 10,  365),

    --SOLAR FLOOD LIGHTS (15 products)
    ('S01C-25W',      'S01C 25W (NL-40SMD-HP)',                  'Both',   700.00,   600.00, 0.00, 50, 10,  730),
    ('S01C-40W',      'S01C 40W (NL-61SMD-HP)',                  'Both',   850.00,   750.00, 0.00, 50, 10,  730),
    ('S01C-60W',      'S01C 60W (NL-97SMD-HP)',                  'Both',  1000.00,   900.00, 0.00, 50, 10,  730),
    ('S01C-100W',     'S01C 100W (NL-190SMD-HP)',                'Both',  1300.00,  1200.00, 0.00, 50, 10,  730),
    ('S01C-200W',     'S01C 200W (NL-378SMD-HP)',                'Both',  2200.00,   2000.00, 0.00, 50, 10,  730),
    ('S01C-300W',     'S01C 300W',                               'Both',  3000.00,  2700.00, 0.00, 50, 10,  730),
    ('KKSKY-40W',     'KKSky 40W',                               'Both',   700.00,   600.00, 0.00, 50, 10,  730),
    ('KKSKY-60W',     'KKSky 60W',                               'Both',   850.00,   750.00, 0.00, 50, 10,  730),
    ('KKSKY-100W',    'KKSky 100W',                              'Both',  1000.00,   900.00, 0.00, 50, 10,  730),
    ('KKSKY-200W',    'KKSky 200W',                              'Both',  1200.00,  1100.00, 0.00, 50, 10,  730),
    ('KKSKY-300W',    'KKSky 300W',                              'Both',  1400.00,  1300.00, 0.00, 50, 10,  730),
    ('KKSKY-400W',    'KKSky 400W',                              'Both',  1700.00,  1600.00, 0.00, 50, 10,  730),
    ('KKSKY-500W',    'KKSky 500W',                              'Both',  2000.00,  1900.00, 0.00, 50, 10,  730),
    ('KKSKY-800W',    'KKSky 800W',                              'Both',  2300.00,  2000.00, 0.00, 50, 10,  730),
    ('KKSKY-1000W',   'KKSky 1000W',                             'Both',  2600.00,  2500.00, 0.00, 50, 10,  730),

    --LiFePO4 Batteries (5 products)
    ('JSL-12V150AH',  'JSL - 12V 150Ah',                         'Both',  5500.00,  5000.00, 0.00, 50, 10,  365),
    ('BOS-128V50AH',  'Bosca - 12.8V 50Ah',                      'Both',  6500.00,  6000.00, 0.00, 50, 10,  365),
    ('BOS-128V100A',  'Bosca - 12.8V 100Ah',                     'Both', 12000.00, 10000.00, 0.00, 50, 10,  365),
    ('BOS-128V200A',  'Bosca - 12.8V 200Ah',                     'Both', 16000.00, 14000.00, 0.00, 50, 10,  365),
    ('JSL-12V100AH',  'JSL - 12V 100Ah',                         'Both',  4000.00,  3500.00, 0.00, 50, 10,  365),

    --STREET LIGHT (9 products)
    ('BJD-11300-300', 'Bosca 11300 - 300W (BJD-11300 - 300W)',   'Both',  1300.00,  1200.00, 0.00, 50, 10,  730),
    ('BJD-11400-400', 'Bosca 11400 - 400W (BJD-11400 - 400W)',   'Both',  1600.00,  1500.00, 0.00, 50, 10,  730),
    ('BJD-11500-500', 'Bosca 11500 - 500W (BJD-11500 - 500W)',   'Both',  2000.00,  1900.00, 0.00, 50, 10,  730),
    ('BJD-9300-300',  'Bosca 9300 - 300W (BJD-9300 - 300W)',     'Both',  1500.00,  1400.00, 0.00, 50, 10,  730),
    ('BJD-9400-400',  'Bosca 9400 - 400W (BJD-9400 - 400W)',     'Both',  1800.00,  1700.00, 0.00, 50, 10,  730),
    ('BJD-9500-500',  'Bosca 9500 - 500W (BJD-9500 - 500W)',     'Both',  2200.00,  2100.00, 0.00, 50, 10,  730),
    ('NSS-200W',      'NSS 200W (NSS-200W)',                     'Both',  2000.00,  1900.00, 0.00, 50, 10,  365),
    ('NSS-300W',      'NSS 300W (NSS-300W)',                     'Both',  2300.00,  2200.00, 0.00, 50, 10,  365),
    ('NSS-500W',      'NSS 500W (NSS-500W)',                     'Both',  2500.00,  2400.00, 0.00, 50, 10,  365),

    --POWER STATION (5 products)
    ('YTL-012LI-100', 'Yeelite 100W (YTLCN-012Li/100W)',         'Both',  3000.00,  2800.00, 0.00, 50, 10,  365),
    ('YTL-150W',      'Yeelite 150W',                            'Both',  3500.00,  3200.00, 0.00, 50, 10,  365),
    ('YTL-200W',      'Yeelite 200W',                            'Both',  5000.00,  4800.00, 0.00, 50, 10,  365),
    ('YTL-JD300ST',   'Yeelite 300W (JD-300ST)',                 'Both',  6000.00,  5800.00, 0.00, 50, 10,  365),
    ('YTL-500W',      'Yeelite 500W',                            'Both',  7000.00,  6800.00, 0.00, 50, 10,  365),

    --PANEL (4 products)
    ('BOS-120W',      'Bosca 120W',                              'Both',  2500.00,  2100.00, 0.00, 50, 10, 1825),
    ('BOS-200W',      'Bosca 200W',                              'Both',  3800.00,  3100.00, 0.00, 50, 10, 1825),
    ('BOS-300W',      'Bosca 300W',                              'Both',  4500.00,  4100.00, 0.00, 50, 10, 1825),
    ('BOS-450W',      'Bosca 450W',                              'Both',  6000.00,  5100.00, 0.00, 50, 10, 1825);

-- Random stock
-- (118 items = 3 to 120 pieces)
-- 10 below ay low stock na
UPDATE items i
SET stock_qty = r.n + 2
FROM (SELECT item_id, ROW_NUMBER() OVER (ORDER BY random()) AS n
      FROM items WHERE is_deleted = FALSE) r
WHERE i.item_id = r.item_id;

-- Random discount
-- 10 items ay may 10% discount
UPDATE items SET discount_percent = 0 WHERE is_deleted = FALSE;

UPDATE items SET discount_percent = 10
WHERE item_id IN (SELECT item_id FROM items
                  WHERE is_deleted = FALSE
                  ORDER BY random()
                  LIMIT 10);