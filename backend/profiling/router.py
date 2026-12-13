from datetime import date
from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, Field

from auth.database import get_connection
from auth.security import get_current_user_id

router = APIRouter(prefix="/api/v1/profile", tags=["profiling"])


class PayCycleRequest(BaseModel):
    income_amount: float = Field(ge=0)
    opening_balance: float
    protected_savings: float = Field(ge=0, default=0)
    buffer_pct: int = Field(ge=0, le=50, default=10)
    start_date: date
    next_payday: date


@router.post("/cycle", status_code=201)
def create_pay_cycle(
    body: PayCycleRequest,
    user_id: int = Depends(get_current_user_id),
):
    if body.next_payday <= body.start_date:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail="next_payday must be after start_date.",
        )

    with get_connection() as conn:
        with conn.cursor() as cur:
            # Deactivate any existing active cycle first (uq_one_active_cycle)
            cur.execute(
                "UPDATE pay_cycle SET is_active = 'N' WHERE user_id = %s AND is_active = 'Y'",
                (user_id,),
            )
            cur.execute(
                """
                INSERT INTO pay_cycle (
                    user_id, income_amount, start_date, next_payday,
                    opening_balance, protected_savings, buffer_pct, is_active
                )
                VALUES (%s, %s, %s, %s, %s, %s, %s, 'Y')
                RETURNING cycle_id
                """,
                (
                    user_id,
                    body.income_amount,
                    body.start_date,
                    body.next_payday,
                    body.opening_balance,
                    body.protected_savings,
                    body.buffer_pct,
                ),
            )
            cycle_id = int(cur.fetchone()[0])
            conn.commit()

    return {
        "cycle_id": cycle_id,
        "income_amount": body.income_amount,
        "opening_balance": body.opening_balance,
        "protected_savings": body.protected_savings,
        "buffer_pct": body.buffer_pct,
        "start_date": body.start_date.isoformat(),
        "next_payday": body.next_payday.isoformat(),
    }


@router.get("/cycle/active")
def get_active_cycle(user_id: int = Depends(get_current_user_id)):
    with get_connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT cycle_id, income_amount, opening_balance,
                       protected_savings, buffer_pct, start_date, next_payday
                FROM pay_cycle
                WHERE user_id = %s AND is_active = 'Y'
                """,
                (user_id,),
            )
            row = cur.fetchone()

    if row is None:
        raise HTTPException(status_code=404, detail="No active pay cycle found.")

    return {
        "cycle_id": int(row[0]),
        "income_amount": float(row[1]),
        "opening_balance": float(row[2]),
        "protected_savings": float(row[3]),
        "buffer_pct": int(row[4]),
        "start_date": row[5].isoformat(),
        "next_payday": row[6].isoformat(),
    }