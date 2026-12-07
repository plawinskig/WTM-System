-- Class 8 modification: availability declared under the terms of a contract
-- or one of its annexes + overtime limit + working time requirement.
-- Specification: docs/Zajecia_8_Modyfikacja_faza_logiczna.md, sections 3 and 5.
--
-- Migrates a database created with 01_schema.sql, with or without data:
--   1. Contract and Annex get overtime_limit_hours (150 h for employment
--      contracts, NULL for the others; an annex copies its contract's limit).
--   2. Every declaration gets the contract of its employee in force over the
--      whole declared period. Declarations without such a contract are written
--      to Audit and deleted.
--   3. Every declaration gets the annex whose terms cover the declared period
--      (annex_number NULL = the terms of the contract itself).
--   4. Availability.employee_id is dropped (with its FK and ix_availability_employee),
--      then the new FKs, EXCLUDE constraint, view, functions and triggers are added.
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

-- One row per set of terms (F15): the contract itself (annex_number NULL) and
-- each of its annexes. A set of terms is in force from valid_from until the next
-- annex takes effect or the terms end; valid_until is exclusive, NULL = no end.
-- LEAST ignores NULL, so a missing next annex or end date does not end the terms.
CREATE VIEW "contract_terms" AS
SELECT c."contract_id",
       NULL::INTEGER AS "annex_number",
       c."start_date" AS "valid_from",
       LEAST(c."end_date" + 1,
             (SELECT MIN(a."effective_from") FROM "Annex" a
               WHERE a."contract_id" = c."contract_id")) AS "valid_until",
       c."position_id",
       c."employment_fraction",
       c."overtime_limit_hours"
FROM "Contract" c
UNION ALL
SELECT a."contract_id",
       a."annex_number",
       a."effective_from",
       LEAST(a."end_date" + 1,
             (SELECT MIN(n."effective_from") FROM "Annex" n
               WHERE n."contract_id" = a."contract_id"
                 AND n."effective_from" > a."effective_from")),
       a."position_id",
       a."employment_fraction",
       a."overtime_limit_hours"
FROM "Annex" a;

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

\echo '=== 4. Assigning declarations to the terms of their contract ==='
-- annex_number NULL = the declaration falls under the terms of the contract itself.
ALTER TABLE "Availability" ADD COLUMN "annex_number" INTEGER;

UPDATE "Availability" av
SET "annex_number" = t."annex_number"
FROM "contract_terms" t
WHERE t."contract_id" = av."contract_id"
  AND t."annex_number" IS NOT NULL
  AND tsrange(t."valid_from", t."valid_until", '[)')
      @> tsrange(av."available_from", av."available_to", '[)');

-- A declaration left with the contract terms must lie before the first annex.
-- Otherwise it spans two sets of terms and has to be split by hand.
DO $$
DECLARE
    v_spanning INTEGER;
BEGIN
    SELECT COUNT(*) INTO v_spanning
    FROM "Availability" av
    JOIN "contract_terms" t
      ON t."contract_id" = av."contract_id"
     AND t."annex_number" IS NOT DISTINCT FROM av."annex_number"
    WHERE NOT tsrange(t."valid_from", t."valid_until", '[)')
              @> tsrange(av."available_from", av."available_to", '[)');
    IF v_spanning > 0 THEN
        RAISE EXCEPTION '% declarations span two sets of terms of their contract; split them at the annex date before migrating',
            v_spanning;
    END IF;
END $$;

SELECT CASE WHEN av."annex_number" IS NULL THEN 'terms of the contract'
            ELSE 'terms of an annex' END AS terms_from,
       COUNT(*) AS declarations,
       COUNT(DISTINCT av."contract_id") AS contracts
FROM "Availability" av
GROUP BY 1
ORDER BY 1 DESC;

\echo '=== 5. New structure of Availability ==='
-- Dropping the column also drops its FK and ix_availability_employee (class 6);
-- the GiST index behind the EXCLUDE constraint takes over its role.
ALTER TABLE "Availability"
    DROP COLUMN "employee_id",
    ALTER COLUMN "contract_id" SET NOT NULL,
    ADD CONSTRAINT "fk_availability_contract"
        FOREIGN KEY ("contract_id") REFERENCES "Contract" ("contract_id")
        ON DELETE RESTRICT ON UPDATE NO ACTION,
    -- References the candidate key (contract_id, annex_number) of Annex, so the
    -- annex always belongs to the declaration's contract. With annex_number NULL
    -- the key is not checked (MATCH SIMPLE): the contract terms apply.
    ADD CONSTRAINT "fk_availability_annex"
        FOREIGN KEY ("contract_id", "annex_number") REFERENCES "Annex" ("contract_id", "annex_number")
        ON DELETE RESTRICT ON UPDATE NO ACTION,
    ADD CONSTRAINT "ex_availability_no_overlap" EXCLUDE USING gist (
        "contract_id" WITH =,
        tsrange("available_from", "available_to", '[)') WITH &&
    );

-- Every declaration of the contract must lie within the validity of the terms
-- it points to, which also keeps it within the contract. Checks all declarations
-- of the contract, so the same function guards changes made to Availability,
-- Contract and Annex (e.g. a new annex that takes over part of a period).
CREATE FUNCTION "check_availability_within_terms"()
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
    JOIN "contract_terms" t
      ON t."contract_id" = av."contract_id"
     AND t."annex_number" IS NOT DISTINCT FROM av."annex_number"
    WHERE av."contract_id" = v_contract_id
      AND NOT tsrange(t."valid_from", t."valid_until", '[)')
              @> tsrange(av."available_from", av."available_to", '[)')
    LIMIT 1;

    IF v_bad_id IS NOT NULL THEN
        RAISE EXCEPTION 'Availability % lies outside the validity of the terms it points to (contract %)',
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
CREATE CONSTRAINT TRIGGER "tr_availability_within_terms"
    AFTER INSERT OR UPDATE ON "Availability"
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION "check_availability_within_terms"();

CREATE CONSTRAINT TRIGGER "tr_contract_keeps_availability"
    AFTER UPDATE OF "start_date", "end_date" ON "Contract"
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION "check_availability_within_terms"();

CREATE CONSTRAINT TRIGGER "tr_annex_keeps_availability"
    AFTER INSERT OR UPDATE OR DELETE ON "Annex"
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION "check_availability_within_terms"();

CREATE CONSTRAINT TRIGGER "tr_availability_no_contradiction"
    AFTER INSERT OR UPDATE ON "Availability"
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION "check_availability_no_contradiction"();

-- Working time requirement (F38). For every set of terms in force in the period
-- from p_first_day to p_last_day, compares the hours the terms require with the
-- hours declared as available under exactly these terms:
--   required = 8 h x employment fraction x working days, i.e. Monday to Friday
--              without the days off of the employee's branch (the norm of F37);
--   declared = hours of "available" declarations, at most 8 h a day, the daily
--              working time norm (art. 129 of the Labour Code).
-- Absences do not lower the requirement.
CREATE FUNCTION "availability_requirement"(p_first_day DATE, p_last_day DATE)
RETURNS TABLE ("contract_id" INTEGER, "annex_number" INTEGER, "employee_id" INTEGER,
               "first_day" DATE, "last_day" DATE, "employment_fraction" NUMERIC,
               "working_days" INTEGER, "required_hours" NUMERIC,
               "declared_hours" NUMERIC, "missing_hours" NUMERIC)
LANGUAGE sql STABLE
SET search_path = work_time, public
AS $$
    WITH terms_in_period AS (
        SELECT t."contract_id", t."annex_number", c."employee_id", t."employment_fraction",
               dept."branch_id",
               GREATEST(t."valid_from", p_first_day) AS "first_day",
               LEAST(t."valid_until" - 1, p_last_day) AS "last_day"
        FROM "contract_terms" t
        JOIN "Contract" c      ON c."contract_id" = t."contract_id"
        JOIN "Employee" e      ON e."employee_id" = c."employee_id"
        JOIN "Team" team       ON team."team_id" = e."team_id"
        JOIN "Department" dept ON dept."department_id" = team."department_id"
        WHERE t."valid_from" <= p_last_day
          AND (t."valid_until" IS NULL OR t."valid_until" > p_first_day)
    ),
    term_days AS (
        SELECT tp.*, CAST(d AS DATE) AS "day"
        FROM terms_in_period tp
        CROSS JOIN LATERAL generate_series(tp."first_day", tp."last_day", INTERVAL '1 day') AS d
    ),
    day_facts AS (
        SELECT td.*,
               EXTRACT(ISODOW FROM td."day") <= 5
               AND NOT EXISTS (
                   SELECT 1
                   FROM "BranchDayOff" bdo
                   JOIN "DayOff" dof ON dof."day_off_id" = bdo."day_off_id"
                   WHERE bdo."branch_id" = td."branch_id"
                     AND dof."date" = td."day") AS "is_working_day",
               LEAST(8, COALESCE((
                   SELECT SUM(EXTRACT(EPOCH FROM LEAST(av."available_to", td."day" + 1)
                                                 - GREATEST(av."available_from", td."day"))) / 3600
                   FROM "Availability" av
                   WHERE av."contract_id" = td."contract_id"
                     AND av."annex_number" IS NOT DISTINCT FROM td."annex_number"
                     AND av."available"
                     AND tsrange(av."available_from", av."available_to", '[)')
                         && tsrange(td."day", td."day" + 1, '[)')), 0)) AS "declared_hours"
        FROM term_days td
    ),
    totals AS (
        SELECT df."contract_id", df."annex_number", df."employee_id",
               df."first_day", df."last_day", df."employment_fraction",
               COUNT(*) FILTER (WHERE df."is_working_day") AS "working_days",
               SUM(df."declared_hours") AS "declared_hours"
        FROM day_facts df
        GROUP BY df."contract_id", df."annex_number", df."employee_id",
                 df."first_day", df."last_day", df."employment_fraction"
    )
    SELECT tt."contract_id", tt."annex_number", tt."employee_id",
           tt."first_day", tt."last_day", tt."employment_fraction",
           CAST(tt."working_days" AS INTEGER),
           8 * tt."employment_fraction" * tt."working_days",
           ROUND(tt."declared_hours", 2),
           ROUND(GREATEST(8 * tt."employment_fraction" * tt."working_days" - tt."declared_hours", 0), 2)
    FROM totals tt;
$$;

\echo '=== 6. Verification after the migration ==='
-- The triggers fire only for future changes, so the migrated rows are checked
-- here with the same rules; every count must be 0.
SELECT
    (SELECT COUNT(*)
     FROM "Availability" av
     JOIN "contract_terms" t
       ON t."contract_id" = av."contract_id"
      AND t."annex_number" IS NOT DISTINCT FROM av."annex_number"
     WHERE NOT tsrange(t."valid_from", t."valid_until", '[)')
               @> tsrange(av."available_from", av."available_to", '[)')) AS outside_terms,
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
