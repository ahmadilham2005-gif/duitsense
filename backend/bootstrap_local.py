"""Provision only an empty disposable database on a local Unix socket."""

import os
from pathlib import Path
import psycopg
from psycopg.conninfo import conninfo_to_dict


def install():
    url = os.environ["DATABASE_URL"]
    args = conninfo_to_dict(url)
    if (
        not args.get("host", "").startswith("/")
        or "," in args["host"]
        or args.get("hostaddr")
        or args.get("service")
    ):
        raise RuntimeError("Use a private local PostgreSQL socket")
    root = Path(__file__).resolve().parent
    with psycopg.connect(url, autocommit=True) as db:
        if db.execute("SELECT inet_server_addr()").fetchone()[0] is not None:
            raise RuntimeError("Only Unix sockets are allowed")
        db.execute("SET search_path=public")
        if db.execute(
            "SELECT count(*) FROM pg_tables WHERE schemaname='public'"
        ).fetchone()[0]:
            raise RuntimeError("Use a new, empty database")
        for role in ("anon", "authenticated"):
            if not db.execute(
                "SELECT 1 FROM pg_roles WHERE rolname=%s", (role,)
            ).fetchone():
                db.execute("CREATE ROLE " + role + " NOLOGIN")
        for path in [
            root / "profiling/tests/schema.sql",
            root / "profiling/user_profile.sql",
            root / "budget/setup.sql",
            root / "budget/samples.sql",
            *sorted((root / "database/postgres").glob("*.sql")),
        ]:
            db.execute(path.read_text())
            print("Installed", path.name)


if __name__ == "__main__":
    install()
