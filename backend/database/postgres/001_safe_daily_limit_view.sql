-- =====================================================================
-- PostgreSQL (Supabase) version of v_safe_daily_limit
--
-- This is the definition currently live in the Supabase project.
-- backend/database/duitsense_schema.sql is the original Oracle version
-- (SYSDATE / NVL / dual) and will not run on Supabase.
--
-- Syntax changes only: SYSDATE -> CURRENT_DATE, NVL -> COALESCE,
-- TRUNC(SYSDATE) -> CURRENT_DATE. The formula is unchanged:
--   current_balance = opening_balance - SUM(expenses in cycle)
--   spendable       = (current_balance - protected_savings - upcoming_bills)
--                     * (1 - buffer_pct / 100)
--   days_left       = next_payday - today (minimum 1)
--   safe_daily_limit = GREATEST(spendable, 0) / days_left
--
-- Note: only UNPAID bill_payment rows due from today up to the day before
-- payday count. Overdue bills (due_date < today) are NOT counted.
-- =====================================================================

CREATE OR REPLACE VIEW v_safe_daily_limit AS
SELECT
    c.user_id,
    c.cycle_id,
    CURRENT_DATE                                         AS calc_date,
    c.next_payday,
    c.opening_balance - COALESCE(e.total_spent, 0)       AS current_balance,
    c.protected_savings,
    COALESCE(b.upcoming_bills, 0)                        AS upcoming_bills,
    GREATEST(
        (c.opening_balance - COALESCE(e.total_spent, 0)
         - c.protected_savings - COALESCE(b.upcoming_bills, 0))
        * (1 - c.buffer_pct / 100.0), 0)                 AS spendable,
    GREATEST(c.next_payday - CURRENT_DATE, 1)            AS days_left,
    ROUND(
        GREATEST(
            (c.opening_balance - COALESCE(e.total_spent, 0)
             - c.protected_savings - COALESCE(b.upcoming_bills, 0))
            * (1 - c.buffer_pct / 100.0), 0)
        / GREATEST(c.next_payday - CURRENT_DATE, 1)::numeric, 2) AS safe_daily_limit
FROM pay_cycle c
LEFT JOIN (
    SELECT cycle_id, SUM(amount) AS total_spent
    FROM expense
    GROUP BY cycle_id
) e ON e.cycle_id = c.cycle_id
LEFT JOIN (
    SELECT bl.user_id, SUM(bp.amount) AS upcoming_bills
    FROM bill_payment bp
    JOIN bill bl ON bl.bill_id = bp.bill_id
    JOIN pay_cycle pc ON pc.user_id = bl.user_id AND pc.is_active = 'Y'
    WHERE bp.status = 'UNPAID'
      AND bp.due_date >= CURRENT_DATE
      AND bp.due_date <  pc.next_payday
    GROUP BY bl.user_id
) b ON b.user_id = c.user_id
WHERE c.is_active = 'Y';

-- Quick test:
-- SELECT * FROM v_safe_daily_limit WHERE user_id = 1;
