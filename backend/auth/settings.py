import csv
import json
from datetime import date
from decimal import Decimal, InvalidOperation
from io import StringIO
from typing import Literal
from uuid import UUID

import pyotp
from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field
from profiling.router import User, today_my, lock_user
from psycopg.rows import dict_row

from . import router as auth
from .factors import cipher, decrypt, check_code
from .security import verify_password

router = APIRouter(prefix="/api/v1/settings")


class Confirm(BaseModel):
    password: str = Field(min_length=1, max_length=72)
    code: str | None = Field(None, pattern=r"^[0-9]{6}$")


def require(cur, uid, body):
    cur.execute(
        "SELECT password_hash,otp_secret,otp_pending FROM app_user WHERE user_id=%s FOR UPDATE",
        (uid,),
    )
    user = cur.fetchone()
    if not user or not verify_password(body.password, user["password_hash"]):
        raise HTTPException(403, "Check your password.")
    return user


@router.post("/factor/{action}")
def factor(
    action: Literal["start", "enable", "disable"],
    body: Confirm,
    uid: User,
    request: Request,
):
    with auth.get_connection() as db, db.cursor(row_factory=dict_row) as cur:
        user = require(cur, uid, body)
        if bool(user["otp_secret"]) != (action == "disable"):
            raise HTTPException(409, "Refresh your account.")
        if action == "start":
            key = pyotp.random_base32()
            cur.execute(
                "UPDATE app_user SET otp_pending=%s WHERE user_id=%s",
                (cipher().encrypt(key.encode()).decode(), uid),
            )
            return {"key": key}
        token = user["otp_secret"] or user["otp_pending"]
        if not token:
            raise HTTPException(422, "Start setup first.")
        with db.cursor() as raw:
            check_code(raw, uid, token, body.code)
        cur.execute(
            "UPDATE app_user SET otp_secret=%s,otp_pending=NULL WHERE user_id=%s",
            (token if action == "enable" else None, uid),
        )
        cur.execute(
            "DELETE FROM app_session WHERE user_id=%s AND id<>%s",
            (uid, request.state.sid),
        )
    return {"ok": True}


@router.get("/sessions")
def sessions(uid: User, request: Request):
    with auth.get_connection() as db:
        rows = db.execute(
            "SELECT id,created_at FROM app_session WHERE user_id=%s AND expires_at>now() ORDER BY created_at DESC",
            (uid,),
        )
        return {
            "items": [
                dict(id=sid, created=created, current=str(sid) == request.state.sid)
                for sid, created in rows
            ]
        }


@router.delete("/sessions/{sid}")
def revoke(sid: UUID, uid: User):
    with auth.get_connection() as db:
        db.execute("DELETE FROM app_session WHERE id=%s AND user_id=%s", (sid, uid))
    return {"ok": True}


@router.post("/logout")
def logout(uid: User, request: Request):
    return revoke(UUID(request.state.sid), uid)


class Note(BaseModel):
    message: str = Field(min_length=1, max_length=2000)


@router.post("/feedback")
def feedback(uid: User, body: Note):
    if not body.message.strip():
        raise HTTPException(422)
    with auth.get_connection() as db:
        db.execute(
            "INSERT INTO feedback(user_id,message) VALUES(%s,%s)",
            (uid, body.message.strip()),
        )
    return {"ok": True}


class Category(BaseModel):
    category_id: int | None = None
    name: str = Field(min_length=1, max_length=50)
    icon: int = Field(default=0, ge=0, le=5)
    colour: int = Field(default=0, ge=0, le=5)
    archived: bool = False


@router.get("/categories")
def categories(uid: User):
    with auth.get_connection() as db, db.cursor(row_factory=dict_row) as cur:
        cur.execute(
            "SELECT category_id,name,icon,colour,archived FROM category WHERE user_id=%s ORDER BY archived,lower(name)",
            (uid,),
        )
        return {"items": cur.fetchall()}


@router.post("/categories")
def category(uid: User, body: Category):
    name = body.name.strip()
    if not name:
        raise HTTPException(422)
    with auth.get_connection() as db, db.cursor() as cur:
        lock_user(cur, uid)
        cur.execute(
            "SELECT 1 FROM category WHERE user_id=%s AND lower(name)=lower(%s) AND category_id<>%s",
            (uid, name, body.category_id or -1),
        )
        if cur.fetchone():
            raise HTTPException(409, "Duplicate category.")
        values = (name, body.icon, body.colour, body.archived, uid)
        if body.category_id is None:
            cur.execute(
                "INSERT INTO category(name,icon,colour,archived,user_id) VALUES(%s,%s,%s,%s,%s)",
                values,
            )
        else:
            cur.execute(
                "UPDATE category SET name=%s,icon=%s,colour=%s,archived=%s WHERE user_id=%s AND category_id=%s",
                (*values, body.category_id),
            )
            if not cur.rowcount:
                raise HTTPException(404)
    return {"ok": True}


