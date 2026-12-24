import psycopg
from .factors import issue, thumbnail, check_code
from fastapi import Request, APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, EmailStr, Field, field_validator

from .database import get_connection
from .security import (
    get_current_user_id,
    hash_password,
    verify_password,
)

router = APIRouter(prefix="/api/v1/auth", tags=["auth"])


class LoginRequest(BaseModel):
    code: str | None = Field(default=None, pattern=r"^[0-9]{6}$")
    email: EmailStr
    password: str = Field(min_length=1, max_length=72)

    @field_validator("password")
    @classmethod
    def bcrypt_limit(cls, password):
        if len(password.encode("utf-8")) > 72:
            raise ValueError("Password must fit in 72 UTF-8 bytes.")
        return password


class RegisterRequest(LoginRequest):
    display_name: str = Field(min_length=1, max_length=100)
    password: str = Field(min_length=8, max_length=72)

    @field_validator("display_name")
    @classmethod
    def nonempty_name(cls, name):
        if not name.strip():
            raise ValueError("Enter a name.")
        return name.strip()


class TokenResponse(BaseModel):
    access_token: str
    token_type: str = "bearer"
    user_id: int
    display_name: str | None = None


@router.post("/register", response_model=TokenResponse, status_code=201)
def register(body: RegisterRequest):
    email = body.email.lower()
    name = body.display_name.strip()

    with get_connection() as conn, conn.cursor() as cur:
        try:
            cur.execute(
                """
                INSERT INTO app_user (email, password_hash, display_name)
                VALUES (%s, %s, %s)
                RETURNING user_id
                """,
                (email, hash_password(body.password), name),
            )
            user_id = int(cur.fetchone()[0])
        except psycopg.errors.UniqueViolation:
            conn.rollback()
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="An account with this email already exists.",
            )
        # Roll back registration if the backend cannot issue a session.
        token = issue(cur, user_id)

    return TokenResponse(access_token=token, user_id=user_id, display_name=name)


@router.post("/login", response_model=TokenResponse)
def login(body: LoginRequest):
    email = body.email.lower()

    with get_connection() as conn, conn.cursor() as cur:
        cur.execute(
            "SELECT user_id, password_hash, display_name,otp_secret FROM app_user WHERE email = %s FOR UPDATE",
            (email,),
        )
        row = cur.fetchone()
        if row is None or not verify_password(body.password, row[1]):
            raise HTTPException(401, "Incorrect email or password.")
        if row[3]:
            check_code(cur, row[0], row[3], body.code)
        return TokenResponse(
            access_token=issue(cur, row[0]), user_id=row[0], display_name=row[2]
        )


@router.get("/me")
def me(user_id: int = Depends(get_current_user_id)):
    with get_connection() as conn, conn.cursor() as cur:
        cur.execute(
            "SELECT user_id, email, display_name, phone, occupation,avatar,otp_secret IS NOT NULL FROM app_user WHERE user_id = %s",
            (user_id,),
        )
        row = cur.fetchone()
    if row is None:
        raise HTTPException(status_code=404, detail="User not found.")
    return {
        "user_id": int(row[0]),
        "email": row[1],
        "display_name": row[2],
        "phone": row[3],
        "occupation": row[4],
        "avatar": row[5],
        "mfa": row[6],
    }


class ProfileUpdate(LoginRequest):
    avatar: str | None = Field(default=None, max_length=2000000)
    display_name: str = Field(min_length=1, max_length=100)
    phone: str = Field(
        default="", max_length=24, pattern=r"^$|^\+?[0-9][0-9 ()-]{5,22}$"
    )
    occupation: str = Field(default="", max_length=80)
    new_password: str | None = Field(default=None, min_length=8, max_length=72)

    @field_validator("display_name")
    @classmethod
    def trim_name(cls, value):
        if not value.strip():
            raise ValueError("Enter a name.")
        return value.strip()

    @field_validator("new_password")
    @classmethod
    def check_bytes(cls, value):
        return LoginRequest.bcrypt_limit(value) if value else None


@router.put("/me")
def update_profile(
    request: Request, body: ProfileUpdate, user_id: int = Depends(get_current_user_id)
):
    with get_connection() as conn, conn.cursor() as cur:
        cur.execute(
            "SELECT password_hash FROM app_user WHERE user_id = %s FOR UPDATE",
            (user_id,),
        )
        row = cur.fetchone()
        if not row or not verify_password(body.password, row[0]):
            raise HTTPException(403, "Check your current password.")
        try:
            cur.execute(
                """UPDATE app_user SET display_name=%s, email=%s, phone=%s,
                   occupation=%s,avatar=CASE WHEN %s THEN %s ELSE avatar END,password_hash=%s WHERE user_id=%s""",
                (
                    body.display_name,
                    body.email.lower(),
                    body.phone.strip() or None,
                    body.occupation.strip() or None,
                    "avatar" in body.model_fields_set,
                    thumbnail(body.avatar),
                    hash_password(body.new_password) if body.new_password else row[0],
                    user_id,
                ),
            )
        except psycopg.errors.UniqueViolation:
            raise HTTPException(409, "Email already in use.")
        if body.new_password:
            cur.execute(
                "DELETE FROM app_session WHERE user_id=%s AND id<>%s",
                (user_id, request.state.sid),
            )
    return {"user_id": user_id, "display_name": body.display_name}


@router.get("/expenses")
def export_expenses(user_id: int = Depends(get_current_user_id)):
    import csv
    from io import StringIO

    output = StringIO()
    writer = csv.writer(output)
    writer.writerow(["Date", "MYR", "Category", "Merchant", "Source"])
    with get_connection() as conn, conn.cursor() as cur:
        cur.execute(
            """SELECT e.expense_date, e.amount, c.name, e.merchant, e.source
               FROM expense e LEFT JOIN category c ON c.category_id=e.category_id
               AND (c.user_id IS NULL OR c.user_id=e.user_id)
               WHERE e.user_id=%s ORDER BY e.expense_date, e.expense_id""",
            (user_id,),
        )
        for row in cur:
            writer.writerow(
                [
                    "'" + cell
                    if isinstance(cell, str)
                    and cell.lstrip().startswith(("=", "+", "-", "@"))
                    else cell
                    for cell in row
                ]
            )
    return {"csv": output.getvalue()}
