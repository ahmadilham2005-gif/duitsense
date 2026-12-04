-- DuitSense | Spending Limit & Budget Module | Oracle 19c+ (identity columns)
-- Run as the app schema user.

-- 1. USERS -------------------------------------------------------------
CREATE TABLE app_user (
    user_id        NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    email          VARCHAR2(255) NOT NULL UNIQUE,
    password_hash  VARCHAR2(255) NOT NULL,
    display_name   VARCHAR2(100),
    created_at     TIMESTAMP DEFAULT SYSTIMESTAMP NOT NULL
);

-- 2. PAYDAY CYCLE / INCOME ---------------------------------------------
-- One row per allowance period. Latest active row drives the daily limit.
CREATE TABLE pay_cycle (
    cycle_id         NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id          NUMBER NOT NULL REFERENCES app_user(user_id) ON DELETE CASCADE,
    income_amount    NUMBER(10,2) NOT NULL CHECK (income_amount >= 0),
    start_date       DATE NOT NULL,
    next_payday      DATE NOT NULL,
    opening_balance  NUMBER(10,2) NOT NULL,          -- balance at start_date (incl. income)
    protected_savings NUMBER(10,2) DEFAULT 0 NOT NULL CHECK (protected_savings >= 0),
    buffer_pct       NUMBER(5,2) DEFAULT 10 NOT NULL CHECK (buffer_pct BETWEEN 0 AND 50),
    is_active        CHAR(1) DEFAULT 'Y' NOT NULL CHECK (is_active IN ('Y','N')),
    CONSTRAINT chk_cycle_dates CHECK (next_payday > start_date)
);
CREATE INDEX idx_cycle_user ON pay_cycle(user_id, is_active);
-- Only ONE active cycle per user (v_safe_daily_limit assumes this)
CREATE UNIQUE INDEX uq_one_active_cycle
    ON pay_cycle (CASE WHEN is_active = 'Y' THEN user_id END);

-- 3. CATEGORY ----------------------------------------------------------
CREATE TABLE category (
    category_id  NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id      NUMBER REFERENCES app_user(user_id) ON DELETE CASCADE, -- NULL = system default
    name         VARCHAR2(50) NOT NULL,
    CONSTRAINT uq_category UNIQUE (user_id, name)
);

-- 4. EXPENSE -----------------------------------------------------------
CREATE TABLE expense (
    expense_id    NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id       NUMBER NOT NULL REFERENCES app_user(user_id) ON DELETE CASCADE,
    cycle_id      NUMBER REFERENCES pay_cycle(cycle_id),
    category_id   NUMBER REFERENCES category(category_id),
    amount        NUMBER(10,2) NOT NULL CHECK (amount > 0),
    merchant      VARCHAR2(150),
    description   VARCHAR2(255),
    expense_date  DATE DEFAULT TRUNC(SYSDATE) NOT NULL,
    source        VARCHAR2(10) DEFAULT 'MANUAL' NOT NULL
                  CHECK (source IN ('MANUAL','EMAIL','BILL')),
    receipt_id    NUMBER,                       -- FK added after RECEIPT table
    is_anomaly    CHAR(1) DEFAULT 'N' NOT NULL CHECK (is_anomaly IN ('Y','N')),
    created_at    TIMESTAMP DEFAULT SYSTIMESTAMP NOT NULL
);
CREATE INDEX idx_exp_user_date ON expense(user_id, expense_date);

-- 5. BILL / SUBSCRIPTION ----------------------------------------------
CREATE TABLE bill (
    bill_id       NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id       NUMBER NOT NULL REFERENCES app_user(user_id) ON DELETE CASCADE,
    category_id   NUMBER REFERENCES category(category_id),
    name          VARCHAR2(100) NOT NULL,           -- e.g. Spotify, Rent, Postpaid
    amount        NUMBER(10,2) NOT NULL CHECK (amount > 0),
    bill_type     VARCHAR2(15) DEFAULT 'BILL' NOT NULL
                  CHECK (bill_type IN ('BILL','SUBSCRIPTION','ONE_OFF')),
    frequency     VARCHAR2(10) DEFAULT 'MONTHLY' NOT NULL
                  CHECK (frequency IN ('ONCE','WEEKLY','MONTHLY','YEARLY')),
    next_due_date DATE NOT NULL,
    is_active     CHAR(1) DEFAULT 'Y' NOT NULL CHECK (is_active IN ('Y','N'))
);
CREATE INDEX idx_bill_user_due ON bill(user_id, next_due_date);

