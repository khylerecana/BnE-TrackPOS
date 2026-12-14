# BnE TrackPOS

Frontend: `index.html`, `style.css`, `js/` (api.js talks to PHP, app.js runs the screens), `static/` (logos)
Backend: PHP 8 + PostgreSQL, in `api/`
Database files: `database/`  ·  Helper: `tools/create_admin.php`

## 1. Set up the database (one time)
You need PostgreSQL 13+ and PHP 8+ with the `pdo_pgsql` extension (`php -m | grep pdo_pgsql`).

```
psql -U postgres -c "CREATE DATABASE bne_db;"
psql -U postgres -d bne_db -f database/BnE_db_queries.sql
psql -U postgres -d bne_db -f database/BnE_db_migration.sql
psql -1 -U postgres -d bne_db -f database/BnE_db_procedures.sql
```
Run these files in this order. The migration adds the extra columns the screens need,
updates price constraints and removes the replaced legacy price columns. Install the procedures
after the migration and before starting the app; the PHP API uses them for all application writes.
To enforce procedure-only writes with PostgreSQL permissions, install
`database/BnE_db_access_control.sql` after the procedures and connect with a non-superuser role;
the default `postgres` account bypasses table permission restrictions.

## 2. Create the first admin and run the app
Open a terminal in this folder:

```
export DB_NAME=bne_db DB_USER=postgres DB_PASS=yourpassword DB_HOST=127.0.0.1
php tools/create_admin.php "Your Name" "pass1234"
php -S localhost:8000
```
(On Windows PowerShell write each variable like `$env:DB_NAME="bne_db"`.)
Set `DB_PASS` to the password created for the PostgreSQL `postgres` account; an empty
password will not work with the default `scram-sha-256` authentication configuration.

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
* Held POS orders are saved in the browser (localStorage).

## Putting it online
* Easiest: put the whole folder on one PHP host so the website and `/api` share one address.
* Set the database settings as environment variables: `DB_HOST DB_PORT DB_NAME DB_USER DB_PASS`
  (and `DB_SSLMODE=require` for hosted databases such as Neon or Supabase).
* Use HTTPS. The receipt QR code opens `https://your-site/index.html?token=...` on the customer's phone.
* Do NOT make `database/` and `tools/` public.
* GitHub Pages cannot run PHP. If the page is there, set `API_BASE` in `js/api.js` to your PHP server and set
  `ALLOWED_ORIGIN=https://your-name.github.io` on the PHP server. Login cookies are less reliable across two sites.
