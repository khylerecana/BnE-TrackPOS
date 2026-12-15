<h1 align="center">BnE TrackPOS</h1>

<p align="center">
  A smart inventory management and point-of-sale system for BNE General Merchandise.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/PostgreSQL-13%2B-336791?logo=postgresql&logoColor=white" alt="PostgreSQL 13+">
  <img src="https://img.shields.io/badge/PHP-8%2B-777BB4?logo=php&logoColor=white" alt="PHP 8+">
  <img src="https://img.shields.io/badge/License-Apache%202.0-blue" alt="Apache 2.0">
</p>

---
## About
BNE General Merchandise ran on handwritten logbooks and paper receipts, so stock counts, prices, warranties and returns were hard to track. BnE TrackPOS replaces them with one web system that runs in a browser (no scanners or printers needed) and keeps every sale, stock change and staff action in a PostgreSQL database.

**Users:** Admin (owner) and Cashier (staff).

## Features

| Module | What it does |
|---|---|
| **Login** | Employee ID and password sign-in, Admin / Cashier roles, failed logins are audited |
| **Inventory** | Add, edit and delete items with photo, retail and wholesale price, discount, warranty and stock; stock counts; low-stock alerts. Cashiers have read-only access |
| **POS** | Cart, automatic retail or wholesale price, Cash or GCash payment, automatic stock deduction, hold / recall / void, QR-code receipt |
| **Transactions** | Searchable and paged sales history, warranty countdown, staff-checked returns |
| **Dashboard** | Income today and this month, sales history chart, average sale, performance, seasonal demand, dead stock with clearance discount |
| **Employee and Profile** | Admin manages accounts; every login and logout is recorded and labelled Early, On time, Late or O.T. |
| **Audit** | Read-only log of item, employee and transaction changes, including failed attempts (Admin only) |
| **Customer receipt** | The QR code opens a mobile receipt page with warranty details and PNG / PDF download |

## Project Structure
```
index.html, style.css     Screens and styles
js/api.js                 Calls to the PHP backend
js/app.js                 Screen logic
static/                   Logos
api/                      PHP 8 backend (auth, items, sales, transactions, employees, reports, audit, config)
database/                 SQL files (see Setup)
tools/create_admin.php    Optional command-line admin creator
```

## Database Administration Requirements

| # | Requirement | Status |
|---|---|---|
| 1 | Use of `generate_series()` | Done |
| 2 | Query optimization (indexes) | Done |
| 3 | Functions for data retrieval | (to be updated) |
| 4 | Stored procedures for Create / Update / Delete | Done |
| 5 | Role-based access control (`CREATE ROLE`, `GRANT`, `REVOKE`) | Done |
| 6 | Triggers | (to be updated) |
| 7 | High availability (streaming replication) | (to be updated) |

### 1. `generate_series()` · `BnE_db_generate.sql`
- Generates **500,000 receipts and 1,000,000 sold lines** with realistic prices, quantities, warranty dates and payment details, linked to existing items and employees.
- Records are marked `register_no = 'GENERATED'` and spread over about 2 years.
- Stock is rebuilt afterwards with matching `stock_movements`.

### 2. Query optimization · `BnE_db_index.sql`
- Adds a `search_text` column on `sale_items` with a **pg_trgm GIN index** for partial-word search.
- B-tree indexes on `sales(created_at)`, `sales(processed_by, created_at DESC)`, `sales(CAST(receipt_no AS INTEGER))`, `sale_items(sale_id)`, `sale_items(item_id, purchase_date DESC)` and `item_returns(sale_item_id)`.
- Includes `EXPLAIN (ANALYZE, BUFFERS)` benchmarks (B1–B6 before, A1–A6 after) on the 1,000,000 lines.
- The transaction list reads late pages from the oldest end, so deep pages stay fast.

### 3. Functions for data retrieval
(to be updated)

### 4. Stored procedures · `BnE_db_procedures.sql`
- All application writes go through `sp_*` procedures: items, stock, discounts, employees, sessions, sales, returns and audit.
- Each is `SECURITY DEFINER` with a fixed `search_path`.
- Procedures validate their input, raise errors with proper codes, and use advisory locks and `FOR UPDATE` to prevent duplicate names and overselling.
- `sp_create_sale` re-checks every price, discount, total and payment value on the database side and creates the receipt number.

