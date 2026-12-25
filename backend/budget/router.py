"""Budget writes share the profile's account lock and pay cycle."""

from datetime import date, timedelta
from typing import Annotated, Literal

from fastapi import APIRouter, Depends, HTTPException
from profiling import router as profile
from profiling.insights import cents
from psycopg.rows import dict_row
from pydantic import BaseModel, ConfigDict, Field

from .schedule import recurring_category, schedule

router = APIRouter(prefix="/api/v1/budget", tags=["budget"])


class Action(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    cycle_id: int = Field(gt=0)


class Recurrence(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    name: str = Field(min_length=1, max_length=100)
    frequency: Literal["WEEKLY", "MONTHLY", "YEARLY"]


class Expense(Action):
    recurring: Recurrence | None = None
    is_exceptional: bool = False
    payment_method: str | None = Field(default=None, max_length=40)
    amount: profile.Money = Field(gt=0)
    category: str = Field(min_length=1, max_length=50)
    expense_date: date | None = None


class ManualExpense(Expense):
    merchant: str | None = Field(default=None, max_length=100)
    request_id: str | None = Field(default=None, pattern=r"^[0-9a-f]{32}$")


class Income(Action):
    amount: profile.Money = Field(gt=0)
    received_on: date
    payer: str = Field(min_length=1, max_length=60)
    fingerprint: str | None = Field(default=None, pattern=r"^[a-f0-9]{64}$")


class Bill(Action):
    category: str = Field(default="Bills", min_length=1, max_length=50)
    amount: profile.Money = Field(gt=0)
    name: str = Field(min_length=1, max_length=100)
    due_date: date
    frequency: Literal["ONCE", "WEEKLY", "MONTHLY", "YEARLY"] = "ONCE"


class Payment(Action):
    due_date: date


def session(user_id: profile.User):
    with profile.get_connection() as conn, conn.cursor(row_factory=dict_row) as cur:
        profile.lock_user(cur, user_id)
        cycle = profile.active_cycle(cur, user_id)
        today = profile.today_my()
        if not cycle["start_date"] <= today < cycle["next_payday"]:
            raise HTTPException(409, "Start a new cycle.")
        yield cur, user_id, cycle, today


Session = Annotated[tuple, Depends(session, scope="function")]


def check(body, cycle):
    if body.cycle_id != cycle["cycle_id"]:
        raise HTTPException(409, "Refresh the active cycle.")


def record(
    cur,
    uid,
    cycle,
    day,
    amount,
    category,
    source,
    merchant=None,
    payment_method=None,
    is_exceptional=False,
    request_id=None,
):
    cur.execute(
        """SELECT category_id,archived FROM category WHERE (user_id=%s OR user_id IS NULL)
        AND lower(name)=lower(%s) ORDER BY user_id NULLS LAST,category_id LIMIT 1""",
        (uid, category),
    )
    row = cur.fetchone()
    if row and row["archived"] and source == "BILL":
        # A deliberately archived personal label must not block bill payments.
        row = {"category_id": None}
    if row and row.get("archived"):
        raise HTTPException(422, "Choose an active category.")
    if not row:
        cur.execute(
            "INSERT INTO category(user_id,name) VALUES(%s,%s) RETURNING category_id",
            (uid, category),
        )
        row = cur.fetchone()
    values = (
        uid,
        cycle["cycle_id"],
        day,
        amount,
        row["category_id"],
        source,
        payment_method,
    )
    if request_id:
        cur.execute(
            """INSERT INTO expense(user_id,cycle_id,expense_date,amount,category_id,source,
                   payment_method,merchant,is_exceptional,request_id)
               VALUES(%s,%s,%s,%s,%s,%s,%s,%s,%s,%s) RETURNING expense_id""",
            (*values, merchant, is_exceptional, request_id),
        )
        expense_id = cur.fetchone()["expense_id"]
        cur.execute("DELETE FROM user_profile WHERE user_id=%s", (uid,))
        return {"expense_id": expense_id, "amount_cents": cents(amount)}
    if is_exceptional:
        cur.execute(
            """INSERT INTO expense(user_id,cycle_id,expense_date,amount,category_id,source,payment_method,merchant,is_exceptional)
            VALUES(%s,%s,%s,%s,%s,%s,%s,%s,true)""",
            (*values, merchant),
        )
    elif merchant:
        cur.execute(
            """INSERT INTO expense(user_id,cycle_id,expense_date,amount,category_id,source,payment_method,merchant)
            VALUES (%s,%s,%s,%s,%s,%s,%s,%s)""",
            (*values, merchant),
        )
    else:
        cur.execute(
            """INSERT INTO expense(user_id,cycle_id,expense_date,amount,category_id,source,payment_method)
            VALUES (%s,%s,%s,%s,%s,%s,%s)""",
            values,
        )
    cur.execute("DELETE FROM user_profile WHERE user_id=%s", (uid,))
    return {"amount_cents": cents(amount)}


@router.get("/limit")
def limit(db: Session):
    cur, uid, cycle, _ = db
    return profile.dashboard(cur, uid, cycle)


@router.get("/bills")
def bills(db: Session):
    return {"bills": limit(db)["upcoming_bills"]}


def track_paid(cur, uid, cycle, day, amount, category, plan):
    """Called under the account lock, in the same transaction as the expense."""
    if not recurring_category(category):
        raise HTTPException(422, "Choose Bills & Utilities or Subscriptions.")
    cur.execute(
        """SELECT bill_id,frequency FROM bill WHERE user_id=%s AND is_active='Y'
           AND lower(trim(name))=lower(%s) AND frequency <> 'ONCE'""",
        (uid, plan.name),
    )
    matches = cur.fetchall()
    if len(matches) > 1 or (matches and matches[0]["frequency"] != plan.frequency):
        raise HTTPException(422, "Check the existing bill name and frequency.")
    if matches:
        bill = matches[0]["bill_id"]
    else:
        cur.execute(
            """INSERT INTO bill(user_id,name,amount,frequency,next_due_date,is_active,category_name)
               VALUES(%s,%s,%s,%s,%s,'Y',%s) RETURNING bill_id""",
            (uid, plan.name, amount, plan.frequency, day, category),
        )
        bill = cur.fetchone()["bill_id"]
    schedule(cur, uid, cycle["next_payday"])
    # Include paid dates when matching so a duplicate cannot pay next month.
    cur.execute(
        """SELECT due_date,status FROM bill_payment WHERE bill_id=%s
           ORDER BY abs(due_date-%s::date),due_date LIMIT 1""", (bill, day),
    )
    nearest = cur.fetchone()
    window = {"WEEKLY": 3, "MONTHLY": 14, "YEARLY": 31}[plan.frequency]
    if not nearest or abs((nearest["due_date"] - day).days) > window:
        raise HTTPException(422, "No nearby bill date. Check the bill or save as one-off.")
    if nearest["status"] != "UNPAID":
        raise HTTPException(422, "This bill occurrence is already paid.")
    due = nearest["due_date"]
    cur.execute(
        """UPDATE bill_payment SET status='PAID',paid_on=%s,amount=%s
           WHERE bill_id=%s AND due_date=%s""", (day, amount, bill, due),
    )
    # Early payment of the first date after payday still needs a successor.
    schedule(cur, uid, max(cycle["next_payday"], due + timedelta(days=1)))
    cur.execute(
        """UPDATE bill_payment SET amount=%s WHERE bill_id=%s AND due_date>%s
           AND status='UNPAID'""", (amount, bill, due),
    )
    cur.execute(
        """UPDATE bill SET amount=%s,category_name=%s,next_due_date=(
           SELECT min(due_date) FROM bill_payment WHERE bill_id=%s AND status='UNPAID')
           WHERE bill_id=%s AND user_id=%s""", (amount, category, bill, bill, uid),
    )


class LinkExpense(Action):
    recurring: Recurrence


@router.post("/expenses/{expense_id}/track")
def link_expense(expense_id: int, body: LinkExpense, db: Session):
    cur, uid, cycle, _ = db
    check(body, cycle)
    cur.execute(
        """SELECT e.amount,e.expense_date,c.name AS category FROM expense e
           JOIN category c USING(category_id) WHERE e.expense_id=%s AND e.user_id=%s
           AND e.cycle_id=%s AND e.source IN ('MANUAL','GMAIL') FOR UPDATE OF e""",
        (expense_id, uid, body.cycle_id),
    )
    row = cur.fetchone()
    if not row:
        raise HTTPException(409, "No matching unlinked expense.")
    track_paid(cur, uid, cycle, row["expense_date"], row["amount"], row["category"], body.recurring)
    cur.execute("UPDATE expense SET source='BILL',merchant=%s WHERE expense_id=%s AND user_id=%s",
                (body.recurring.name, expense_id, uid))
    cur.execute("DELETE FROM user_profile WHERE user_id=%s", (uid,))
    return {"expense_id": expense_id}


@router.post("/expenses", status_code=201)
def expense(body: ManualExpense, db: Session):
    cur, uid, cycle, today = db
    check(body, cycle)
    # The account lock in session serializes concurrent retries. No photo
    # metadata is needed to recover a committed financial transaction.
    key = body.request_id if isinstance(body, ManualExpense) else None
    if key:
        cur.execute(
            """SELECT e.expense_id,e.cycle_id,e.amount,e.expense_date,e.merchant,
                      e.payment_method,e.is_exceptional,c.name AS category
               FROM expense e LEFT JOIN category c USING(category_id)
               WHERE e.user_id=%s AND e.request_id=%s""", (uid, key),
        )
        prior = cur.fetchone()
        if prior:
            if any(prior[k] != getattr(body, k) for k in (
                "cycle_id", "amount", "merchant", "payment_method", "is_exceptional"
            )) or (body.expense_date and prior["expense_date"] != body.expense_date) or (
                prior["category"] or ""
            ).lower() != body.category.lower():
                raise HTTPException(409, "Expense already saved with different details.")
            return {"expense_id": prior["expense_id"], "amount_cents": cents(prior["amount"])}
    day = body.expense_date or today
    if not cycle["start_date"] <= day <= today:
        raise HTTPException(422, "Use a date in this cycle through today.")
    if body.recurring:
        track_paid(cur, uid, cycle, day, body.amount, body.category, body.recurring)
    return record(
        cur,
        uid,
        cycle,
        day,
        body.amount,
        body.category,
        "BILL" if body.recurring else "GMAIL" if isinstance(body, Receipt) else "MANUAL",
        payment_method=body.payment_method,
        is_exceptional=body.is_exceptional,
        merchant=body.merchant if isinstance(body, ManualExpense) else (body.recurring.name if body.recurring else None),
        request_id=key,
    )


@router.post("/bills", status_code=201)
def add_bill(body: Bill, db: Session):
    cur, uid, cycle, today = db
    check(body, cycle)
    if not today <= body.due_date < cycle["next_payday"]:
        raise HTTPException(422, "Choose today through the day before payday.")
    cur.execute(
        """INSERT INTO bill(user_id,name,amount,frequency,next_due_date,is_active,category_name)
        VALUES(%s,%s,%s,%s,%s,'Y',%s) RETURNING bill_id""",
        (uid, body.name, body.amount, body.frequency, body.due_date, body.category),
    )
    item = cur.fetchone()
    schedule(cur, uid, cycle["next_payday"])
    return item


@router.post("/bills/{bill_id}/pay")
def pay(bill_id: int, body: Payment, db: Session):
    cur, uid, cycle, today = db
    check(body, cycle)
    cur.execute(
        """UPDATE bill_payment p SET status='PAID',paid_on=%s FROM bill b
        WHERE b.user_id=%s AND b.bill_id=%s AND b.is_active='Y' AND p.bill_id=b.bill_id
        AND p.due_date=%s AND p.due_date<%s AND p.status='UNPAID' RETURNING p.amount,b.category_name""",
        (today, uid, bill_id, body.due_date, cycle["next_payday"]),
    )
    paid = cur.fetchone()
    if not paid:
        raise HTTPException(409, "No matching unpaid occurrence.")
    cur.execute(
        """UPDATE bill SET next_due_date=coalesce(
        (SELECT min(due_date) FROM bill_payment WHERE bill_id=%s AND status='UNPAID'),next_due_date),
        is_active=CASE WHEN frequency='ONCE' THEN 'N' ELSE 'Y' END
        WHERE bill_id=%s AND user_id=%s""",
        (bill_id, bill_id, uid),
    )
    return record(cur, uid, cycle, today, paid["amount"], paid["category_name"], "BILL")


def historical_cycle(cur, uid, day):
    """Use the most recently started matching closed cycle, or no cycle."""
    cur.execute(
        """SELECT cycle_id FROM pay_cycle
           WHERE user_id=%s AND is_active='N' AND start_date<=%s AND next_payday>%s
           ORDER BY start_date DESC,cycle_id DESC LIMIT 1""",
        (uid, day, day),
    )
    row = cur.fetchone()
    return row["cycle_id"] if row else None


class Receipt(Expense):
    fingerprint: str = Field(pattern=r"^[a-f0-9]{64}$")
    expense_date: date


@router.post("/receipts", status_code=201)
def import_reviewed(body: Receipt, db: Session):
    cur, uid, cycle, _ = db
    check(body, cycle)
    claim_receipt(cur, uid, body.fingerprint)
    if body.expense_date < cycle["start_date"]:
        if body.recurring:
            raise HTTPException(422, "Save older receipts without a recurring schedule.")
        history = {"cycle_id": historical_cycle(cur, uid, body.expense_date)}
        return record(cur, uid, history, body.expense_date, body.amount, body.category,
                      "GMAIL", payment_method=body.payment_method,
                      is_exceptional=body.is_exceptional)
    return expense(body, db)


def claim_receipt(cur, uid, fingerprint):
    cur.execute(
        """INSERT INTO receipt_imports(user_id,fingerprint) VALUES (%s,%s)
        ON CONFLICT DO NOTHING RETURNING user_id""",
        (uid, fingerprint),
    )
    if not cur.fetchone():
        raise HTTPException(409, "Receipt already imported.")


class Cancellation(Action):
    fingerprint: str = Field(pattern=r"^[a-f0-9]{64}$")
    name: str = Field(min_length=1, max_length=100)
    amount: profile.Money = Field(gt=0)
    expires_on: date
    bill_id: int | None = Field(default=None, gt=0)


@router.post("/subscriptions/cancellation")
def cancel_subscription(body: Cancellation, db: Session):
    """Preview first. Recheck the exact bill under the account lock on confirmation."""
    cur, uid, cycle, today = db
    check(body, cycle)
    if body.expires_on < today:
        return {"message": "This notice has expired. Check your current subscription in Bills."}
    names = [body.name.lower()]
    if names[0] == "roblox plus":
        names.append("roblox")
    cur.execute(
        """SELECT bill_id,name,next_due_date FROM bill
           WHERE user_id=%s AND is_active='Y' AND frequency='MONTHLY'
             AND lower(trim(name))=ANY(%s) AND amount=%s
             AND lower(trim(category_name)) IN ('subscription','subscriptions')
           FOR UPDATE""", (uid, names, body.amount),
    )
    matches = cur.fetchall()
    if len(matches) != 1:
        return {"message": "No matching active monthly subscription." if not matches
                else "Several bills match. Check Bills before changing tracking."}
    bill = matches[0]
    if body.bill_id is None:
        return bill
    if body.bill_id != bill["bill_id"]:
        return {"message": "The matching bill changed. Check again."}
    cur.execute("SELECT 1 FROM receipt_imports WHERE user_id=%s AND fingerprint=%s",
                (uid, body.fingerprint))
    if cur.fetchone():
        return {"message": "This cancellation was already confirmed."}
    claim_receipt(cur, uid, body.fingerprint)
    cur.execute("UPDATE bill SET is_active='N' WHERE user_id=%s AND bill_id=%s",
                (uid, body.bill_id))
    return {"cancelled": True}


@router.post("/income", status_code=201)
def income(body: Income, db: Session):
    cur, uid, cycle, today = db
    check(body, cycle)
    historical = body.received_on < cycle["start_date"]
    if body.received_on > today or (historical and not body.fingerprint):
        raise HTTPException(422, "Use a date in this cycle through today.")
    if body.fingerprint:
        claim_receipt(cur, uid, body.fingerprint)
    target = historical_cycle(cur, uid, body.received_on) if historical else body.cycle_id
    cur.execute(
        """INSERT INTO income_entries(user_id,cycle_id,received_date,income_type,amount,source)
           VALUES (%s,%s,%s,%s,%s,%s)""",
        (uid, target, body.received_on, body.payer, body.amount,
         "GMAIL" if body.fingerprint else "MANUAL"),
    )
    return {"amount_cents": cents(body.amount)}

@router.get("/expenses/manual")
def manual_history(user_id: profile.User):
    """Account-owned expense references across cycles, including pre-upgrade rows."""
    with profile.get_connection() as conn, conn.cursor(row_factory=dict_row) as cur:
        cur.execute(
            """SELECT e.expense_id,e.expense_date,e.merchant,e.request_id,
                      e.amount,coalesce(c.name,'Other') AS category
               FROM expense e LEFT JOIN category c ON e.category_id=c.category_id
                 AND (c.user_id IS NULL OR c.user_id=e.user_id)
               WHERE e.user_id=%s AND (e.source='MANUAL' OR (e.source='BILL' AND e.request_id IS NOT NULL))
               ORDER BY e.expense_date DESC,e.expense_id DESC""", (user_id,),
        )
        return {"items": cur.fetchall()}
