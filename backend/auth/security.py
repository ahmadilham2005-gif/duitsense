"""Password hashing and JWT tokens.

Other modules (budget, forecasting, notifications) protect their endpoints with:

    from auth.security import get_current_user_id

    @router.get("/limit/today")
    def today_limit(user_id: int = Depends(get_current_user_id)):
        ...
"""

import os
from datetime import datetime, timedelta, timezone
from typing import Annotated

import bcrypt
import jwt
from dotenv import load_dotenv
from fastapi import Request, Depends, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

load_dotenv()

JWT_SECRET = os.getenv("JWT_SECRET", "")
JWT_ALGORITHM = "HS256"
TOKEN_LIFETIME = timedelta(days=7)

_bearer = HTTPBearer(auto_error=False)


def hash_password(password: str) -> str:
    return bcrypt.hashpw(password.encode("utf-8"), bcrypt.gensalt()).decode("utf-8")


def verify_password(password: str, password_hash: str) -> bool:
    try:
        return bcrypt.checkpw(password.encode("utf-8"), password_hash.encode("utf-8"))
    except ValueError:
        return False


def create_token(user_id: int, sid: str) -> str:
    if not JWT_SECRET:
        raise RuntimeError("JWT_SECRET is not set in .env")
    payload = {
        "sub": str(user_id),
        "sid": sid,
        "exp": datetime.now(timezone.utc) + TOKEN_LIFETIME,
    }
    return jwt.encode(payload, JWT_SECRET, algorithm=JWT_ALGORITHM)


def get_current_user_id(
    request: Request,
    creds: Annotated[HTTPAuthorizationCredentials | None, Depends(_bearer)],
) -> int:
    """Reads 'Authorization: Bearer <token>' and returns the user_id."""
    unauthorized = HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail="Please log in again.",
    )
    if creds is None or not JWT_SECRET:
        raise unauthorized
    try:
        payload = jwt.decode(
            creds.credentials,
            JWT_SECRET,
            algorithms=[JWT_ALGORITHM],
            options={"require": ["exp", "sub"]},
        )
        from .router import get_connection

        uid = int(payload["sub"])
        sid = payload["sid"]
        with get_connection() as db:
            if not db.execute(
                "SELECT 1 FROM app_session WHERE id=%s AND user_id=%s AND expires_at>now()",
                (sid, uid),
            ).fetchone():
                raise unauthorized
        request.state.sid = sid
        return uid
    except (jwt.PyJWTError, KeyError, ValueError):
        raise unauthorized
