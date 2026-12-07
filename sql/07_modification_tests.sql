-- Class 8 modification: results on real data and constraint tests.
-- Run after 06_modification_migration.sql. Works on a database with generator data:
-- the test rows get their own tagged branch, team, employees and contracts.
-- Everything runs in one transaction ending with ROLLBACK, so the script can be
-- run again; each test prints NOTICE "OK: ..." or "FAIL: ...".

\set ON_ERROR_STOP on
SET search_path TO work_time, public;

\echo '=== 1. New constraints and triggers of the modification ==='
SELECT c.conrelid::regclass AS table_name, c.conname AS constraint_name,
       CASE c.contype WHEN 'c' THEN 'CHECK' WHEN 'f' THEN 'FOREIGN KEY'
                      WHEN 'x' THEN 'EXCLUDE' WHEN 't' THEN 'CONSTRAINT TRIGGER' END AS kind
FROM pg_constraint c
WHERE c.connamespace = 'work_time'::regnamespace
  AND (c.conname LIKE '%overtime%' OR c.conname LIKE '%availability%' OR c.contype = 't')
ORDER BY kind, table_name, constraint_name;

\echo '=== 2. Migrated data: declarations by contract type and source of the terms (F15) ==='
SELECT ct."name" AS contract_type,
       CASE WHEN an."annex_id" IS NULL THEN 'contract' ELSE 'annex' END AS terms_from,
       COUNT(*) AS declarations,
       COUNT(DISTINCT c."employee_id") AS employees,
       MIN(CASE WHEN an."annex_id" IS NULL THEN c."overtime_limit_hours"
                ELSE an."overtime_limit_hours" END) AS overtime_limit_hours
FROM "Availability" av
JOIN "Contract" c      ON c."contract_id" = av."contract_id"
JOIN "ContractType" ct ON ct."contract_type_id" = c."contract_type_id"
LEFT JOIN LATERAL (
    SELECT a.*
    FROM "Annex" a
    WHERE a."contract_id" = c."contract_id"
      AND a."effective_from" <= av."available_from"::date
    ORDER BY a."effective_from" DESC
    LIMIT 1
) an ON TRUE
GROUP BY ct."name", terms_from
ORDER BY ct."name", terms_from;

\echo '--- Declarations removed by the migration (kept in Audit) ---'
SELECT COUNT(*) AS audit_entries, MIN("operation_time") AS migrated_at
FROM "Audit"
WHERE "object_type" = 'Availability' AND "change_reason" LIKE 'Migracja zajęć 8%';

BEGIN;

\echo '=== 3. Test data: Anna has an employment contract with an annex and a mandate contract ==='
CREATE TEMP TABLE demo_ids (key TEXT PRIMARY KEY, id INTEGER NOT NULL) ON COMMIT DROP;

DO $$
DECLARE
    v_tag        TEXT := 'class8_test_' || txid_current()::TEXT;
    v_branch     INTEGER;
    v_department INTEGER;
    v_team       INTEGER;
    v_position   INTEGER;
    v_employment INTEGER;
    v_mandate    INTEGER;
    v_anna       INTEGER;
    v_jan        INTEGER;
    v_account    INTEGER;
    v_anna_uop   INTEGER;
    v_anna_uz    INTEGER;
    v_jan_uop    INTEGER;
    v_annex      INTEGER;
