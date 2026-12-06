import oracledb
from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, EmailStr, Field

from .database import get_connection
from .security import (
    create_token,
    get_current_user_id,
    hash_password,
    verify_password,
)

router = APIRouter(prefix="/api/v1/auth", tags=["auth"])


class RegisterRequest(BaseModel):
    display_name: str = Field(min_length=1, max_length=100)
    email: EmailStr
    password: str = Field(min_length=8, max_length=72)  # bcrypt limit is 72 bytes


class LoginRequest(BaseModel):
    email: EmailStr
    password: str = Field(min_length=1, max_length=72)


class TokenResponse(BaseModel):
    access_token: str
    token_type: str = "bearer"
    user_id: int
    display_name: str | None = None


@router.post("/register", response_model=TokenResponse, status_code=201)
def register(body: RegisterRequest):
    email = body.email.lower()
    name = body.display_name.strip()

    with get_connection() as conn:
        with conn.cursor() as cur:
            new_id = cur.var(int)
            try:
                cur.execute(
                    """
                    INSERT INTO app_user (email, password_hash, display_name)
                    VALUES (:email, :pw, :name)
                    RETURNING user_id INTO :new_id
                    """,
                    email=email,
                    pw=hash_password(body.password),
                    name=name,
                    new_id=new_id,
                )
            except oracledb.IntegrityError:
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT,
                    detail="An account with this email already exists.",
                )
            conn.commit()
            user_id = int(new_id.getvalue()[0])

    return TokenResponse(
        access_token=create_token(user_id), user_id=user_id, display_name=name
    )


@router.post("/login", response_model=TokenResponse)
def login(body: LoginRequest):
    email = body.email.lower()

    with get_connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT user_id, password_hash, display_name FROM app_user WHERE email = :email",
                email=email,
            )
            row = cur.fetchone()

    # Same message for unknown email and wrong password, so attackers
    # cannot tell which emails are registered.
    if row is None or not verify_password(body.password, row[1]):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Incorrect email or password.",
        )

    user_id = int(row[0])
    return TokenResponse(
        access_token=create_token(user_id), user_id=user_id, display_name=row[2]
    )


@router.get("/me")
def me(user_id: int = Depends(get_current_user_id)):
    with get_connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT user_id, email, display_name FROM app_user WHERE user_id = :id",
                id=user_id,
            )
            row = cur.fetchone()
    if row is None:
        raise HTTPException(status_code=404, detail="User not found.")
    return {"user_id": int(row[0]), "email": row[1], "display_name": row[2]}
