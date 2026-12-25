"""Authenticated mobile profile and read-only dashboard inputs."""

from datetime import date, datetime, timedelta, timezone
from decimal import Decimal
from typing import Annotated

from auth.database import get_connection
from auth.security import get_current_user_id
from budget.schedule import recurring_category, schedule
from fastapi import APIRouter, Depends, HTTPException
from psycopg.rows import dict_row
from psycopg.types.json import Jsonb
from pydantic import BaseModel, ConfigDict, Field, model_validator

from . import analytics
from .insights import cents, forecast_if_available, summarize

router = APIRouter(prefix="/api/v1", tags=["profiling"])
User = Annotated[int, Depends(get_current_user_id)]
Money = Annotated[
    Decimal, Field(ge=0, max_digits=10, decimal_places=2, allow_inf_nan=False)
]
FIELDS = """cycle_id, income_amount, opening_balance, protected_savings,
            buffer_pct::integer, start_date, next_payday"""


def today_my():
    return datetime.now(timezone(timedelta(hours=8))).date()


class PayCycleRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    income_amount: Money
    opening_balance: Money
    protected_savings: Money = Decimal(0)
    buffer_pct: int = Field(ge=0, le=50, default=5)
    start_date: date
    next_payday: date

    @model_validator(mode="after")
    def check_cycle(self):
        today = today_my()
        if self.start_date > today or self.next_payday <= today:
            raise ValueError("The cycle must include today, with payday after today.")
        if self.protected_savings > self.opening_balance:
            raise ValueError("Protected savings cannot exceed the opening balance.")
        return self


def public_cycle(row):
    # Preserve numeric RM fields from the original mobile contract.
    return {k: float(v) if isinstance(v, Decimal) else v for k, v in row.items()}


def lock_user(cur, user_id):
    cur.execute(
        "SELECT user_id FROM app_user WHERE user_id = %s FOR UPDATE", (user_id,)
    )
    if not cur.fetchone():
        raise HTTPException(401, "Please log in again.")


def active_cycle(cur, user_id):
    cur.execute(
        f"SELECT {FIELDS} FROM pay_cycle WHERE user_id = %s AND is_active = 'Y'",
        (user_id,),
    )
    row = cur.fetchone()
    if not row:
        raise HTTPException(404, "No active pay cycle found.")
    return row


@router.post("/profile/cycle", status_code=201)
def create_pay_cycle(body: PayCycleRequest, user_id: User):
    with get_connection() as conn, conn.cursor(row_factory=dict_row) as cur:
        lock_user(cur, user_id)
        cur.execute(
            "UPDATE pay_cycle SET is_active = 'N' WHERE user_id = %s AND is_active = 'Y'",
            (user_id,),
        )
        cur.execute(
            f"""INSERT INTO pay_cycle (user_id, income_amount, opening_balance,
                    protected_savings, buffer_pct, start_date, next_payday, is_active)
                VALUES (%s, %s, %s, %s, %s, %s, %s, 'Y') RETURNING {FIELDS}""",
            (
                user_id,
                body.income_amount,
                body.opening_balance,
                body.protected_savings,
                body.buffer_pct,
                body.start_date,
                body.next_payday,
            ),
        )
        cycle = cur.fetchone()
        cur.execute("DELETE FROM user_profile WHERE user_id = %s", (user_id,))
        schedule(cur, user_id, cycle["next_payday"])
        return public_cycle(cycle)


@router.put("/profile/cycle/{cycle_id}")
def edit_pay_cycle(cycle_id: int, body: PayCycleRequest, user_id: User):
    with get_connection() as conn, conn.cursor(row_factory=dict_row) as cur:
        lock_user(cur, user_id)
        current = active_cycle(cur, user_id)
        if current["cycle_id"] != cycle_id or current["start_date"] != body.start_date:
            raise HTTPException(
                409, "Cycle or start date changed. Refresh your profile."
            )
        cur.execute(
            f"""UPDATE pay_cycle SET income_amount=%s, opening_balance=%s,
                   protected_savings=%s, buffer_pct=%s, next_payday=%s
                WHERE user_id=%s AND cycle_id=%s AND is_active='Y' RETURNING {FIELDS}""",
            (
                body.income_amount,
                body.opening_balance,
                body.protected_savings,
                body.buffer_pct,
                body.next_payday,
                user_id,
                cycle_id,
            ),
        )
        cycle = cur.fetchone()
        cur.execute("DELETE FROM user_profile WHERE user_id = %s", (user_id,))
        schedule(cur, user_id, cycle["next_payday"])
        return public_cycle(cycle)


@router.get("/profile/cycle/active")
def get_active_cycle(user_id: User):
    with get_connection() as conn, conn.cursor(row_factory=dict_row) as cur:
        return public_cycle(active_cycle(cur, user_id))