BEGIN
    INSERT INTO "Branch" ("name", "city", "address")
    VALUES (v_tag, 'Gdansk', 'ul. Testowa 1') RETURNING "branch_id" INTO v_branch;
    INSERT INTO "Department" ("branch_id", "name")
    VALUES (v_branch, v_tag) RETURNING "department_id" INTO v_department;
    INSERT INTO "Team" ("department_id", "name")
    VALUES (v_department, v_tag) RETURNING "team_id" INTO v_team;
    INSERT INTO "Position" ("name")
    VALUES (v_tag) RETURNING "position_id" INTO v_position;
    INSERT INTO "ContractType" ("name")
    VALUES ('Umowa o pracę ' || v_tag) RETURNING "contract_type_id" INTO v_employment;
    INSERT INTO "ContractType" ("name")
    VALUES ('Umowa zlecenie ' || v_tag) RETURNING "contract_type_id" INTO v_mandate;

    INSERT INTO "Employee" ("first_name", "last_name", "team_id")
    VALUES ('Anna', 'Testowa', v_team) RETURNING "employee_id" INTO v_anna;
    INSERT INTO "Employee" ("first_name", "last_name", "team_id")
    VALUES ('Jan', 'Testowy', v_team) RETURNING "employee_id" INTO v_jan;
    INSERT INTO "Account" ("employee_id", "login", "password_hash")
    VALUES (v_anna, v_tag, 'test_hash') RETURNING "account_id" INTO v_account;

    -- Anna: employment, 1/2 FTE, limit 150 h; annex from April: full time until 30 Sep.
    INSERT INTO "Contract" ("employee_id", "contract_type_id", "position_id", "conclusion_date",
                            "start_date", "end_date", "employment_fraction", "overtime_limit_hours")
    VALUES (v_anna, v_employment, v_position, '2025-12-15', '2026-01-01', '2026-12-31', 0.50, 150)
    RETURNING "contract_id" INTO v_anna_uop;
    -- Anna: mandate contract, no overtime, open-ended.
    INSERT INTO "Contract" ("employee_id", "contract_type_id", "position_id", "conclusion_date",
                            "start_date", "end_date", "employment_fraction", "overtime_limit_hours")
    VALUES (v_anna, v_mandate, v_position, '2025-12-15', '2026-01-01', NULL, 0.20, NULL)
    RETURNING "contract_id" INTO v_anna_uz;
    -- Jan: employment, full time, open-ended.
    INSERT INTO "Contract" ("employee_id", "contract_type_id", "position_id", "conclusion_date",
                            "start_date", "end_date", "employment_fraction", "overtime_limit_hours")
    VALUES (v_jan, v_employment, v_position, '2025-12-15', '2026-01-01', NULL, 1.00, 150)
    RETURNING "contract_id" INTO v_jan_uop;

    INSERT INTO "Annex" ("contract_id", "annex_number", "signed_date", "effective_from",
                         "position_id", "employment_fraction", "end_date", "overtime_limit_hours")
    VALUES (v_anna_uop, 1, '2026-03-20', '2026-04-01', v_position, 1.00, '2026-09-30', 150)
    RETURNING "annex_id" INTO v_annex;

    INSERT INTO "Availability" ("contract_id", "entered_by_account_id",
                                "available_from", "available_to", "available")
    VALUES (v_anna_uop, v_account, '2026-03-02 08:00', '2026-03-02 14:00', TRUE),
           (v_anna_uop, v_account, '2026-07-01 08:00', '2026-07-01 14:00', TRUE),
           (v_anna_uz,  v_account, '2026-04-04 08:00', '2026-04-04 14:00', TRUE),
           (v_jan_uop,  v_account, '2026-03-03 08:00', '2026-03-03 14:00', TRUE);

    INSERT INTO demo_ids VALUES
        ('position', v_position), ('account', v_account), ('annex', v_annex),
        ('anna_uop', v_anna_uop), ('anna_uz', v_anna_uz), ('jan_uop', v_jan_uop);
END $$;

-- Fire the deferred triggers for the test data now, so its errors are not
-- mistaken for a test result.
SET CONSTRAINTS ALL IMMEDIATE;
SET CONSTRAINTS ALL DEFERRED;

\echo '--- Test declarations with the employee and the terms in force on the declared day ---'
SELECT e."first_name" || ' ' || e."last_name" AS employee,
       CASE WHEN c."contract_id" = (SELECT id FROM demo_ids WHERE key = 'anna_uz')
            THEN 'mandate' ELSE 'employment' END AS contract,
       av."available_from", av."available_to", av."available",
       COALESCE('annex ' || an."annex_number", 'contract') AS terms_from,
       COALESCE(an."employment_fraction", c."employment_fraction") AS employment_fraction,
       CASE WHEN an."annex_id" IS NULL THEN c."overtime_limit_hours"
            ELSE an."overtime_limit_hours" END AS overtime_limit_hours
