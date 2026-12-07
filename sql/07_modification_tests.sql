-- Class 8 modification: demo data and constraint tests.
-- Run after 06_modification_schema.sql on the empty demo database.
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

BEGIN;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM "Employee") THEN
        RAISE EXCEPTION 'Employee is not empty: run this script on the empty demo database';
    END IF;
END $$;

\echo '=== 2. Demo data: Anna has an employment contract with an annex and a mandate contract ==='
INSERT INTO "Branch" VALUES (1, 'Zaklad Gdansk', 'Gdansk', 'ul. Testowa 1');
INSERT INTO "Department" VALUES (1, 1, 'Magazyn');
INSERT INTO "Team" VALUES (1, 1, 'Kompletacja');
INSERT INTO "Position" VALUES (1, 'Magazynier', NULL);
INSERT INTO "ContractType" VALUES (1, 'Umowa o prace', NULL), (2, 'Umowa zlecenia', NULL);
INSERT INTO "Employee" ("employee_id", "first_name", "last_name", "team_id")
VALUES (1, 'Anna', 'Nowak', 1), (2, 'Jan', 'Kowalski', 1);
INSERT INTO "Account" VALUES (1, 1, 'anowak', 'demo_hash', TRUE);

-- contract 1: Anna, employment, 1/2 FTE, limit 150 h; annex 1 from April: full time until 30 Sep
-- contract 2: Anna, mandate contract, no overtime (NULL), open-ended
-- contract 3: Jan, employment, full time, open-ended
INSERT INTO "Contract" ("contract_id", "employee_id", "contract_type_id", "position_id",
                        "conclusion_date", "start_date", "end_date",
                        "employment_fraction", "overtime_limit_hours")
VALUES (1, 1, 1, 1, '2025-12-15', '2026-01-01', '2026-12-31', 0.50, 150),
       (2, 1, 2, 1, '2025-12-15', '2026-01-01', NULL,         0.20, NULL),
       (3, 2, 1, 1, '2025-12-15', '2026-01-01', NULL,         1.00, 150);
INSERT INTO "Annex" ("annex_id", "contract_id", "annex_number", "signed_date", "effective_from",
                     "position_id", "employment_fraction", "end_date", "overtime_limit_hours")
VALUES (1, 1, 1, '2026-03-20', '2026-04-01', 1, 1.00, '2026-09-30', 150);

INSERT INTO "Availability" ("contract_id", "entered_by_account_id",
                            "available_from", "available_to", "available")
VALUES (1, 1, '2026-03-02 08:00', '2026-03-02 14:00', TRUE),
       (1, 1, '2026-07-01 08:00', '2026-07-01 14:00', TRUE),
       (2, 1, '2026-04-04 08:00', '2026-04-04 14:00', TRUE),
       (3, 1, '2026-03-03 08:00', '2026-03-03 14:00', TRUE);
SET CONSTRAINTS ALL IMMEDIATE;
SET CONSTRAINTS ALL DEFERRED;

\echo '--- Declarations with the employee and the terms in force on the declared day (F15) ---'
SELECT e."first_name" || ' ' || e."last_name" AS employee,
       ct."name" AS contract_type,
       av."available_from", av."available_to", av."available",
       COALESCE('annex ' || an."annex_number", 'contract') AS terms_from,
       COALESCE(an."employment_fraction", c."employment_fraction") AS employment_fraction,
       CASE WHEN an."annex_id" IS NULL THEN c."overtime_limit_hours"
            ELSE an."overtime_limit_hours" END AS overtime_limit_hours
FROM "Availability" av
JOIN "Contract" c      ON c."contract_id" = av."contract_id"
JOIN "Employee" e      ON e."employee_id" = c."employee_id"
JOIN "ContractType" ct ON ct."contract_type_id" = c."contract_type_id"
LEFT JOIN LATERAL (
    SELECT a.*
    FROM "Annex" a
    WHERE a."contract_id" = c."contract_id"
      AND a."effective_from" <= av."available_from"::date
    ORDER BY a."effective_from" DESC
    LIMIT 1
) an ON TRUE
ORDER BY employee, av."available_from";

\echo '=== 3. Constraint tests: expect NOTICE messages starting with OK ==='
-- Runs the statements in a subtransaction, checks deferred triggers, then undoes the changes.
CREATE FUNCTION pg_temp.expect(label TEXT, statements TEXT[], expect_accepted BOOLEAN,
                               check_immediately BOOLEAN DEFAULT TRUE)
RETURNS void
LANGUAGE plpgsql
AS $$
DECLARE
    v_statement TEXT;
    v_accepted  BOOLEAN;
    v_error     TEXT := '';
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
        WHEN SQLSTATE 'P0099' THEN v_accepted := TRUE;
        WHEN OTHERS THEN v_accepted := FALSE; v_error := SQLERRM;
    END;
    SET CONSTRAINTS ALL DEFERRED;

    RAISE NOTICE '%: % -> %',
        CASE WHEN v_accepted = expect_accepted THEN 'OK' ELSE 'FAIL' END,
        label,
        CASE WHEN v_accepted THEN 'accepted' ELSE 'rejected: ' || v_error END;
END;
$$;

