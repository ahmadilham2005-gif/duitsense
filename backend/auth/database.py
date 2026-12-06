"""Oracle connection helper.

If Arif already has a shared connection helper, use his instead and delete
this file, so the whole team connects the same way.
"""
import os

import oracledb
from dotenv import load_dotenv

load_dotenv()


def get_connection() -> oracledb.Connection:
    wallet_dir = os.getenv("WALLET_DIR")
    return oracledb.connect(
        user=os.getenv("DB_USER"),
        password=os.getenv("DB_PASSWORD"),
        dsn=os.getenv("DB_DSN"),
        config_dir=wallet_dir,
        wallet_location=wallet_dir,
        wallet_password=os.getenv("WALLET_PASSWORD"),
    )
