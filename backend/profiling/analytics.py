"""Backend-only reports. All reads are scoped to the authenticated owner."""

import json
from collections import Counter
from datetime import date, timedelta
from decimal import Decimal
from hashlib import sha256

from forecasting.routine import project
from psycopg.types.json import Jsonb

from .insights import cents

DAY = timedelta(days=1)


def enabled(cur):
    cur.execute("SELECT to_regclass('v_savings_progress') IS NOT NULL AS ready")
    return cur.fetchone()["ready"]


def attach(cur, uid, cycle, plan):
    today = plan["as_of"]
    start = today - 84 * DAY
    cur.execute(
        """SELECT start_date,next_payday FROM pay_cycle WHERE user_id=%s
        AND start_date<=%s AND next_payday>%s""",
        (uid, today, start),
    )
    history = {}
    for row in cur.fetchall():
        d = max(row["start_date"], start)
        while d < min(today, row["next_payday"]):
            history[d] = 0
            d += DAY
    cur.execute(
        """SELECT expense_date,coalesce(c.name,'Other') category,e.amount,
        e.source IS DISTINCT FROM 'BILL' AND NOT is_exceptional AND NOT exclude_from_forecast routine
        FROM expense e LEFT JOIN category c ON c.category_id=e.category_id AND (c.user_id IS NULL OR c.user_id=e.user_id)
        WHERE e.user_id=%s AND expense_date BETWEEN %s AND %s ORDER BY expense_date DESC,e.expense_id DESC""",
        (uid, start, today),
    )
    rows = cur.fetchall()
    categories = Counter()
    for row in rows:
        d = row["expense_date"]
        if d in history and row["routine"]:
            history[d] += cents(row["amount"])
            categories[row["category"]] += cents(row["amount"])
    plan["routine_today_cents"] = sum(
        cents(r["amount"]) for r in rows if r["expense_date"] == today and r["routine"]
    )
    plan["forecast"] = project(plan, history, categories)
    plan["activity"] = [
        {
            "day": str(r["expense_date"]),
            "name": r["category"],
            "amount": cents(r["amount"]),
        }
        for r in rows[:4]
    ]
    plan["routine"] = [{"day": str(d), "amount": v} for d, v in sorted(history.items())]
    plan["weekly_trend"] = [
        {
            "date": today - i * DAY,
            "amount_cents": sum(
                cents(r["amount"]) for r in rows if r["expense_date"] == today - i * DAY
            ),
        }
        for i in reversed(range(7))
    ]


def goals(cur, uid):
    cur.execute(
        "SELECT * FROM v_savings_progress WHERE user_id=%s ORDER BY goal_id", (uid,)
    )
    return [
        {
            "id": r["goal_id"],
            "name": r["goal_name"],
            "target": cents(r["target_amount"]),
            "saved": cents(r["saved"]),
            "due": r["target_date"],
        }
        for r in cur.fetchall()
    ]