def dashboard(cur, user_id, cycle, *, today=None):
    today = today or today_my()
    if not cycle["start_date"] <= today < cycle["next_payday"]:
        raise HTTPException(409, "Start a new pay cycle to see insights.")
    cur.execute(
        """SELECT e.expense_date,e.source, c.name AS category, sum(e.amount) AS amount
           FROM expense e LEFT JOIN category c ON c.category_id = e.category_id
               AND (c.user_id IS NULL OR c.user_id = e.user_id)
           WHERE e.user_id = %s AND e.cycle_id = %s AND e.expense_date BETWEEN %s AND %s
           GROUP BY e.expense_date,e.source, c.name ORDER BY e.expense_date, c.name""",
        (user_id, cycle["cycle_id"], cycle["start_date"], today),
    )
    expenses = cur.fetchall()
    cur.execute(
        """SELECT coalesce(sum(amount),0) AS received FROM income_entries
           WHERE user_id=%s AND cycle_id=%s AND received_date BETWEEN %s AND %s""",
        (user_id, cycle["cycle_id"], cycle["start_date"], today),
    )
    cycle = {**cycle, "received": cur.fetchone()["received"]}
    cur.execute(
        """SELECT b.bill_id,b.name,b.category_name,b.frequency, p.due_date, p.amount FROM bill_payment p
           JOIN bill b ON b.bill_id = p.bill_id
           WHERE b.user_id = %s AND b.is_active = 'Y' AND p.status = 'UNPAID'
             AND p.due_date < %s ORDER BY p.due_date, b.name""",
        (user_id, cycle["next_payday"]),
    )
    bills = [
        {
            "bill_id": b["bill_id"],
            "frequency": b["frequency"],
            "name": b["name"],
            "category": b["category_name"],
            "due_date": b["due_date"],
            "amount_cents": cents(b["amount"]),
        }
        for b in cur.fetchall()
    ]
    result = summarize(cycle, expenses, bills, today)
    cur.execute(
        """SELECT name,frequency,next_due_date,amount FROM bill
           WHERE user_id=%s AND is_active='Y' AND frequency <> 'ONCE'
           AND next_due_date >= %s ORDER BY next_due_date,name""",
        (user_id, cycle["next_payday"]),
    )
    result["later_bills"] = [
        dict(name=b["name"], frequency=b["frequency"], due_date=b["next_due_date"],
             amount_cents=cents(b["amount"])) for b in cur.fetchall()
    ]
    # Older expense tables lack merchant. Keep their dashboard and alerts usable.
    cur.execute(
        """SELECT e.expense_id,e.expense_date,e.amount,
                  to_jsonb(e)->>'merchant' AS merchant,c.name AS category
           FROM expense e JOIN category c USING(category_id)
           WHERE e.user_id=%s AND e.cycle_id=%s AND e.source IN ('MANUAL','GMAIL')
           ORDER BY e.expense_date DESC,e.expense_id DESC""", (user_id, cycle["cycle_id"]),
    )
    result["bill_candidates"] = [
        dict(expense_id=e["expense_id"], date=e["expense_date"], merchant=e["merchant"],
             category=e["category"], amount_cents=cents(e["amount"]))
        for e in cur.fetchall() if recurring_category(e["category"])
    ]
    if not analytics.enabled(cur):
        return result
    spent = result["non_bill_today_cents"]
    available = result["before_buffer_cents"] + spent
    allowance = (
        max(0, available)
        * (100 - int(cycle["buffer_pct"]))
        // 100
        // result["forecast_inputs"]["days_remaining"]
    )
    result["today_allowance_cents"] = allowance
    result["remaining_today_cents"] = min(result["spendable_cents"], allowance - spent)
    analytics.attach(cur, user_id, cycle, result)
    return result


@router.get("/profile/forecast-inputs")
def forecast_inputs(user_id: User):
    with get_connection() as conn, conn.cursor(row_factory=dict_row) as cur:
        lock_user(cur, user_id)
        return dashboard(cur, user_id, active_cycle(cur, user_id))["forecast_inputs"]


