-- Class 9: correctness and consistency of the data after the class 8 migration.
-- Read-only. Every check counts rows that break a rule; 0 means OK.
-- Run after 06_modification_migration.sql (needs contract_effective_end).
\set ON_ERROR_STOP on
SET search_path TO work_time, public;

\echo '=== Data verification: expect OK in every row ==='
-- Contract end decided by the latest annex (F15), computed once per contract.
WITH contract_period AS MATERIALIZED (
    SELECT contract_id, employee_id, start_date, contract_effective_end(contract_id) AS end_date
    FROM "Contract"
),
checks (check_name, violations) AS (
    -- F24: a declaration lies within the contract it was made under.
    -- The trigger guards new changes; this checks the rows already in the table.
    SELECT 'declaration outside its contract', COUNT(*)
    FROM "Availability" av
    JOIN contract_period cp ON cp.contract_id = av.contract_id
    WHERE av.available_from < cp.start_date
       OR av.available_to > cp.end_date + 1

    UNION ALL
    -- F24: one person is not available and unavailable at the same time under two contracts.
    SELECT 'contradictory declarations of one employee', COUNT(*)
    FROM "Availability" a
    JOIN contract_period ca ON ca.contract_id = a.contract_id
    JOIN "Availability" b
      ON b.availability_id > a.availability_id
     AND b.contract_id <> a.contract_id
     AND b.available <> a.available
     AND tsrange(a.available_from, a.available_to, '[)') && tsrange(b.available_from, b.available_to, '[)')
    JOIN contract_period cb ON cb.contract_id = b.contract_id AND cb.employee_id = ca.employee_id

    UNION ALL
    -- F15: an employment contract has an overtime limit (NULL = no overtime, only for civil-law contracts).
    SELECT 'employment contract without overtime limit', COUNT(*)
    FROM "Contract" contract
    JOIN "ContractType" ctype ON ctype.contract_type_id = contract.contract_type_id
    WHERE ctype.name LIKE 'Umowa o pracę%'
      AND contract.overtime_limit_hours IS NULL

    UNION ALL
    -- F25: nobody is assigned on a day without a contract in force; report 19 would have no norm for it.
    SELECT 'assignment on a day without a contract', COUNT(*)
    FROM "Assignment" assignment
    JOIN "Shift" shift ON shift.shift_id = assignment.shift_id
    WHERE NOT EXISTS (
            SELECT 1
            FROM contract_period cp
            WHERE cp.employee_id = assignment.employee_id
              AND cp.start_date <= CAST(shift.start_time AS DATE)
              AND (cp.end_date IS NULL OR cp.end_date >= CAST(shift.start_time AS DATE)))

    UNION ALL
    -- F24/F25: nobody is assigned to a shift they declared unavailable for (under any of their contracts).
    SELECT 'assignment during declared unavailability', COUNT(*)
    FROM "Assignment" assignment
    JOIN "Shift" shift      ON shift.shift_id = assignment.shift_id
    JOIN contract_period cp ON cp.employee_id = assignment.employee_id
    JOIN "Availability" av  ON av.contract_id = cp.contract_id
    WHERE av.available = FALSE
      AND av.available_from < shift.end_time
      AND av.available_to > shift.start_time

    UNION ALL
    -- Migration: every declaration it deleted is in Audit and gone from Availability.
    SELECT 'declaration deleted by the migration still present', COUNT(*)
    FROM "Audit" audit
    JOIN "Availability" av ON av.availability_id = audit.object_id
    WHERE audit.object_type = 'Availability'
      AND audit.change_reason LIKE 'Migracja zajęć 8%'

    UNION ALL
    -- Reports 8 and 19 assume one non-archived schedule version per department and month,
    -- otherwise the same planned hours would be counted twice.
    SELECT 'department month with more than one active schedule', COUNT(*)
    FROM (
        SELECT department_id, period_from
        FROM "Schedule"
        WHERE status <> 'archived'
        GROUP BY department_id, period_from
        HAVING COUNT(*) > 1
    ) duplicated
)
SELECT check_name,
       violations,
       CASE WHEN violations = 0 THEN 'OK' ELSE 'FAIL' END AS result
FROM checks;

\echo '=== Reconciliation: declarations kept + deleted by the migration = declarations before it ==='
SELECT (SELECT COUNT(*) FROM "Availability") AS declarations_now,
       (SELECT COUNT(*) FROM "Audit"
        WHERE object_type = 'Availability' AND change_reason LIKE 'Migracja zajęć 8%') AS deleted_into_audit,
       (SELECT COUNT(*) FROM "Availability")
       + (SELECT COUNT(*) FROM "Audit"
          WHERE object_type = 'Availability' AND change_reason LIKE 'Migracja zajęć 8%') AS declarations_before;