### 5. Role-based access control · `BnE_db_access_control.sql`
- Two roles, `bne_admin` and `bne_cashier`, both `NOLOGIN`. Default `PUBLIC` access is revoked.
- Neither role has `DELETE`. Both only `SELECT` tables; changes happen through procedures.
- Cashiers cannot read `password_hash`, audit logs or stock movements, and can only run the sale, return, session and audit procedures.
- Admins can run every `sp_*` procedure.
- Includes test statements that show each allowed and denied action.

### 6. Triggers
(to be updated)

### 7. High availability
(to be updated)

## Setup

**Requirements:** PostgreSQL 13+, PHP 8+ with `pdo_pgsql` (`php -m | grep pdo_pgsql`).

### 1. Database
Run the files **in this order**:

```bash
psql -U postgres -c "CREATE DATABASE bne_db;"
psql -U postgres -d bne_db -f database/BnE_db_queries.sql
psql -U postgres -d bne_db -f database/BnE_db_migration.sql
psql -U postgres -d bne_db -f database/BnE_db_insert_items.sql
psql -v ON_ERROR_STOP=1 -U postgres -d bne_db -f database/BnE_db_product_images.sql  # optional product photos
psql -1 -U postgres -d bne_db -f database/BnE_db_procedures.sql
psql -U postgres -d bne_db -f database/BnE_db_generate.sql      # optional: 1,000,000 test lines
```

`BnE_db_product_images.sql` embeds the product photos in the database. Run it after
the item seed file; it can be rerun to restore the same photos. Two catalog items
without an unambiguous matching image are left unchanged.

Then, in **pgAdmin**, run these one part at a time (highlight the part, press F5). Do not run the whole file at once:

1. `BnE_db_index.sql`: PART 3 and PART 4 (the benchmark parts are optional).
2. `BnE_db_access_control.sql`: PART 0 to PART 4 together. PART 5 and 6 are tests, run one statement at a time.

### 2. Run the app

```bash
psql -1 -U postgres -d bne_db -f database/BnE_db_functions.sql
psql    -U postgres -d bne_db -f database/BnE_db_triggers.sql
```
Run these files in this order. The migration adds the extra columns the screens need,
updates price constraints and removes the replaced legacy price columns. Install the procedures
after the migration and before starting the app; the PHP API uses them for all application writes.
`BnE_db_functions.sql` adds the stored functions for lookups, searches, calculations and reports
(`fn_list_items`, `fn_search_transactions`, `fn_dashboard_summary`, `fn_report_*` ...). The Dashboard,
the public receipt page and the new admin reports (`api/reports/index.php?report=...`) call them.
`BnE_db_triggers.sql` adds the triggers (row audit trail, validation, automatic VAT / change / warranty end,
low-stock alerts, transaction monitoring) and ends with three self-testing blocks that roll back, so nothing is saved;
read their NOTICE messages. If you load the items after it, run its last part again.
To enforce procedure-only writes with PostgreSQL permissions, install
`database/BnE_db_access_control.sql` after the procedures and connect with a non-superuser role;
the default `postgres` account bypasses table permission restrictions.

## 2. Create the first admin and run the app
Open a terminal in this folder:

```
export DB_NAME=bne_db DB_USER=postgres DB_PASS=yourpassword DB_HOST=127.0.0.1
php -S localhost:8000
```

On Windows PowerShell, write each variable like `$env:DB_NAME="bne_db"`. `DB_PASS` must not be empty.
The full safety backup uses `pg_dump`. Standard PostgreSQL installations under `Program Files\PostgreSQL` are detected automatically; for a custom install location, set `$env:PG_DUMP_PATH` to the full path of `pg_dump.exe`.

Open http://localhost:8000, choose **Admin** or **Cashier**, and log in.

| Account | Password |
|---|---|
| `EMP-001` (Admin) | `admin001` |
| `EMP-002`, `EMP-003`, `EMP-004` (Cashiers) | `cash0002`, `cash0003`, `cash0004` |

