-- Class 8 modification: availability declared under a contract + overtime limit.
-- Specification: docs/Zajecia_8_Modyfikacja_faza_logiczna.md, sections 3 and 5.
--
-- Migrates a database created with 01_schema.sql, with or without data:
--   1. Contract and Annex get overtime_limit_hours (150 h for employment
--      contracts, NULL for the others; an annex copies its contract's limit).
--   2. Every declaration gets the contract of its employee in force over the
--      whole declared period. Declarations without such a contract are written
--      to Audit and deleted.
--   3. Availability.employee_id is dropped (with its FK and ix_availability_employee),
--      then the new FK, EXCLUDE constraint, functions and triggers are added.
--
-- Dry run (everything is executed and reported, then rolled back):
--   psql -v dry_run=1 ... < sql/06_modification_migration.sql
-- Make a backup before the real run; the VS Code task "class8: migrate" does it.

\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path TO work_time, public;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                   WHERE table_schema = 'work_time' AND table_name = 'Availability'
                     AND column_name = 'employee_id') THEN
        RAISE EXCEPTION 'Availability.employee_id does not exist: the class 8 migration has already been applied';
    END IF;
END $$;

\echo '=== 1. State before the migration ==='
SELECT (SELECT COUNT(*) FROM "Availability") AS declarations,
       (SELECT COUNT(*) FROM "Contract")     AS contracts,
       (SELECT COUNT(*) FROM "Annex")        AS annexes;

-- Installed in public, so restoring a dump of the work_time schema never collides with it.
CREATE EXTENSION IF NOT EXISTS btree_gist SCHEMA public;

\echo '=== 2. Overtime limit in Contract and Annex ==='
-- Yearly overtime limit; NULL = the contract does not provide for overtime.
-- 416 h = 8 h of overtime a week for 52 weeks (art. 131 of the Labour Code).
ALTER TABLE "Contract"
    ADD COLUMN "overtime_limit_hours" SMALLINT,
    ADD CONSTRAINT "ck_contract_overtime_limit" CHECK (
        "overtime_limit_hours" IS NULL OR "overtime_limit_hours" BETWEEN 0 AND 416
    );

ALTER TABLE "Annex"
    ADD COLUMN "overtime_limit_hours" SMALLINT,
    ADD CONSTRAINT "ck_annex_overtime_limit" CHECK (
        "overtime_limit_hours" IS NULL OR "overtime_limit_hours" BETWEEN 0 AND 416
    );

-- Employment contracts ("Umowa o pracę ...") get the statutory default of
-- 150 h a year (art. 151 § 3); civil-law contracts provide no overtime.
UPDATE "Contract" c
SET "overtime_limit_hours" = 150
FROM "ContractType" ct
WHERE ct."contract_type_id" = c."contract_type_id"
  AND ct."name" LIKE 'Umowa o pracę%';

-- An annex holds the full set of terms (F15), so it carries the limit as well.
UPDATE "Annex" a
SET "overtime_limit_hours" = c."overtime_limit_hours"
FROM "Contract" c
WHERE c."contract_id" = a."contract_id";

SELECT ct."name" AS contract_type, c."overtime_limit_hours", COUNT(*) AS contracts
FROM "Contract" c
JOIN "ContractType" ct ON ct."contract_type_id" = c."contract_type_id"
GROUP BY ct."name", c."overtime_limit_hours"
ORDER BY ct."name";

-- The functions below set their own search_path: triggers also fire for clients
-- that use schema-qualified names only (e.g. the generator) and have no
-- work_time in their search_path.
-- Effective end of a contract: the latest annex decides, otherwise the contract itself.
-- NULL means the contract has no end date.
CREATE FUNCTION "contract_effective_end"(p_contract_id INTEGER)
RETURNS DATE
LANGUAGE sql STABLE
SET search_path = work_time, public
AS $$
    SELECT COALESCE(
        (SELECT a."end_date" FROM "Annex" a
          WHERE a."contract_id" = p_contract_id
          ORDER BY a."effective_from" DESC
          LIMIT 1),
        CASE WHEN EXISTS (SELECT 1 FROM "Annex" a WHERE a."contract_id" = p_contract_id)
             THEN NULL                       -- latest annex is open-ended
             ELSE (SELECT c."end_date" FROM "Contract" c WHERE c."contract_id" = p_contract_id)
        END);