DO $$
BEGIN
    PERFORM pg_temp.expect('declaration under a non-existent contract', ARRAY[
        $q$INSERT INTO "Availability" ("contract_id", "entered_by_account_id", "available_from", "available_to", "available")
           VALUES (999, 1, '2026-03-03 08:00', '2026-03-03 10:00', TRUE)$q$], FALSE);

    PERFORM pg_temp.expect('declaration before the contract starts', ARRAY[
        $q$INSERT INTO "Availability" ("contract_id", "entered_by_account_id", "available_from", "available_to", "available")
           VALUES (1, 1, '2025-12-31 08:00', '2025-12-31 10:00', TRUE)$q$], FALSE);

    PERFORM pg_temp.expect('declaration after the annex end date, before the contract end date', ARRAY[
        $q$INSERT INTO "Availability" ("contract_id", "entered_by_account_id", "available_from", "available_to", "available")
           VALUES (1, 1, '2026-10-05 08:00', '2026-10-05 10:00', TRUE)$q$], FALSE);

    PERFORM pg_temp.expect('declaration on the last day of the annex, until midnight', ARRAY[
        $q$INSERT INTO "Availability" ("contract_id", "entered_by_account_id", "available_from", "available_to", "available")
           VALUES (1, 1, '2026-09-30 18:00', '2026-10-01 00:00', TRUE)$q$], TRUE);

    PERFORM pg_temp.expect('open-ended contract, declaration a year ahead', ARRAY[
        $q$INSERT INTO "Availability" ("contract_id", "entered_by_account_id", "available_from", "available_to", "available")
           VALUES (2, 1, '2027-06-01 08:00', '2027-06-01 10:00', TRUE)$q$], TRUE);

    PERFORM pg_temp.expect('annex shortens the contract below an existing declaration', ARRAY[
        $q$INSERT INTO "Annex" VALUES (2, 1, 2, '2026-04-20', '2026-05-01', 1, 1.00, '2026-05-31', 150)$q$], FALSE);

    PERFORM pg_temp.expect('annex shortens the contract and the declaration is removed in the same transaction', ARRAY[
        $q$INSERT INTO "Annex" VALUES (2, 1, 2, '2026-04-20', '2026-05-01', 1, 1.00, '2026-05-31', 150)$q$,
        $q$DELETE FROM "Availability" WHERE "contract_id" = 1 AND "available_from" = '2026-07-01 08:00'$q$],
        TRUE, FALSE);

    PERFORM pg_temp.expect('contract start moved after an existing declaration', ARRAY[
        $q$UPDATE "Contract" SET "start_date" = '2026-03-05' WHERE "contract_id" = 1$q$], FALSE);

    PERFORM pg_temp.expect('annex deleted, declarations still within the contract', ARRAY[
        $q$DELETE FROM "Annex" WHERE "annex_id" = 1$q$], TRUE);

    PERFORM pg_temp.expect('overlapping declarations under one contract (8-14 and 12-16)', ARRAY[
        $q$INSERT INTO "Availability" ("contract_id", "entered_by_account_id", "available_from", "available_to", "available")
           VALUES (1, 1, '2026-03-02 12:00', '2026-03-02 16:00', TRUE)$q$], FALSE);

    PERFORM pg_temp.expect('adjacent declarations under one contract (8-14 and 14-16)', ARRAY[
        $q$INSERT INTO "Availability" ("contract_id", "entered_by_account_id", "available_from", "available_to", "available")
           VALUES (1, 1, '2026-03-02 14:00', '2026-03-02 16:00', TRUE)$q$], TRUE);

    PERFORM pg_temp.expect('one person available under one contract, unavailable under another', ARRAY[
        $q$INSERT INTO "Availability" ("contract_id", "entered_by_account_id", "available_from", "available_to", "available")
           VALUES (2, 1, '2026-03-02 10:00', '2026-03-02 12:00', FALSE)$q$], FALSE);

    PERFORM pg_temp.expect('one person available under both contracts at the same time', ARRAY[
        $q$INSERT INTO "Availability" ("contract_id", "entered_by_account_id", "available_from", "available_to", "available")
           VALUES (2, 1, '2026-03-02 10:00', '2026-03-02 12:00', TRUE)$q$], TRUE);

    PERFORM pg_temp.expect('another person unavailable at the same time', ARRAY[
        $q$INSERT INTO "Availability" ("contract_id", "entered_by_account_id", "available_from", "available_to", "available")
           VALUES (3, 1, '2026-03-02 10:00', '2026-03-02 12:00', FALSE)$q$], TRUE);

    PERFORM pg_temp.expect('negative overtime limit in a contract', ARRAY[
        $q$UPDATE "Contract" SET "overtime_limit_hours" = -1 WHERE "contract_id" = 1$q$], FALSE);

    PERFORM pg_temp.expect('overtime limit above 416 h in an annex', ARRAY[
        $q$UPDATE "Annex" SET "overtime_limit_hours" = 500 WHERE "annex_id" = 1$q$], FALSE);

    PERFORM pg_temp.expect('no overtime limit (NULL) in a mandate contract', ARRAY[
        $q$UPDATE "Contract" SET "overtime_limit_hours" = NULL WHERE "contract_id" = 2$q$], TRUE);

    PERFORM pg_temp.expect('deleting a contract that has declarations', ARRAY[
        $q$DELETE FROM "Contract" WHERE "contract_id" = 3$q$], FALSE);
END $$;

ROLLBACK;
