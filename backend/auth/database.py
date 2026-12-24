"""PostgreSQL connection shared by sign-in and user profiling."""

import os

import psycopg
from dotenv import load_dotenv

load_dotenv()


def get_connection() -> psycopg.Connection:
    url = os.getenv("DATABASE_URL")
    if not url:
        raise RuntimeError("DATABASE_URL is not set in .env")
    conn = psycopg.connect(url)
    # The dual-account installation shadows legacy tables for this transaction.
    # PostgreSQL ignores absent schemas on a standard fresh install.
    conn.execute("SET LOCAL search_path = duitsense, public")
    return conn