$$;

\echo '=== 3. Assigning declarations to contracts ==='
ALTER TABLE "Availability" ADD COLUMN "contract_id" INTEGER;

CREATE TEMP TABLE availability_contract ON COMMIT DROP AS
SELECT av."availability_id", c."contract_id"
FROM "Availability" av
JOIN "Contract" c
  ON c."employee_id" = av."employee_id"
 AND av."available_from" >= c."start_date"
 AND (    "contract_effective_end"(c."contract_id") IS NULL
       OR av."available_to" <= "contract_effective_end"(c."contract_id") + 1);

DO $$
DECLARE
    v_ambiguous INTEGER;
BEGIN
    SELECT COUNT(*) INTO v_ambiguous
    FROM (SELECT "availability_id" FROM availability_contract
          GROUP BY "availability_id" HAVING COUNT(*) > 1) AS ambiguous;
    IF v_ambiguous > 0 THEN
        RAISE EXCEPTION '% declarations fit more than one contract; assign them manually before migrating',
            v_ambiguous;
    END IF;
END $$;

UPDATE "Availability" av
SET "contract_id" = ac."contract_id"
FROM availability_contract ac
WHERE ac."availability_id" = av."availability_id";

SELECT CASE WHEN av."contract_id" IS NULL THEN 'no contract: deleted, written to Audit'
            ELSE 'assigned to a contract' END AS result,
       COUNT(*) AS declarations,
       COUNT(DISTINCT av."employee_id") AS employees
FROM "Availability" av
GROUP BY 1
ORDER BY 1;

-- Declarations outside any contract break the new rules (F24). Keep a trace of
-- each in Audit (F36) before deleting it; account_id NULL = automatic operation.
INSERT INTO "Audit" ("account_id", "operation_type", "object_type", "object_id",
                     "value_before", "change_reason")
SELECT NULL, 'DELETE', 'Availability', av."availability_id",
       row_to_json(av)::TEXT,
       'Migracja zajęć 8: deklaracja poza okresem umów pracownika'
FROM "Availability" av
WHERE av."contract_id" IS NULL;

DELETE FROM "Availability" WHERE "contract_id" IS NULL;

\echo '=== 4. New structure of Availability ==='
-- Dropping the column also drops its FK and ix_availability_employee (class 6);
-- the GiST index behind the EXCLUDE constraint takes over its role.
ALTER TABLE "Availability"
    DROP COLUMN "employee_id",
    ALTER COLUMN "contract_id" SET NOT NULL,
    ADD CONSTRAINT "fk_availability_contract"
        FOREIGN KEY ("contract_id") REFERENCES "Contract" ("contract_id")
        ON DELETE RESTRICT ON UPDATE NO ACTION,
    ADD CONSTRAINT "ex_availability_no_overlap" EXCLUDE USING gist (
        "contract_id" WITH =,
        tsrange("available_from", "available_to", '[)') WITH &&
    );

-- Every declaration of the contract must lie within its validity. Checks all
-- declarations of the contract, so the same function guards changes made to
-- Availability, Contract and Annex.
CREATE FUNCTION "check_availability_within_contract"()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = work_time, public
AS $$
DECLARE
    v_contract_id INTEGER;
    v_bad_id      INTEGER;
BEGIN
    IF TG_OP = 'DELETE' THEN
        v_contract_id := OLD."contract_id";
    ELSE
        v_contract_id := NEW."contract_id";
    END IF;

    SELECT av."availability_id" INTO v_bad_id
    FROM "Availability" av
    JOIN "Contract" c ON c."contract_id" = av."contract_id"
    WHERE av."contract_id" = v_contract_id
      AND (av."available_from" < c."start_date"
           OR av."available_to" > "contract_effective_end"(c."contract_id") + 1)
    LIMIT 1;

    IF v_bad_id IS NOT NULL THEN
        RAISE EXCEPTION 'Availability % lies outside the validity of contract %',
            v_bad_id, v_contract_id
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NULL;
END;
$$;