def reports(cur, uid, cycle, plan):
    today = plan["as_of"]
    cid = cycle["cycle_id"]
    cur.execute(
        """SELECT * FROM v_monthly_cashflow WHERE user_id=%s AND month_start<=%s
        ORDER BY month_start DESC LIMIT 12""",
        (uid, today),
    )
    months = [
        {
            "month": str(r["month_start"])[:7],
            "income": cents(r["income"]),
            "expenses": cents(r["expenses"]),
        }
        for r in reversed(cur.fetchall())
    ]
    cur.execute(
        """SELECT transaction_date, sum(CASE WHEN transaction_type='deposit' THEN amount ELSE -amount END) net
        FROM savings_transactions WHERE user_id=%s GROUP BY 1 ORDER BY 1""",
        (uid,),
    )
    running = 0
    growth = []
    for row in cur.fetchall():
        running += cents(row["net"])
        growth.append({"day": str(row["transaction_date"]), "amount": running})
    plan.update(months=months, goals=goals(cur, uid), growth=growth[-90:])
    cur.execute(
        """SELECT c.name,month_start,sum(t.total) total FROM v_category_trends t
        LEFT JOIN category c ON c.category_id=t.category_id AND (c.user_id IS NULL OR c.user_id=t.user_id)
        WHERE t.user_id=%s AND month_start>=date_trunc('month',%s::date)-interval '11 months'
        GROUP BY 1,2 ORDER BY 2""",
        (uid, today),
    )
    plan["trends"] = [
        {
            "name": r["name"] or "Other",
            "month": str(r["month_start"])[:7],
            "amount": cents(r["total"]),
        }
        for r in cur.fetchall()
    ]
    cur.execute(
        """SELECT start_date,protected_savings,income-expenses surplus FROM v_cycle_summary WHERE user_id=%s
      AND next_payday<=%s ORDER BY start_date DESC LIMIT 12""",
        (uid, today),
    )
    plan["completed"] = [
        {
            "day": str(r["start_date"]),
            "target": cents(r["protected_savings"]),
            "amount": cents(r["surplus"]),
        }
        for r in reversed(cur.fetchall())
    ]
    f = plan["forecast"]
    tips = []
    if f:
        cur.execute(
            "SELECT income-expenses surplus FROM v_cycle_summary WHERE user_id=%s AND cycle_id=%s",
            (uid, cid),
        )
        surplus = (
            cents(cur.fetchone()["surplus"])
            - f["projected_spend_cents"]
            - plan["forecast_inputs"]["upcoming_bills_cents"]
        )
        f["projected_surplus_cents"] = surplus
        revision = sha256(json.dumps(f, sort_keys=True).encode()).hexdigest()
        cur.execute(
            """INSERT INTO forecasts(user_id,cycle_id,as_of_date,model_version,forecast_end_date,will_last,
            projected_balance,predicted_daily_spend,predicted_total_spend,projected_surplus,risk_level,history_days,
            daily_projection,category_projection,input_revision,scenarios,confidence,prediction_interval)
            VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)
            ON CONFLICT(user_id,cycle_id,as_of_date,model_version) DO UPDATE SET
            forecast_end_date=excluded.forecast_end_date,will_last=excluded.will_last,projected_balance=excluded.projected_balance,
            predicted_daily_spend=excluded.predicted_daily_spend,predicted_total_spend=excluded.predicted_total_spend,
            projected_surplus=excluded.projected_surplus,risk_level=excluded.risk_level,history_days=excluded.history_days,
            daily_projection=excluded.daily_projection,category_projection=excluded.category_projection,input_revision=excluded.input_revision,
            prediction_interval=excluded.prediction_interval,scenarios=excluded.scenarios,confidence=excluded.confidence,created_at=now()
            WHERE forecasts.input_revision IS DISTINCT FROM excluded.input_revision""",
            (
                uid,
                cid,
                today,
                f["model"],
                cycle["next_payday"],
                f["will_last"],
                Decimal(f["projected_balance_cents"]) / 100,
                Decimal(f["daily_spend_cents"]) / 100,
                Decimal(f["projected_spend_cents"]) / 100,
                Decimal(surplus) / 100,
                f["risk_level"],
                f["history_days"],
                Jsonb(f["daily_projection"]),
                Jsonb(f["category_projection"]),
                revision,
                Jsonb(f["scenarios"]),
                f["confidence"],
                Jsonb(f["prediction_interval"]),
            ),
        )
        gap = (
            plan["forecast_inputs"]["protected_savings_cents"]
            - f["projected_balance_cents"]
        )
        if gap > 0:
            tips.append(
                (
                    "risk",
                    1,
                    f"Projected savings gap • RM {gap / 100:.2f}. Review your payday plan.",
                )
            )
    if plan["upcoming_bills"]:
        bill = plan["upcoming_bills"][0]
        if bill["due_date"] <= today + DAY:
            tips.append(
                (
                    "bill",
                    2,
                    f"{bill['name']} • due {bill['due_date']}. Already reserved.",
                )
            )
    h = plan["routine"]
    if len(h) >= 14:
        a = sum(x["amount"] for x in h[-7:])
        b = sum(x["amount"] for x in h[-14:-7])
        if b:
            tips.append(
                (
                    "week",
                    4,
                    f"Everyday spending {abs(a - b) / b:.0%} {'higher' if a > b else 'lower' if a < b else 'unchanged'} across the last seven tracked days.",
                )
            )
    if len(h) >= 14:
        weekdays = [
            x["amount"] for x in h if date.fromisoformat(x["day"]).weekday() < 5
        ]
        weekends = [
            x["amount"] for x in h if date.fromisoformat(x["day"]).weekday() >= 5
        ]
        if weekdays and weekends:
            diff = sum(weekends) / len(weekends) - sum(weekdays) / len(weekdays)
            if abs(diff) >= 100:
                tips.append(
                    (
                        "routine",
                        4,
                        f"Weekend spending averages RM {abs(diff) / 100:.2f} {'more' if diff > 0 else 'less'} per day than weekdays.",
                    )
                )
    for g in plan["goals"]:
        if g["saved"] >= g["target"]:
            tips.append(("goal", 5, f"{g['name']} • goal reached"))
    plan["feed"] = []
    for kind, priority, message in tips:
        key = sha256(message.encode()).hexdigest()
        cur.execute(
            """INSERT INTO user_insights(user_id,cycle_id,insight_type,priority,payload,deduplication_key)
            VALUES (%s,%s,%s,%s,%s,%s) ON CONFLICT DO NOTHING""",
            (uid, cid, kind, priority, Jsonb({"message": message}), key),
        )
        cur.execute(
            """SELECT insight_id FROM user_insights WHERE user_id=%s AND cycle_id=%s AND deduplication_key=%s AND NOT is_dismissed""",
            (uid, cid, key),
        )
        row = cur.fetchone()
        if row:
            plan["feed"].append(
                {
                    "id": row["insight_id"],
                    "kind": kind,
                    "message": message,
                    "priority": priority,
                }
            )
        if len(plan["feed"]) == 2:
            break
