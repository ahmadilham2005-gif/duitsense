"""Budget writes share the profile's account lock and pay cycle."""

from datetime import date
from typing import Annotated, Literal

from fastapi import APIRouter, Depends, HTTPException
from profiling import router as profile
from profiling.insights import cents
from psycopg.rows import dict_row
from pydantic import BaseModel, ConfigDict, Field

from .schedule import schedule

router = APIRouter(prefix="/api/v1/budget", tags=["budget"])


class Action(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    cycle_id: int = Field(gt=0)


class Expense(Action):
    is_exceptional: bool = False
    payment_method: str | None = Field(default=None, max_length=40)
    amount: profile.Money = Field(gt=0)
    category: str = Field(min_length=1, max_length=50)
    expense_date: date | None = None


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


@router.post("/expenses", status_code=201)
def expense(body: Expense, db: Session):
    cur, uid, cycle, today = db
    check(body, cycle)
    day = body.expense_date or today
    if not cycle["start_date"] <= day <= today:
        raise HTTPException(422, "Use a date in this cycle through today.")
    return record(
        cur,
        uid,
        cycle,
        day,
        body.amount,
        body.category,
        "GMAIL" if isinstance(body, Receipt) else "MANUAL",
        payment_method=body.payment_method,
        is_exceptional=body.is_exceptional,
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


class Receipt(Expense):
    fingerprint: str = Field(pattern=r"^[a-f0-9]{64}$")
    expense_date: date


@router.post("/receipts", status_code=201)
def import_reviewed(body: Receipt, db: Session):
    cur, uid, cycle, _ = db
    check(body, cycle)
    claim_receipt(cur, uid, body.fingerprint)
    return expense(body, db)


def claim_receipt(cur, uid, fingerprint):
    cur.execute(
        """INSERT INTO receipt_imports(user_id,fingerprint) VALUES (%s,%s)
        ON CONFLICT DO NOTHING RETURNING user_id""",
        (uid, fingerprint),
    )
    if not cur.fetchone():
        raise HTTPException(409, "Receipt already imported.")


@router.post("/income", status_code=201)
def income(body: Income, db: Session):
    cur, uid, cycle, today = db
    check(body, cycle)
    if not cycle["start_date"] <= body.received_on <= today:
        raise HTTPException(422, "Use a date in this cycle through today.")
    if body.fingerprint:
        claim_receipt(cur, uid, body.fingerprint)
    cur.execute(
        """INSERT INTO income_entries(user_id,cycle_id,received_date,income_type,amount,source)
           VALUES (%s,%s,%s,%s,%s,%s)""",
        (uid, body.cycle_id, body.received_on, body.payer, body.amount,
         "GMAIL" if body.fingerprint else "MANUAL"),
    )
    return {"amount_cents": cents(body.amount)}