def clear(cur, uid, history=False):
    cur.execute("SELECT to_regclass('v_savings_progress') IS NOT NULL AS ready")
    if cur.fetchone()["ready"]:
        for table in ["user_insights", "income_entries", "savings_transactions"]:
            cur.execute(f"DELETE FROM {table} WHERE user_id=%s", (uid,))
        if not history:
            cur.execute("DELETE FROM savings_goals WHERE user_id=%s", (uid,))
    for table in [
        "expense",
        "receipt_imports",
        "user_profile",
        "forecasts",
        "notifications",
    ]:
        cur.execute(f"DELETE FROM {table} WHERE user_id=%s", (uid,))
    if history:
        cur.execute(
            """UPDATE bill b SET is_active='Y',next_due_date=p.first_due
          FROM (SELECT bill_id,min(due_date) AS first_due FROM bill_payment
          WHERE status='PAID' GROUP BY bill_id) p
          WHERE b.bill_id=p.bill_id AND b.user_id=%s""",
            (uid,),
        )
        cur.execute(
            "UPDATE bill_payment SET status='UNPAID',paid_on=NULL WHERE bill_id IN (SELECT bill_id FROM bill WHERE user_id=%s)",
            (uid,),
        )
        return
    cur.execute(
        "DELETE FROM bill_payment WHERE bill_id IN (SELECT bill_id FROM bill WHERE user_id=%s)",
        (uid,),
    )
    for table in ["bill", "category", "pay_cycle"]:
        cur.execute(f"DELETE FROM {table} WHERE user_id=%s", (uid,))


class Removal(Confirm):
    confirm: Literal["history", "reset", "account"]


@router.post("/erase")
def erase(uid: User, body: Removal):
    with auth.get_connection() as db, db.cursor(row_factory=dict_row) as cur:
        user = require(cur, uid, body)
        if user["otp_secret"]:
            with db.cursor() as raw:
                check_code(raw, uid, user["otp_secret"], body.code)
        clear(cur, uid, body.confirm == "history")
        if body.confirm == "account":
            cur.execute("DELETE FROM app_user WHERE user_id=%s", (uid,))
    return {"ok": True}


# Only these server-defined columns travel in the authenticated backup.
fields = {
    "pay_cycle": "income_amount,opening_balance,protected_savings,buffer_pct,start_date,next_payday,is_active",
    "category": "name,icon,colour,archived",
    "bill": "name,is_active,amount,frequency,next_due_date",
    "bill_payment": "bill_id,due_date,amount,status,paid_on",
    "expense": "cycle_id,category_id,expense_date,amount,source,merchant,payment_method",
    "receipt_imports": "fingerprint",
}


def backup_fields(cur):
    cur.execute("SELECT to_regclass('v_savings_progress') IS NOT NULL AS ready")
    if not cur.fetchone()["ready"]:
        return fields
    return {
        **fields,
        "expense": fields["expense"]
        + ",exclude_from_forecast,is_recurring,is_exceptional",
        "income_entries": "cycle_id,amount,income_type,received_date,description,source",
        "savings_goals": "goal_name,target_amount,target_date,status",
        "savings_transactions": "goal_id,cycle_id,amount,transaction_type,transaction_date",
    }


ids = {
    "savings_goals": "goal_id",
    "pay_cycle": "cycle_id",
    "category": "category_id",
    "bill": "bill_id",
}


@router.post("/backup")
def backup(uid: User, body: Confirm):
    data = {"owner": uid, "date": str(today_my()), "version": 1}
    with auth.get_connection() as db, db.cursor(row_factory=dict_row) as cur:
        cur.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ")
        require(cur, uid, body)
        for table, columns in backup_fields(cur).items():
            if table in ids:
                columns = ids[table] + "," + columns
            where = (
                "bill_id IN (SELECT bill_id FROM bill WHERE user_id=%s)"
                if table == "bill_payment"
                else "user_id=%s"
            )
            cur.execute(f"SELECT {columns} FROM {table} WHERE {where}", (uid,))
            data[table] = cur.fetchall()
    result = cipher().encrypt(json.dumps(data, default=str).encode()).decode()
    if len(result) > 12000000:
        raise HTTPException(413)
    return {"file": result}


class Restore(BaseModel):
    file: str = Field(max_length=12000000)
    approval: Confirm | None = None