@router.get("/dashboard")
@router.get("/insights")
def insights(user_id: User):
    with get_connection() as conn, conn.cursor(row_factory=dict_row) as cur:
        lock_user(cur, user_id)
        cycle = active_cycle(cur, user_id)
        result = dashboard(cur, user_id, cycle)
        if "routine" in result:
            analytics.reports(cur, user_id, cycle, result)
        profile = result["profile"]
        if profile:
            cur.execute(
                """INSERT INTO user_profile (user_id, cycle_id, cluster_id, spending_type, features)
                   VALUES (%s, %s, %s, %s, %s)
                   ON CONFLICT (user_id) DO UPDATE SET cycle_id = excluded.cycle_id,
                   cluster_id = excluded.cluster_id, spending_type = excluded.spending_type,
                   features = excluded.features, computed_at = now()
                   WHERE (user_profile.cycle_id, user_profile.cluster_id,
                          user_profile.spending_type, user_profile.features)
                   IS DISTINCT FROM (excluded.cycle_id, excluded.cluster_id,
                                     excluded.spending_type, excluded.features)""",
                (
                    user_id,
                    cycle["cycle_id"],
                    profile["cluster_id"],
                    profile["spending_type"],
                    Jsonb(profile["features"]),
                ),
            )
        else:
            cur.execute("DELETE FROM user_profile WHERE user_id = %s", (user_id,))
    result["cycle"] = public_cycle(cycle)
    if "forecast" not in result:
        result["forecast"] = forecast_if_available(result["forecast_inputs"])
    return result


class Entry(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    cycle_id: int = Field(gt=0)
    amount: Money = Field(gt=0)
    name: str = Field(default="Savings", min_length=1, max_length=60)
    goal_id: int | None = Field(default=None, gt=0)
    target_date: date | None = None


@router.post("/finance/{kind}", status_code=201)
def record_finance(kind: str, body: Entry, user_id: User):
    with get_connection() as conn, conn.cursor(row_factory=dict_row) as cur:
        lock_user(cur, user_id)
        cycle = active_cycle(cur, user_id)
        today = today_my()
        if (
            cycle["cycle_id"] != body.cycle_id
            or not cycle["start_date"] <= today < cycle["next_payday"]
        ):
            raise HTTPException(409, "Refresh your pay cycle.")
        if kind == "income":
            cur.execute(
                """INSERT INTO income_entries(user_id,cycle_id,amount,income_type,received_date)
             VALUES(%s,%s,%s,%s,%s)""",
                (user_id, body.cycle_id, body.amount, body.name, today),
            )
        elif kind == "goal":
            if body.target_date and body.target_date < today:
                raise HTTPException(422, "Choose a future target date.")
            cur.execute(
                """INSERT INTO savings_goals(user_id,goal_name,target_amount,target_date)
              VALUES(%s,%s,%s,%s)""",
                (user_id, body.name, body.amount, body.target_date),
            )
        elif kind in ("deposit", "withdrawal"):
            cur.execute(
                "SELECT saved FROM v_savings_progress WHERE goal_id=%s AND user_id=%s",
                (body.goal_id, user_id),
            )
            goal = cur.fetchone()
            if not goal or kind == "withdrawal" and body.amount > goal["saved"]:
                raise HTTPException(409, "Check the goal and its available savings.")
            cur.execute(
                """INSERT INTO savings_transactions(user_id,cycle_id,goal_id,amount,transaction_type,transaction_date)
              VALUES(%s,%s,%s,%s,%s,%s)""",
                (user_id, body.cycle_id, body.goal_id, body.amount, kind, today),
            )
        else:
            raise HTTPException(404, "Unknown entry type.")
    return {"saved": True}


@router.patch("/insights/feed/{item}")
def dismiss(item: int, user_id: User):
    with get_connection() as conn:
        if not conn.execute(
            """UPDATE user_insights SET is_dismissed=true
            WHERE user_id=%s AND insight_id=%s AND priority>2""",
            (user_id, item),
        ).rowcount:
            raise HTTPException(404, "Recommendation unavailable.")
    return {"dismissed": True}


@router.get("/savings/goals")
def list_goals(user_id: User):
    with get_connection() as conn, conn.cursor(row_factory=dict_row) as cur:
        return {"goals": analytics.goals(cur, user_id)}


@router.get("/forecast")
def forecast(user_id: User):
    return {"forecast": insights(user_id)["forecast"]}


@router.get("/insights/{report}")
def report_data(report: str, user_id: User):
    fields = {
        "cashflow": ["months"],
        "spending": ["routine", "by_category", "activity"],
        "savings": ["goals", "growth"],
        "feed": ["feed"],
    }
    if report not in fields:
        raise HTTPException(404, "Unknown report.")
    data = insights(user_id)
    return {key: data.get(key, []) for key in fields[report]}


@router.post("/forecast/simulate")
def simulate(user_id: User, daily_cut: int = 0, purchase: int = 0):
    if min(daily_cut, purchase) < 0:
        raise HTTPException(422, "Use nonnegative sen.")
    with get_connection() as conn, conn.cursor(row_factory=dict_row) as cur:
        lock_user(cur, user_id)
        plan = dashboard(cur, user_id, active_cycle(cur, user_id))
        f = plan.get("forecast")
        if not f:
            return {"projection": []}
        delta = -purchase
        points = []
        for day in f["daily_projection"]:
            delta += min(day["spend_cents"], daily_cut)
            points.append(day["balance_cents"] + delta)
        return {"projection": points}