-- Tracks each bill occurrence: upcoming vs paid (so paid bills stop reducing spendable)
CREATE TABLE bill_payment (
    payment_id   NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    bill_id      NUMBER NOT NULL REFERENCES bill(bill_id) ON DELETE CASCADE,
    due_date     DATE NOT NULL,
    amount       NUMBER(10,2) NOT NULL,
    status       VARCHAR2(10) DEFAULT 'UNPAID' NOT NULL CHECK (status IN ('UNPAID','PAID')),
    paid_on      DATE,
    CONSTRAINT uq_bill_occurrence UNIQUE (bill_id, due_date)
);

-- 6. RECEIPT (sanitised email receipts only, NO personal data) ---------
CREATE TABLE receipt (
    receipt_id     NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id        NUMBER NOT NULL REFERENCES app_user(user_id) ON DELETE CASCADE,
    gmail_msg_id   VARCHAR2(64) NOT NULL,           -- dedupe
    sender_domain  VARCHAR2(100),                   -- e.g. maybank2u.com.my
    merchant       VARCHAR2(150),
    amount         NUMBER(10,2),
    receipt_date   DATE,
    sanitized_text CLOB,                            -- redacted body
    parsed_status  VARCHAR2(10) DEFAULT 'PENDING' NOT NULL
                   CHECK (parsed_status IN ('PENDING','PARSED','FAILED')),
    CONSTRAINT uq_receipt_msg UNIQUE (user_id, gmail_msg_id)
);
ALTER TABLE expense ADD CONSTRAINT fk_exp_receipt
    FOREIGN KEY (receipt_id) REFERENCES receipt(receipt_id);

-- 7. DAILY LIMIT LOG (feeds forecasting + notification modules) --------
CREATE TABLE daily_limit_log (
    log_id          NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id         NUMBER NOT NULL REFERENCES app_user(user_id) ON DELETE CASCADE,
    log_date        DATE NOT NULL,
    current_balance NUMBER(10,2),
    spendable       NUMBER(10,2),
    days_left       NUMBER(4),
    safe_daily_limit NUMBER(10,2),
    spent_today     NUMBER(10,2),
    CONSTRAINT uq_limit_day UNIQUE (user_id, log_date)
);

-- 8. DEFAULT CATEGORIES (safe to re-run: no duplicates) ----------------
INSERT INTO category (user_id, name)
SELECT NULL, s.n FROM (
    SELECT 'Food' n FROM dual UNION ALL
    SELECT 'Transport' FROM dual UNION ALL
    SELECT 'Bills' FROM dual UNION ALL
    SELECT 'Subscriptions' FROM dual UNION ALL
    SELECT 'Shopping' FROM dual UNION ALL
    SELECT 'Education' FROM dual UNION ALL
    SELECT 'Entertainment' FROM dual UNION ALL
    SELECT 'Others' FROM dual
) s
WHERE NOT EXISTS (
    SELECT 1 FROM category c WHERE c.user_id IS NULL AND c.name = s.n
);
COMMIT;

-- =====================================================================
-- SAFE DAILY LIMIT
--   current_balance = opening_balance - SUM(expenses in cycle)
--   upcoming_bills  = SUM(UNPAID bill_payment due between today and day before payday)
--   spendable       = (current_balance - protected_savings - upcoming_bills) * (1 - buffer_pct/100)
--   days_left       = next_payday - TRUNC(SYSDATE)        (min 1)
--   safe_daily_limit= GREATEST(spendable,0) / days_left
-- Recomputed daily, so overspending yesterday lowers today's limit (dynamic).
-- NOTE: expenses with source='BILL' are bill payments already deducted from the
-- balance, so mark the matching bill_payment as PAID to avoid double counting.
-- =====================================================================
CREATE OR REPLACE VIEW v_safe_daily_limit AS
SELECT
    c.user_id,
    c.cycle_id,
    TRUNC(SYSDATE)                                   AS calc_date,
    c.next_payday,
    c.opening_balance - NVL(e.total_spent, 0)        AS current_balance,
    c.protected_savings,
    NVL(b.upcoming_bills, 0)                         AS upcoming_bills,
    GREATEST(
        (c.opening_balance - NVL(e.total_spent, 0)
         - c.protected_savings - NVL(b.upcoming_bills, 0))
        * (1 - c.buffer_pct / 100), 0)               AS spendable,
    GREATEST(c.next_payday - TRUNC(SYSDATE), 1)      AS days_left,
    ROUND(
        GREATEST(
            (c.opening_balance - NVL(e.total_spent, 0)
             - c.protected_savings - NVL(b.upcoming_bills, 0))
            * (1 - c.buffer_pct / 100), 0)
        / GREATEST(c.next_payday - TRUNC(SYSDATE), 1), 2) AS safe_daily_limit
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
      AND bp.due_date >= TRUNC(SYSDATE)
      AND bp.due_date <  pc.next_payday
    GROUP BY bl.user_id
) b ON b.user_id = c.user_id
WHERE c.is_active = 'Y';

-- Quick test:
-- SELECT * FROM v_safe_daily_limit WHERE user_id = 1;
