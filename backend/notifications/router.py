"""Authenticated notification endpoints shared by versioned and legacy URLs."""

from datetime import time
from typing import Annotated

from auth.database import get_connection
from auth.security import get_current_user_id
from fastapi import APIRouter, BackgroundTasks, Depends, HTTPException
from psycopg.rows import dict_row
from psycopg.types.json import Jsonb
from pydantic import BaseModel, ConfigDict, Field, model_validator

from .service import generate_alerts, send_push

router = APIRouter(prefix="/notifications", tags=["Notifications"])


def owner(user_id: int, current: Annotated[int, Depends(get_current_user_id)]) -> int:
    if user_id != current:
        raise HTTPException(403, "This account does not match your session.")
    return current


Account = Annotated[int, Depends(owner)]


class Preferences(BaseModel):
    enabled: bool = True
    weekly: bool = False
    monthly: bool = False
    savings: bool = False
    summary_time: str = Field(
        default="09:00", pattern=r"^([01][0-9]|2[0-3]):[0-5][0-9]$"
    )
    warning_percent: int = Field(default=80, ge=1, le=100)
    bill_days: int = Field(default=3, ge=0, le=30)
    low_balance_rm: int = Field(default=0, ge=0, le=1000000)
    limit: bool = True
    bills: bool = True
    forecast: bool = True
    anomaly: bool = True
    quiet_start: time | None = None
    quiet_end: time | None = None

    @model_validator(mode="after")
    def validate_window(self):
        if (self.quiet_start is None) != (self.quiet_end is None):
            raise ValueError("Provide both quiet hours or clear both.")
        if any(t and t.tzinfo for t in (self.quiet_start, self.quiet_end)):
            raise ValueError("Use Malaysia local time.")
        return self


class Device(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True)
    fid: str = Field(min_length=1, max_length=256)


class LegacyToken(BaseModel):
    fcm_token: str | None = Field(min_length=1, max_length=4096)


@router.get("/{user_id}")
def history(uid: Account):
    with get_connection() as conn, conn.cursor(row_factory=dict_row) as cur:
        cur.execute(
            """SELECT id,type,priority,message,sent_at,read_at FROM notifications
               WHERE user_id=%s ORDER BY sent_at DESC, id DESC LIMIT 50""",
            (uid,),
        )
        return cur.fetchall()


@router.get("/{user_id}/prefs")
def preferences(uid: Account):
    with get_connection() as conn:
        row = conn.execute(
            "SELECT notif_prefs,quiet_start,quiet_end FROM notification_preferences WHERE user_id=%s",
            (uid,),
        ).fetchone()
    if not row:
        return Preferences()
    return Preferences(**row[0], quiet_start=row[1], quiet_end=row[2])


@router.put("/{user_id}/prefs")
def update_preferences(uid: Account, payload: Preferences):
    flags = payload.model_dump(exclude={"quiet_start", "quiet_end"}, exclude_unset=True)
    change_window = bool({"quiet_start", "quiet_end"} & payload.model_fields_set)
    with get_connection() as conn:
        conn.execute(
            """INSERT INTO notification_preferences(user_id,notif_prefs,quiet_start,quiet_end)
               VALUES (%s,%s,%s,%s)
               ON CONFLICT(user_id) DO UPDATE SET
                 notif_prefs=notification_preferences.notif_prefs || EXCLUDED.notif_prefs,
                 quiet_start=CASE WHEN %s THEN EXCLUDED.quiet_start ELSE notification_preferences.quiet_start END,
                 quiet_end=CASE WHEN %s THEN EXCLUDED.quiet_end ELSE notification_preferences.quiet_end END,
                 updated_at=now()""",
            (
                uid,
                Jsonb(flags),
                payload.quiet_start,
                payload.quiet_end,
                change_window,
                change_window,
            ),
        )
    return {"status": "preferences_updated"}


@router.post("/{user_id}/check")
def check_and_generate_alerts(uid: Account, background: BackgroundTasks):
    result = generate_alerts(uid)
    if result["notifications"]:
        background.add_task(send_push, uid, result["notifications"])
    return result


@router.put("/{user_id}/devices")
def register_device(uid: Account, payload: Device):
    with get_connection() as conn:
        conn.execute(
            """INSERT INTO notification_devices(fid,user_id) VALUES (%s,%s)
               ON CONFLICT(fid) DO UPDATE SET user_id=EXCLUDED.user_id,updated_at=now()""",
            (payload.fid, uid),
        )
    return {"status": "registered"}


@router.delete("/{user_id}/devices")
def unlink_device(uid: Account, payload: Device):
    with get_connection() as conn:
        conn.execute(
            "DELETE FROM notification_devices WHERE fid=%s AND user_id=%s",
            (payload.fid, uid),
        )
    return {"status": "unlinked"}


@router.post("/{user_id}/fcm-token")
def save_fcm_token(uid: Account, payload: LegacyToken):
    with get_connection() as conn:
        conn.execute(
            """INSERT INTO notification_preferences(user_id,fcm_token) VALUES (%s,%s)
               ON CONFLICT(user_id) DO UPDATE SET fcm_token=EXCLUDED.fcm_token,updated_at=now()""",
            (uid, payload.fcm_token),
        )
    return {"status": "token_saved"}
