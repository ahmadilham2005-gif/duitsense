import base64
import os
from io import BytesIO
from uuid import uuid4

from cryptography.fernet import Fernet, InvalidToken
from fastapi import HTTPException
from PIL import Image, ImageOps

from .security import create_token, TOKEN_LIFETIME


def cipher():
    try:
        return Fernet(os.environ["DUITSENSE_DATA_KEY"])
    except (KeyError, ValueError):
        raise HTTPException(503, "Configure DUITSENSE_DATA_KEY.")


def decrypt(token):
    try:
        return cipher().decrypt(token)
    except (InvalidToken, ValueError):
        raise HTTPException(422, "Cannot read encrypted data.")


def thumbnail(value):
    if not value:
        return None
    try:
        with Image.open(
            BytesIO(base64.b64decode(value, validate=True)),
            formats=["JPEG", "PNG", "WEBP"],
        ) as image:
            if image.width * image.height > 4000000:
                raise ValueError()
            result = ImageOps.fit(
                ImageOps.exif_transpose(image).convert("RGB"), (256, 256)
            )
            result.info.clear()
            buf = BytesIO()
            result.save(buf, format="JPEG", quality=85)
            return base64.b64encode(buf.getvalue()).decode()
    except (ValueError, OSError, Image.DecompressionBombError):
        raise HTTPException(422, "Invalid image.")


def issue(cur, uid):
    sid = str(uuid4())
    cur.execute(
        "DELETE FROM app_session WHERE user_id=%s AND expires_at<=now()", (uid,)
    )
    cur.execute(
        "INSERT INTO app_session(id,user_id,expires_at) VALUES(%s,%s,now()+%s)",
        (sid, uid, TOKEN_LIFETIME),
    )
    return create_token(uid, sid)