-- One employee cannot be available under one contract and unavailable under
-- another at the same time. Same-flag overlaps across contracts are allowed.
CREATE FUNCTION "check_availability_no_contradiction"()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = work_time, public
AS $$
DECLARE
    v_employee_id INTEGER;
BEGIN
    SELECT c."employee_id" INTO v_employee_id
    FROM "Contract" c WHERE c."contract_id" = NEW."contract_id";

    -- Serialize declarations of one employee, otherwise two concurrent
    -- transactions could each insert one side of a contradiction.
    PERFORM 1 FROM "Employee" e WHERE e."employee_id" = v_employee_id FOR UPDATE;

    IF EXISTS (
        SELECT 1
        FROM "Availability" av
        JOIN "Contract" c ON c."contract_id" = av."contract_id"
        WHERE c."employee_id" = v_employee_id
          AND av."contract_id" <> NEW."contract_id"
          AND av."available" <> NEW."available"
          AND tsrange(av."available_from", av."available_to", '[)')
              && tsrange(NEW."available_from", NEW."available_to", '[)')
    ) THEN
        RAISE EXCEPTION 'Availability % contradicts another declaration of employee %',
            NEW."availability_id", v_employee_id
            USING ERRCODE = 'exclusion_violation';
    END IF;
    RETURN NULL;
END;
$$;

-- Deferred to COMMIT, so a contract can be shortened and its declarations
-- corrected in one transaction.
CREATE CONSTRAINT TRIGGER "tr_availability_within_contract"
    AFTER INSERT OR UPDATE ON "Availability"
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION "check_availability_within_contract"();

CREATE CONSTRAINT TRIGGER "tr_contract_keeps_availability"
    AFTER UPDATE OF "start_date", "end_date" ON "Contract"
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION "check_availability_within_contract"();

CREATE CONSTRAINT TRIGGER "tr_annex_keeps_availability"
    AFTER INSERT OR UPDATE OR DELETE ON "Annex"
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION "check_availability_within_contract"();

CREATE CONSTRAINT TRIGGER "tr_availability_no_contradiction"
    AFTER INSERT OR UPDATE ON "Availability"
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION "check_availability_no_contradiction"();

\echo '=== 5. Verification after the migration ==='
-- The triggers fire only for future changes, so the migrated rows are checked
-- here with the same rules; every count must be 0.
SELECT
    (SELECT COUNT(*)
     FROM "Availability" av
     JOIN "Contract" c ON c."contract_id" = av."contract_id"
     WHERE av."available_from" < c."start_date"
        OR av."available_to" > "contract_effective_end"(c."contract_id") + 1) AS outside_contract,
    (SELECT COUNT(*)
     FROM "Availability" a
     JOIN "Contract" ca ON ca."contract_id" = a."contract_id"
     JOIN "Availability" b ON b."availability_id" > a."availability_id"
                          AND b."contract_id" <> a."contract_id"
                          AND b."available" <> a."available"
                          AND tsrange(a."available_from", a."available_to", '[)')
                              && tsrange(b."available_from", b."available_to", '[)')
     JOIN "Contract" cb ON cb."contract_id" = b."contract_id"
                       AND cb."employee_id" = ca."employee_id") AS contradictions,
    (SELECT COUNT(*) FROM "Contract"
     WHERE "overtime_limit_hours" IS NULL
       AND "contract_type_id" IN (SELECT "contract_type_id" FROM "ContractType"
                                  WHERE "name" LIKE 'Umowa o pracę%')) AS employment_without_limit;

SELECT (SELECT COUNT(*) FROM "Availability") AS declarations,
       (SELECT COUNT(*) FROM "Audit"
        WHERE "object_type" = 'Availability' AND "change_reason" LIKE 'Migracja zajęć 8%') AS audit_entries;

\if :{?dry_run}
    \echo '=== DRY RUN: rolling back, the database is unchanged ==='
    ROLLBACK;
\else
    \echo '=== Migration committed ==='
    COMMIT;
\endif
