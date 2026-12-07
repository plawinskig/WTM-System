-- Class 8 modification: availability declared under a contract + overtime limit.
-- Specification: docs/Zajecia_8_Modyfikacja_faza_logiczna.md, sections 3 and 5.
--
-- Run right after 01_schema.sql on an EMPTY database (e.g. the demo database
-- ewidencja_zaj8_demo). Migrating a database that already holds data is the
-- ALTER script of class 9: existing Availability rows first need a contract.

\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path TO work_time, public;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM "Availability") THEN
        RAISE EXCEPTION 'Availability is not empty: this script is for an empty schema, existing data needs the class 9 migration';
    END IF;
END $$;

CREATE EXTENSION IF NOT EXISTS btree_gist;

-- Availability: the contract replaces the employee (employee = contract.employee_id).
ALTER TABLE "Availability"
    DROP COLUMN "employee_id",
    ADD COLUMN "contract_id" INTEGER NOT NULL,
    ADD CONSTRAINT "fk_availability_contract"
        FOREIGN KEY ("contract_id") REFERENCES "Contract" ("contract_id")
        ON DELETE RESTRICT ON UPDATE NO ACTION,
    ADD CONSTRAINT "ex_availability_no_overlap" EXCLUDE USING gist (
        "contract_id" WITH =,
        tsrange("available_from", "available_to", '[)') WITH &&
    );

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

-- Effective end of a contract: the latest annex decides, otherwise the contract itself.
-- NULL means the contract has no end date.
CREATE FUNCTION "contract_effective_end"(p_contract_id INTEGER)
RETURNS DATE
LANGUAGE sql STABLE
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

-- Every declaration of the contract must lie within its validity. Checks all
-- declarations of the contract, so the same function guards changes made to
-- Availability, Contract and Annex.
CREATE FUNCTION "check_availability_within_contract"()
RETURNS trigger
LANGUAGE plpgsql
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

COMMIT;