FROM "Availability" av
JOIN "Contract" c ON c."contract_id" = av."contract_id"
JOIN "Employee" e ON e."employee_id" = c."employee_id"
LEFT JOIN LATERAL (
    SELECT a.*
    FROM "Annex" a
    WHERE a."contract_id" = c."contract_id"
      AND a."effective_from" <= av."available_from"::date
    ORDER BY a."effective_from" DESC
    LIMIT 1
) an ON TRUE
WHERE c."contract_id" IN (SELECT id FROM demo_ids WHERE key IN ('anna_uop', 'anna_uz', 'jan_uop'))
ORDER BY employee, av."available_from";

\echo '=== 4. Constraint tests: expect NOTICE messages starting with OK ==='
-- Runs the statements in a subtransaction, checks deferred triggers, then undoes
-- the changes. expected_sqlstate NULL = the statements must be accepted; otherwise
-- they must fail with exactly that SQLSTATE, so a rejection for another reason
-- (e.g. a typo in the test) is reported as FAIL.
CREATE FUNCTION pg_temp.expect(label TEXT, statements TEXT[], expected_sqlstate TEXT,
                               check_immediately BOOLEAN DEFAULT TRUE)
RETURNS void
LANGUAGE plpgsql
AS $$
DECLARE
    v_statement TEXT;
    v_sqlstate  TEXT;
    v_error     TEXT;
BEGIN
    BEGIN
        IF check_immediately THEN
            SET CONSTRAINTS ALL IMMEDIATE;
        END IF;
        FOREACH v_statement IN ARRAY statements LOOP
            EXECUTE v_statement;
        END LOOP;
        SET CONSTRAINTS ALL IMMEDIATE;
        RAISE EXCEPTION USING ERRCODE = 'P0099', MESSAGE = 'undo test changes';
    EXCEPTION
        WHEN SQLSTATE 'P0099' THEN v_sqlstate := NULL;
        WHEN OTHERS THEN v_sqlstate := SQLSTATE; v_error := SQLERRM;
    END;
    SET CONSTRAINTS ALL DEFERRED;

    RAISE NOTICE '%: % -> %',
        CASE WHEN v_sqlstate IS NOT DISTINCT FROM expected_sqlstate THEN 'OK' ELSE 'FAIL' END,
        label,
        CASE WHEN v_sqlstate IS NULL THEN 'accepted'
             ELSE 'rejected [' || v_sqlstate || ']: ' || v_error END;
END;
$$;

DO $$
DECLARE
    v_position INTEGER := (SELECT id FROM demo_ids WHERE key = 'position');
    v_account  INTEGER := (SELECT id FROM demo_ids WHERE key = 'account');
    v_annex    INTEGER := (SELECT id FROM demo_ids WHERE key = 'annex');
    v_anna_uop INTEGER := (SELECT id FROM demo_ids WHERE key = 'anna_uop');
    v_anna_uz  INTEGER := (SELECT id FROM demo_ids WHERE key = 'anna_uz');
    v_jan_uop  INTEGER := (SELECT id FROM demo_ids WHERE key = 'jan_uop');
    v_insert   TEXT := 'INSERT INTO "Availability" ("contract_id", "entered_by_account_id", '
                    || '"available_from", "available_to", "available") VALUES (%s, %s, %L, %L, %L)';
    v_shorten  TEXT;
