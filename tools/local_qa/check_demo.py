"""Run from backend using a new QA cluster and an unused loopback port."""

import os, sys, time, secrets, subprocess, httpx, psycopg
from datetime import date, timedelta, datetime
from zoneinfo import ZoneInfo
from urllib.parse import urlsplit

sys.path.insert(0, os.getcwd())
from forecasting.baseline import forecast_period
from budget.schedule import occurrences

url = os.environ["DATABASE_URL"]
if urlsplit(url).hostname != "127.0.0.1" or urlsplit(url).query:
    raise SystemExit("Loopback QA only")
for days in (2, 10):
    for spend in (0, 1000, 9000):
        f = forecast_period(
            [spend] * 7,
            current_balance_cents=20000,
            protected_savings_cents=5000,
            days_remaining=days,
        )
        assert f["confidence"] == 0.23
        for name, m in [("careful", 0.8), ("normal", 1), ("excessive", 1.25)]:
            s = f["scenarios"][name]
            assert s["projected_balance_cents"] == 20000 - round(spend * m) * days
            assert s["will_last"] == (s["projected_balance_cents"] >= 5000)
assert list(occurrences(date(2024, 2, 29), "YEARLY", date(2025, 2, 1)))[1] == date(
    2025, 2, 28
)
print("18 scenario assertions and leap year recurrence passed")
db = psycopg.connect(url, autocommit=True)
assert db.execute("select host(inet_server_addr())").fetchone()[0] == "127.0.0.1"
print(
    "PK/FK/unique",
    db.execute(
        "select contype,count(*) from pg_constraint where connamespace='public'::regnamespace group by contype"
    ).fetchall(),
)
print(
    "indexes",
    db.execute("select count(*) from pg_indexes where schemaname='public'").fetchone(),
)
today = datetime.now(ZoneInfo("Asia/Kuala_Lumpur")).date()
login = dict(
    email=os.getenv("DUITSENSE_QA_EMAIL", "qa@example.org"),
    password=secrets.token_urlsafe(18),
)
api = httpx.Client(base_url="http://127.0.0.1:18761/api/v1/", trust_env=False)


def post(path, **body):
    r = api.post(path, json=body)
    assert r.is_success, (path, r.status_code)
    return r.json()


def check(cash, bills, limit, left):
    d = api.get("insights").json()
    assert "routine" in d, "Modern analytics unavailable"
    x = d["forecast_inputs"]
    a = [
        x["current_balance_cents"],
        x["upcoming_bills_cents"],
        d["safe_daily_limit_cents"],
        d["remaining_today_cents"],
    ]
    assert a == [cash, bills, limit, left], a
    assert api.get("budget/limit").json()["safe_daily_limit_cents"] == limit
    assert (
        db.execute(
            "select safe_daily_limit*100 from v_safe_daily_limit where user_id=%s",
            (uid,),
        ).fetchone()[0]
        == limit
    )
    print("cash, reserved, limit, left in sen", a)


for restart in (False, True):
    p = subprocess.Popen(
        [
            sys.executable,
            "-m",
            "uvicorn",
            "main:app",
            "--host",
            "127.0.0.1",
            "--port",
            "18761",
            "--log-level",
            "error",
        ]
    )
    try:
        for _ in range(100):
            if p.poll() is not None:
                raise RuntimeError("Server exited")
            try:
                if api.get("http://127.0.0.1:18761/").json() == {"status": "ok"}:
                    break
            except httpx.ConnectError:
                pass
            time.sleep(0.1)
        else:
            raise RuntimeError("Health timeout")
        if restart:
            check(53800, 0, 2190, 2000)
            break
        uid = post("auth/register", **login, display_name="DuitSense Admin")["user_id"]
        api.headers["Authorization"] = (
            "Bearer " + post("auth/login", **login)["access_token"]
        )
        cid = post(
            "profile/cycle",
            income_amount=590,
            opening_balance=590,
            protected_savings=100,
            buffer_pct=5,
            next_payday=str(today + timedelta(days=19)),
            start_date=str(today - timedelta(days=7)),
        )["cycle_id"]
        check(59000, 0, 2450, 2450)
        due = dict(cycle_id=cid, due_date=str(today))
        bid = post("budget/bills", **due, name="Rent", amount=50)["bill_id"]
        check(59000, 5000, 2200, 2200)
        path = f"budget/bills/{bid}/pay"
        post(path, **due)
        assert api.post(path, json=due).status_code == 409
        check(54000, 0, 2200, 2200)
        post("budget/expenses", cycle_id=cid, amount=2, category="Food")
        check(53800, 0, 2190, 2000)
    finally:
        p.terminate()
        p.wait()
print("API restart passed")
