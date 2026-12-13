"""Oracle connection helper.

If Arif already has a shared connection helper, use his instead and delete
this file, so the whole team connects the same way.
"""
import os
import psycopg
from dotenv import load_dotenv

load_dotenv()


def get_connection() -> psycopg.Connection:
    url = os.getenv("DATABASE_URL")
    if not url:
        raise RuntimeError("DATABASE_URL is not set in .env")
    return psycopg.connect(url)