**Change these passwords before going online.** Every password is exactly 8 characters. To add another admin from the terminal (the limit is 2 admins):

```bash
php tools/create_admin.php "Full Name" "pass1234"
```

## Business Rules

**Pricing**
- Prices include 12% VAT. The server computes all prices, discounts, VAT and change.
- Wholesale price applies when the quantity reaches the item's wholesale minimum and is cheaper. The item discount is taken off after that.
- Item category is Retail, Wholesale or Both. The All / Retail / Wholesale controls only change which price is shown; they do not filter.
- Payment is Cash or GCash (GCash needs a reference number, stored as `E-wallet`).

**Stock**
- Low stock is 10 pieces or fewer. Dead stock is in stock but unsold for 3 months.
- A sale cannot exceed available stock. Every stock change is saved in `stock_movements`.
- Deleting an item hides it, so past sales keep their records.

**Warranty and returns**
- Warranty is saved in days (365 = 1 year, 30 = 1 month, 7 = 1 week) and starts on the purchase date.
- A return is accepted only while the warranty is active, after a staff check (pass or fail), once per sold line.
- Approved returns are not counted as sales. Restocking is optional.

**Accounts and sessions**
- Employee IDs (`EMP-001`...) are generated and never reused. At most 2 admins. Names, phone numbers, item names and Model numbers must be unique.
- Login before 8:00 AM is Early, exactly 8:00 AM is On time, after 8:00 AM is Late. Logout after 5:00 PM is O.T.
- Held POS orders are saved in the browser (`localStorage`).
Open http://localhost:8000 → Start → Admin tab → log in with the ID the tool printed (EMP-001)
and your password. **Every password is exactly 8 characters.**
Add cashiers on the Employee page (Admin only).

## Rules built into the app
* Prices include 12% VAT. The server works out every price, discount, VAT and change (the browser cannot change them).
* Every product has a retail and wholesale price. POS uses the wholesale price when the quantity reaches the item's minimum; the item discount is taken off after that.
* The All / Retail / Wholesale controls on POS, Inventory and Transaction show both prices or the selected price for every listed product; they do not filter products or transactions.
* Warranty is saved in DAYS only (`items.warranty_days`, `sale_items.warranty_duration_days`). The screens show it in easy words:
  365 = 1 year, 150 = 5 months, 30 = 1 month, 7 = 1 week, 3 = 3 days (1 year = 365 days, 1 month = 30 days, 1 week = 7 days;
  any other number stays in days, for example 100 = 100 days).
* An item's category can be Retail, Wholesale or Both.
* Low stock = 10 pieces or fewer. Dead stock = in stock but not sold for 3 months.
* Returns are allowed only while the warranty is active, after a staff check (pass or fail).
  Returned sales are not counted as sales.
* At most 2 admins. Employee names, contact numbers, item names and Model numbers must be unique.
* Everything important is saved in the Audit page, including failed logins.
* The database itself also checks every sale (totals, VAT, cash change), blocks hard deletes of sales, items and
  employees, keeps a row-level audit trail (`db_audit_trail`), and raises low-stock and unusual-transaction alerts
  (`stock_alerts`, `transaction_alerts`).
* Held POS orders are saved in the browser (localStorage).

## Deployment and Security

- Put the whole folder on one PHP host so the site and `/api` share an address, and use **HTTPS** (the receipt QR opens `https://your-site/index.html?token=...`).
- Set `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER`, `DB_PASS` (and `DB_SSLMODE=require` for hosted databases such as Neon or Supabase).
- Do **not** make `database/` and `tools/` public.
- The `postgres` superuser bypasses table permissions. To enforce the roles, connect with a non-superuser role.
- GitHub Pages cannot run PHP. If the page is hosted there, set `API_BASE` in `js/api.js` to your PHP server and `ALLOWED_ORIGIN=https://your-name.github.io` on that server.
- Audit logs cannot be edited or deleted, and failed logins are recorded without the typed password.

## Documentation

- **BnE-TrackPOS Documents:** https://docs.google.com/document/d/1Su1eP7W294rAA-SWE_iDm-BM0zuF7uW4TyzP1CZ8kBw/edit?usp=sharing

## License

Licensed under the [Apache License 2.0](LICENSE).
