/* =====================================================================
   BnE_db_backup.sql
   Database setup for the "Download backup" button (pg_dump, custom format)

   WHAT IT DOES
     - Creates a read-only login role  bne_backup  (used only by pg_dump)
     - Lets that role connect and read every table and sequence
     - Lets the Audit log accept the module name "Backup"
     - Checks that everything works

   HOW TO RUN IT (pgAdmin, connected to bne_db as postgres)
     1. In PART 1, change the password on the line marked  <-- CHANGE THIS
        (at least 12 characters). Remember it: it goes in BACKUP_DB_PASS.
     2. Highlight PART 1 to PART 4 together, then press F5.
        It is safe to run again: nothing is duplicated.
     3. PART 5: highlight ONE test at a time, then F5.
        "permission denied" is the expected result where noted.
     4. If a test leaves an error state, run:  ROLLBACK; RESET ROLE;
   Do NOT run the whole file at once (PART 5 and PART 6 are separate).
   ===================================================================== */


-- =====================================================================
-- PART 1: The backup role (login, read-only, cannot change anything)
-- =====================================================================
DO $$
DECLARE
    v_password TEXT := 'Bne-Backup-2026!x';          -- <-- CHANGE THIS
BEGIN
    IF v_password = 'CHANGE_THIS_PASSWORD' OR length(v_password) < 12 THEN
        RAISE EXCEPTION 'Edit v_password first (at least 12 characters), then run PART 1 again.';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'bne_backup') THEN
        EXECUTE format(
            'CREATE ROLE bne_backup LOGIN PASSWORD %L
             NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION CONNECTION LIMIT 2', v_password);
    ELSE
        -- already exists: only refresh the password and the safe settings
        EXECUTE format(
            'ALTER ROLE bne_backup LOGIN PASSWORD %L
             NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION CONNECTION LIMIT 2', v_password);
    END IF;
END $$;

-- Every session of this role is read-only, even if someone tries to write
ALTER ROLE bne_backup SET default_transaction_read_only = on;


-- =====================================================================
-- PART 2: Access (connect + read everything pg_dump needs)
-- =====================================================================
DO $$
BEGIN
    -- BnE_db_access_control.sql removed CONNECT from PUBLIC, so it is granted here
    EXECUTE format('GRANT CONNECT ON DATABASE %I TO bne_backup', current_database());
    GRANT USAGE ON SCHEMA public TO bne_backup;

    IF current_setting('server_version_num')::INT >= 140000 THEN
        -- PostgreSQL 14 or newer: one built-in role reads all tables, views and sequences
        EXECUTE 'GRANT pg_read_all_data TO bne_backup';
    ELSE
        -- PostgreSQL 13 or older: grant SELECT on what exists now
        GRANT SELECT ON ALL TABLES IN SCHEMA public TO bne_backup;
        GRANT SELECT ON ALL SEQUENCES IN SCHEMA public TO bne_backup;
        RAISE NOTICE 'PostgreSQL % detected. If you add new tables later, run PART 2 again.',
                     current_setting('server_version');
    END IF;
END $$;


-- =====================================================================
-- PART 3: Audit log accepts the module "Backup"
-- (audit_logs.module_name only allowed Inventory, Employee, Transaction)
-- =====================================================================
DO $$
DECLARE
    c RECORD;
BEGIN
    -- remove the old module_name rule, whatever it is called
    FOR c IN
        SELECT conname
          FROM pg_constraint
         WHERE conrelid = 'public.audit_logs'::regclass
           AND contype = 'c'
           AND pg_get_constraintdef(oid) ILIKE '%module_name%'
    LOOP
        EXECUTE format('ALTER TABLE public.audit_logs DROP CONSTRAINT %I', c.conname);
    END LOOP;

    ALTER TABLE public.audit_logs
        ADD CONSTRAINT audit_logs_module_name_check
        CHECK (module_name IN ('Inventory', 'Employee', 'Transaction', 'Backup'));
END $$;


-- =====================================================================
-- PART 4: Proof (all of these should be as written in the comments)
-- =====================================================================
SELECT rolname,
       rolcanlogin  AS can_login,        -- true
       rolsuper     AS is_superuser,     -- false
       rolconnlimit AS connection_limit  -- 2
FROM pg_roles
WHERE rolname = 'bne_backup';

SELECT has_database_privilege('bne_backup', current_database(), 'CONNECT')   AS can_connect,          -- true
       has_table_privilege('bne_backup', 'public.sales', 'SELECT')           AS can_read_sales,       -- true
       has_table_privilege('bne_backup', 'public.employees', 'SELECT')       AS can_read_employees,   -- true
       has_sequence_privilege('bne_backup', 'public.employee_id_seq', 'SELECT') AS can_read_sequences, -- true
       has_table_privilege('bne_backup', 'public.sales', 'INSERT')           AS can_insert_sales,     -- false
       has_table_privilege('bne_backup', 'public.items', 'UPDATE')           AS can_update_items,     -- false
       has_table_privilege('bne_backup', 'public.sales', 'DELETE')           AS can_delete_sales;     -- false

SELECT conname, pg_get_constraintdef(oid) AS rule   -- must list 'Backup'
FROM pg_constraint
WHERE conrelid = 'public.audit_logs'::regclass AND conname = 'audit_logs_module_name_check';


-- =====================================================================
-- PART 5: Tests (one at a time)
-- =====================================================================

-- The backup role can read (works)
SET ROLE bne_backup; SELECT COUNT(*) AS receipts FROM sales;
SET ROLE bne_backup; SELECT COUNT(*) AS employees FROM employees;
SET ROLE bne_backup; SELECT COUNT(*) AS audit_rows FROM audit_logs;

-- The backup role cannot change anything (all denied)
SET ROLE bne_backup; UPDATE items SET stock_qty = stock_qty WHERE item_id = 1;       -- denied
SET ROLE bne_backup; INSERT INTO audit_logs (action_type, module_name, details)
                     VALUES ('Create', 'Backup', 'x');                                -- denied
SET ROLE bne_backup; DELETE FROM sales WHERE sale_id = 1;                             -- denied

RESET ROLE;

-- The Audit log accepts a "Backup" entry (rolled back, nothing is saved).
-- If this fails with "violates check constraint", or sp_write_audit rejects the
-- module, the procedure has its own check: send me its code from BnE_db_procedures.sql.
BEGIN;
CALL sp_write_audit('Create', 'Backup', 'Test backup entry', '', 'test.dump', 'Success', 'EMP-001');
SELECT audit_id, action_type, module_name, details
FROM audit_logs ORDER BY audit_id DESC LIMIT 1;                                       -- shows the test row
ROLLBACK;

RESET ROLE;


-- =====================================================================
-- PART 6: UNDO (only if you want to remove the feature; run it by itself)
-- Remove the "--" in front of each line you want to run.
-- =====================================================================
-- DROP OWNED BY bne_backup;
-- DROP ROLE bne_backup;
-- DELETE is blocked on audit_logs, so "Backup" rows stay; keep the wider rule then.
-- ALTER TABLE audit_logs DROP CONSTRAINT audit_logs_module_name_check;
-- ALTER TABLE audit_logs ADD CONSTRAINT audit_logs_module_name_check
--     CHECK (module_name IN ('Inventory', 'Employee', 'Transaction', 'Backup'));