BEGIN
    v_shorten := format('INSERT INTO "Annex" ("contract_id", "annex_number", "signed_date", '
                     || '"effective_from", "position_id", "employment_fraction", "end_date", '
                     || '"overtime_limit_hours") VALUES (%s, 2, %L, %L, %s, 1.00, %L, 150)',
                        v_anna_uop, '2026-04-20', '2026-05-01', v_position, '2026-05-31');

    PERFORM pg_temp.expect('declaration under a non-existent contract', ARRAY[
        format(v_insert, -1, v_account, '2026-03-03 08:00', '2026-03-03 10:00', TRUE)], '23503');

    PERFORM pg_temp.expect('declaration before the contract starts', ARRAY[
        format(v_insert, v_anna_uop, v_account, '2025-12-31 08:00', '2025-12-31 10:00', TRUE)], '23514');

    PERFORM pg_temp.expect('declaration after the annex end date, before the contract end date', ARRAY[
        format(v_insert, v_anna_uop, v_account, '2026-10-05 08:00', '2026-10-05 10:00', TRUE)], '23514');

    PERFORM pg_temp.expect('declaration on the last day of the annex, until midnight', ARRAY[
        format(v_insert, v_anna_uop, v_account, '2026-09-30 18:00', '2026-10-01 00:00', TRUE)], NULL);

    PERFORM pg_temp.expect('open-ended contract, declaration a year ahead', ARRAY[
        format(v_insert, v_anna_uz, v_account, '2027-06-01 08:00', '2027-06-01 10:00', TRUE)], NULL);

    PERFORM pg_temp.expect('annex shortens the contract below an existing declaration', ARRAY[
        v_shorten], '23514');

    PERFORM pg_temp.expect('annex shortens the contract and the declaration is removed in the same transaction', ARRAY[
        v_shorten,
        format('DELETE FROM "Availability" WHERE "contract_id" = %s AND "available_from" = %L',
               v_anna_uop, '2026-07-01 08:00')], NULL, FALSE);

    PERFORM pg_temp.expect('contract start moved after an existing declaration', ARRAY[
        format('UPDATE "Contract" SET "start_date" = %L WHERE "contract_id" = %s',
               '2026-03-05', v_anna_uop)], '23514');

    PERFORM pg_temp.expect('annex deleted, declarations still within the contract', ARRAY[
        format('DELETE FROM "Annex" WHERE "annex_id" = %s', v_annex)], NULL);

    PERFORM pg_temp.expect('overlapping declarations under one contract (8-14 and 12-16)', ARRAY[
        format(v_insert, v_anna_uop, v_account, '2026-03-02 12:00', '2026-03-02 16:00', TRUE)], '23P01');

    PERFORM pg_temp.expect('adjacent declarations under one contract (8-14 and 14-16)', ARRAY[
        format(v_insert, v_anna_uop, v_account, '2026-03-02 14:00', '2026-03-02 16:00', TRUE)], NULL);

    PERFORM pg_temp.expect('one person available under one contract, unavailable under another', ARRAY[
        format(v_insert, v_anna_uz, v_account, '2026-03-02 10:00', '2026-03-02 12:00', FALSE)], '23P01');

    PERFORM pg_temp.expect('one person available under both contracts at the same time', ARRAY[
        format(v_insert, v_anna_uz, v_account, '2026-03-02 10:00', '2026-03-02 12:00', TRUE)], NULL);

    PERFORM pg_temp.expect('another person unavailable at the same time', ARRAY[
        format(v_insert, v_jan_uop, v_account, '2026-03-02 10:00', '2026-03-02 12:00', FALSE)], NULL);

    PERFORM pg_temp.expect('negative overtime limit in a contract', ARRAY[
        format('UPDATE "Contract" SET "overtime_limit_hours" = -1 WHERE "contract_id" = %s',
               v_anna_uop)], '23514');

    PERFORM pg_temp.expect('overtime limit above 416 h in an annex', ARRAY[
        format('UPDATE "Annex" SET "overtime_limit_hours" = 500 WHERE "annex_id" = %s',
               v_annex)], '23514');

    PERFORM pg_temp.expect('no overtime limit (NULL) in a mandate contract', ARRAY[
        format('UPDATE "Contract" SET "overtime_limit_hours" = NULL WHERE "contract_id" = %s',
               v_anna_uz)], NULL);

    PERFORM pg_temp.expect('deleting a contract that has declarations', ARRAY[
        format('DELETE FROM "Contract" WHERE "contract_id" = %s', v_jan_uop)], '23503');
END $$;

ROLLBACK;