@router.post("/restore")
def restore(uid: User, body: Restore):
    try:
        data = json.loads(decrypt(body.file))
    except ValueError:
        raise HTTPException(422)
    if (
        not isinstance(data, dict)
        or data.get("version") != 1
        or data.get("owner") != uid
    ):
        raise HTTPException(403)
    summary = {
        "date": data["date"],
        "expenses": len(data["expense"]),
        "cycles": len(data["pay_cycle"]),
        "bills": len(data["bill"]),
    }
    if not body.approval:
        return summary
    with auth.get_connection() as db, db.cursor(row_factory=dict_row) as cur:
        user = require(cur, uid, body.approval)
        if user["otp_secret"]:
            with db.cursor() as raw:
                check_code(raw, uid, user["otp_secret"], body.approval.code)
        clear(cur, uid)
        mapping = {key: {} for key in ids.values()}
        for table, columns in backup_fields(cur).items():
            names = columns.split(",")
            if table != "bill_payment":
                names.append("user_id")
            statement = f"INSERT INTO {table} ({','.join(names)}) VALUES ({','.join(['%s'] * len(names))})"
            if table in ids:
                statement += " RETURNING " + ids[table]
            for row in data.get(table, []):
                if table == "expense":
                    for flag in (
                        "exclude_from_forecast",
                        "is_recurring",
                        "is_exceptional",
                    ):
                        row.setdefault(flag, False)
                row["user_id"] = uid
                for key in names:
                    if key in mapping and row[key] is not None:
                        if key == "category_id" and row[key] not in mapping[key]:
                            cur.execute(
                                "SELECT 1 FROM category WHERE category_id=%s AND user_id IS NULL",
                                (row[key],),
                            )
                            if not cur.fetchone():
                                raise HTTPException(422)
                        else:
                            row[key] = mapping[key][row[key]]
                cur.execute(statement, tuple(row[key] for key in names))
                if table in ids:
                    key = ids[table]
                    mapping[key][row[key]] = cur.fetchone()[key]
    return summary


class ImportFile(BaseModel):
    file: str = Field(max_length=1000000)
    confirm: bool = False
    cycle_id: int


@router.post("/import")
def import_csv(uid: User, body: ImportFile):
    with auth.get_connection() as db, db.cursor(row_factory=dict_row) as cur:
        lock_user(cur, uid)
        cur.execute(
            "SELECT start_date,next_payday FROM pay_cycle WHERE user_id=%s AND cycle_id=%s AND is_active='Y'",
            (uid, body.cycle_id),
        )
        cycle = cur.fetchone()
        today = today_my()
        if not cycle or not cycle["start_date"] <= today < cycle["next_payday"]:
            raise HTTPException(409)
        cur.execute(
            """SELECT e.expense_date,e.amount,c.name,e.merchant FROM expense e LEFT JOIN category c USING(category_id)
          WHERE e.user_id=%s AND e.cycle_id=%s""",
            (uid, body.cycle_id),
        )
        known = {
            (
                r["expense_date"],
                r["amount"],
                (r["name"] or "Other").casefold(),
                r["merchant"] or "",
            )
            for r in cur
        }
        rows = []
        skipped = 0
        try:
            reader = csv.DictReader(StringIO(body.file.lstrip("\ufeff")))
            if not {"Date", "MYR", "Category"}.issubset(reader.fieldnames or []):
                raise ValueError()
            for index, row in enumerate(reader):
                if index >= 2000:
                    raise HTTPException(413)
                day = date.fromisoformat(row["Date"])
                amount = Decimal(row["MYR"])
                name = (row["Category"] or "Other").strip()
                merchant = (row.get("Merchant") or "").strip()
                if (
                    not amount.is_finite()
                    or not 0 < amount < 100000000
                    or amount.as_tuple().exponent < -2
                    or not name
                    or len(name) > 50
                    or len(merchant) > 200
                ):
                    raise ValueError()
                key = (day, amount, name.casefold(), merchant)
                if (
                    key in known
                    or not cycle["start_date"] <= day <= today
                    or row.get("Source") == "BILL"
                ):
                    skipped += 1
                    continue
                known.add(key)
                rows.append((day, amount, name, merchant))
        except (csv.Error, InvalidOperation, ValueError, TypeError):
            raise HTTPException(422, "Invalid CSV.")
        if body.confirm:
            from budget.router import record

            for day, amount, name, merchant in rows:
                record(
                    cur,
                    uid,
                    {"cycle_id": body.cycle_id},
                    day,
                    amount,
                    name,
                    "CSV",
                    merchant=merchant or None,
                )
        return {
            "count": len(rows),
            "skipped": skipped,
            "total": str(sum(r[1] for r in rows)),
            "preview": [f"{d} · {n} · RM {a}" for d, a, n, _ in rows[:5]],
        }
