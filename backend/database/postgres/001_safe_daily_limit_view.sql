-- Active-cycle allowance in Malaysia time. Reserve overdue payments and truncate to sen.
CREATE OR REPLACE VIEW v_safe_daily_limit AS
SELECT
    c.user_id,
    c.cycle_id,
    (CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Kuala_Lumpur')::date                                         AS calc_date,
    c.next_payday,
    c.opening_balance - COALESCE(e.total_spent, 0)       AS current_balance,
    c.protected_savings,
    COALESCE(b.upcoming_bills, 0)                        AS upcoming_bills,
    GREATEST(
        (c.opening_balance - COALESCE(e.total_spent, 0)
         - c.protected_savings - COALESCE(b.upcoming_bills, 0))
        * (1 - c.buffer_pct / 100.0), 0)                 AS spendable,
    GREATEST(c.next_payday - (CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Kuala_Lumpur')::date, 1)            AS days_left,
    TRUNC(
        GREATEST(
            (c.opening_balance - COALESCE(e.total_spent, 0)
             - c.protected_savings - COALESCE(b.upcoming_bills, 0))
            * (1 - c.buffer_pct / 100.0), 0)
        / GREATEST(c.next_payday - (CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Kuala_Lumpur')::date, 1)::numeric, 2) AS safe_daily_limit
FROM pay_cycle c
LEFT JOIN (
    SELECT x.cycle_id, SUM(x.amount) AS total_spent
    FROM expense x JOIN pay_cycle pc ON pc.cycle_id=x.cycle_id AND x.user_id=pc.user_id
    WHERE x.expense_date BETWEEN pc.start_date AND (CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Kuala_Lumpur')::date
    GROUP BY x.cycle_id
) e ON e.cycle_id = c.cycle_id
LEFT JOIN (
    SELECT bl.user_id, SUM(bp.amount) AS upcoming_bills
    FROM bill_payment bp
    JOIN bill bl ON bl.bill_id = bp.bill_id
    JOIN pay_cycle pc ON pc.user_id = bl.user_id AND pc.is_active = 'Y'
    WHERE bp.status = 'UNPAID'
      AND bl.is_active = 'Y'
      AND bp.due_date <  pc.next_payday
    GROUP BY bl.user_id
) b ON b.user_id = c.user_id
WHERE c.is_active = 'Y'
 AND (CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Kuala_Lumpur')::date >= c.start_date
 AND (CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Kuala_Lumpur')::date < c.next_payday;

-- Quick test:
-- SELECT * FROM v_safe_daily_limit WHERE user_id = 1;
