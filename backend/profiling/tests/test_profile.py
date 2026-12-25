import os
import secrets
from collections import Counter
from datetime import date, timedelta
from decimal import Decimal
from pathlib import Path
from uuid import uuid4

import psycopg
import pytest
from auth import router as auth
from auth import security
from fastapi.testclient import TestClient
from main import app
from profiling import router
from profiling.insights import cents, classify, summarize
from pydantic import ValidationError

TODAY = date(2026, 12, 14)
HERE = Path(__file__).parent
BODY = {
    "income_amount": 300,
    "opening_balance": 400,
    "protected_savings": 50,
    "buffer_pct": 10,
    "start_date": "2026-12-04",
    "next_payday": "2026-12-24",
}


@pytest.fixture(autouse=True)
def clock(monkeypatch):
    monkeypatch.setattr(router, "today_my", lambda: TODAY)


@pytest.mark.parametrize(
    "changes",
    [
        {"income_amount": -1},
        {"protected_savings": 401},
        {"opening_balance": -1},
        {"buffer_pct": 51},
        {"buffer_pct": 2.5},
        {"opening_balance": "NaN"},
        {"protected_savings": "0.001"},
        {"next_payday": TODAY},
        {"start_date": "2026-12-15"},
        {"user_id": 5},
    ],
)
def test_invalid_cycle(changes):
    with pytest.raises(ValidationError):
        router.PayCycleRequest(**(BODY | changes))


def test_daily_limit_and_zero_history():
    cycle = router.PayCycleRequest(**BODY).model_dump() | {"cycle_id": 1}
    result = summarize(cycle, [], [], TODAY)
    assert result["safe_daily_limit_cents"] == 3150
    assert result["profile"] is None
    assert result["forecast_inputs"]["daily_spending_cents"] == [0] * 10
    assert cents(Decimal("22.015")) == 2202


def test_centroid_order_and_cold_start():
    assert classify([1500] * 6, 2000, Counter(), 0) is None
    assert classify([0] * 6 + [3000], 2000, Counter(), 0) is None
    for amount, label in [(8, "saver"), (30, "impulsive")]:
        assert (
            classify([amount] * 10, 20, Counter(food=amount * 5), amount * 3)[
                "spending_type"
            ]
            == label
        )
    assert (
        classify([14] * 7 + [24] * 3, 20, Counter(food=72), 50)["spending_type"]
        == "balanced"
    )


def test_combined_api_routes():
    paths = app.openapi()["paths"]
    for method, path in [
        ("post", "/api/v1/auth/login"),
        ("post", "/api/v1/budget/expenses"),
        ("get", "/api/v1/budget/limit"),
        ("get", "/api/v1/insights"),
        ("get", "/api/v1/profile/forecast-inputs"),
        ("get", "/notifications/{user_id}"),
        ("put", "/notifications/{user_id}/prefs"),
        ("post", "/notifications/{user_id}/check"),
    ]:
        assert method in paths[path]


def test_auth_required():
    with TestClient(app) as api:
        for path in ["insights", "profile/forecast-inputs", "profile/cycle/active"]:
            assert api.get("/api/v1/" + path).status_code == 401
        assert (
            api.post(
                "/api/v1/auth/register",
                json={
                    "display_name": " ",
                    "email": "a@example.org",
                    "password": "x" * 8,
                },
            ).status_code
            == 422
        )
        assert (
            api.post(
                "/api/v1/auth/login",
                json={
                    "email": "a@example.org",
                    "password": "界" * 25,
                },
            ).status_code
            == 422
        )


@pytest.fixture
def database(monkeypatch):
    url = os.getenv("PROFILE_TEST_DATABASE_URL")
    if not url:
        pytest.skip(
            "Set PROFILE_TEST_DATABASE_URL to a disposable local PostgreSQL database"
        )
    name = "test_profile_" + uuid4().hex

    def connect():
        db = psycopg.connect(url)
        db.execute(f'SET search_path TO "{name}"')
        return db

    with psycopg.connect(url) as db:
        db.execute(f'CREATE SCHEMA "{name}"')
    try:
        with connect() as db:
            db.execute((HERE / "schema.sql").read_text())
            db.execute(
                (HERE.parents[1] / "database/postgres/006_settings.sql")
                .read_text()
                .replace("public.", name + ".")
            )
            db.execute(
                (HERE.parents[1] / "database/postgres/007_remove_authenticator.sql")
                .read_text()
                .replace("public.", name + ".")
            )
            ddl = (HERE.parent / "user_profile.sql").read_text()
            ddl = ddl.replace("public.", name + ".").replace(
                ", anon, authenticated", ""
            )
            db.execute(ddl.replace("begin;", "").replace("commit;", ""))
        monkeypatch.setattr(auth, "get_connection", connect)
        monkeypatch.setattr(router, "get_connection", connect)
        monkeypatch.setattr(security, "JWT_SECRET", secrets.token_hex(32))
        yield connect
    finally:
        with psycopg.connect(url) as db:
            db.execute(f'DROP SCHEMA "{name}" CASCADE')


def test_profile_flow(database, monkeypatch):
    with TestClient(app, base_url="http://testserver/api/v1/") as api:
        account = {"email": "a@example.org", "password": "test-password"}
        with monkeypatch.context() as config:
            config.setattr(security, "JWT_SECRET", "")
            with pytest.raises(RuntimeError, match="JWT_SECRET"):
                api.post("auth/register", json={**account, "display_name": "A"})
        registered = api.post("auth/register", json={**account, "display_name": "A"})
        assert registered.status_code == 201, registered.text
        uid = registered.json()["user_id"]
        token = api.post("auth/login", json=account).json()["access_token"]
        api.headers.update({"Authorization": f"Bearer {token}"})
        assert api.get("auth/me").json()["display_name"] == "A"
        assert api.get("insights").status_code == 404
        cycle = api.post("profile/cycle", json=BODY).json()["cycle_id"]
        assert api.get("profile/cycle/active").json()["cycle_id"] == cycle
        assert api.get("insights").json()["safe_daily_limit_cents"] == 3150
        with database() as db:
            db.execute("insert into category values (1,null,'Food'),(2,987,'Private')")
            for offset in [0, 1, 3, 7]:
                db.execute(
                    "insert into expense values (%s,%s,1,%s,12.10)",
                    (uid, cycle, TODAY - timedelta(days=offset)),
                )
            db.execute(
                """insert into expense values
                (987,%s,1,%s,900), (%s,%s,2,%s,0.01), (%s,%s,1,%s,2)""",
                (
                    cycle,
                    TODAY,
                    uid,
                    cycle,
                    TODAY,
                    uid,
                    cycle,
                    TODAY + timedelta(days=1),
                ),
            )
            db.execute(
                "insert into bill values (1,%s,'Rent','Y'),(2,987,'Private','Y')",
                (uid,),
            )
            db.execute("""insert into bill_payment values
                (1,'2026-12-14',10,'UNPAID'), (1,'2026-12-22',90,'PAID'),
                (1,'2026-12-24',65,'UNPAID'),(2,'2026-12-15',100,'UNPAID')""")
        report = api.get("insights").json()
        assert report["spending_type"] in ("saver", "balanced", "impulsive")
        assert report["spent_today_cents"] == 1211
        assert "Private" not in str(report)
        assert [x["amount_cents"] for x in report["weekly_trend"]] == [
            0,
            0,
            0,
            1210,
            0,
            1210,
            1211,
        ]
        assert (
            report["forecast_inputs"]
            == api.get("profile/forecast-inputs").json()
            == {
                "current_balance_cents": 35159,
                "upcoming_bills_cents": 1000,
                "protected_savings_cents": 5000,
                "days_remaining": 10,
                "daily_spending_cents": [0, 0, 0, 1210, 0, 0, 0, 1210, 0, 1210],
            }
        )
        with database() as db:
            assert db.execute(
                "select user_id,cycle_id from user_profile"
            ).fetchall() == [(uid, cycle)]
        assert api.put(f"profile/cycle/{cycle + 1}", json=BODY).status_code == 409
        assert (
            api.put(f"profile/cycle/{cycle}", json=BODY | {"buffer_pct": 0}).status_code
            == 200
        )
        assert api.get("insights").json()["spent_today_cents"] == 1211
        assert api.post("profile/cycle", json=BODY).status_code == 201
        assert api.get("insights").json()["profile"] is None
        monkeypatch.setattr(
            router, "today_my", lambda: date.fromisoformat(BODY["next_payday"])
        )
        assert api.get("insights").status_code == 409
        assert api.get("profile/forecast-inputs").status_code == 409
        with database() as db:
            assert db.execute("select count(*) from user_profile").fetchone() == (0,)
            assert db.execute(
                "select is_active from pay_cycle order by cycle_id"
            ).fetchall() == [("N",), ("Y",)]


def test_adapter_calls_forecasting_only_with_history(monkeypatch):
    import sys
    from types import SimpleNamespace

    from profiling.insights import forecast_if_available

    calls = []

    def forecast_period(**kwargs):
        calls.append(kwargs)
        return {"projected_balance_cents": 901}

    monkeypatch.setitem(
        sys.modules,
        "forecasting.baseline",
        SimpleNamespace(forecast_period=forecast_period),
    )
    cycle = router.PayCycleRequest(**BODY).model_dump() | {"cycle_id": 1}
    result = summarize(cycle, [], [], TODAY)
    inputs = result["forecast_inputs"]
    assert forecast_if_available(inputs) is None
    assert not calls
    inputs["daily_spending_cents"][-1] = 1000
    assert forecast_if_available(inputs) == {"projected_balance_cents": 901}
    assert calls == [inputs]


def test_history_covers_at_most_30_completed_days():
    cycle = router.PayCycleRequest(
        **(BODY | {"start_date": "2026-10-01"})
    ).model_dump() | {"cycle_id": 1}
    expenses = [
        {
            "amount": Decimal("10.21"),
            "category": "Food",
            "expense_date": TODAY - timedelta(days=i),
        }
        for i in [0, 1, 30, 31, 35]
    ]
    report = summarize(cycle, expenses, [{"amount_cents": 40000}], TODAY)
    assert report["safe_daily_limit_cents"] == 0
    assert report["forecast_inputs"]["current_balance_cents"] == 40000 - 5105
    assert report["forecast_inputs"]["daily_spending_cents"] == [1021] + [0] * 28 + [
        1021
    ]


def test_budget(database):
    with TestClient(app, base_url="http://testserver/api/v1/") as api:
        assert api.get("budget/limit").status_code == 401
        token = api.post(
            "auth/register",
            json={
                "display_name": "A",
                "email": "budget@example.org",
                "password": "test-password",
            },
        ).json()["access_token"]
        api.headers.update({"Authorization": f"Bearer {token}"})
        cycle = api.post(
            "profile/cycle",
            json={
                **BODY,
                "opening_balance": 590,
                "protected_savings": 100,
                "buffer_pct": 5,
                "next_payday": "2027-01-02",
            },
        ).json()
        key = {"cycle_id": cycle["cycle_id"]}
        bill = {**key, "amount": "50.00", "due_date": TODAY.isoformat(), "name": "Rent"}
        bid = api.post("budget/bills", json=bill).json()["bill_id"]
        report = api.get("budget/limit").json()
        assert report["safe_daily_limit_cents"] == 2200
        assert report["before_buffer_cents"] == 44000
        url = f"budget/bills/{bid}/pay"
        payment = {**key, "due_date": bill["due_date"]}
        assert api.post(url, json=payment).status_code == 200
        assert api.post(url, json=payment).status_code == 409
        assert api.get("insights").json()["remaining_today_cents"] == 2200
        assert (
            api.post(
                "budget/bills", json={**bill, "frequency": "WEEKLY", "amount": 10}
            ).status_code
            == 201
        )
        assert len(api.get("budget/bills").json()["bills"]) == 3
        expense = {**key, "amount": "2.31", "category": "Food"}
        for invalid in [
            {"amount": 0},
            {"amount": "1.234"},
            {"expense_date": "2026-12-15"},
        ]:
            assert (
                api.post("budget/expenses", json={**expense, **invalid}).status_code
                == 422
            )
        manual = {**expense, "merchant": "Cafe", "request_id": uuid4().hex}
        first = api.post("budget/expenses", json=manual)
        assert first.status_code == 201
        assert api.post("budget/expenses", json=manual).json() == first.json()
        assert api.post("budget/expenses", json={**manual, "amount": "9"}).status_code == 409
        assert api.post("budget/expenses", json={**manual, "photo": "unexpected"}).status_code == 422
        items = api.get("budget/expenses/manual").json()["items"]
        assert [e["expense_id"] for e in items if e["request_id"] == manual["request_id"]] == [
            first.json()["expense_id"]
        ]
        result = api.get("insights").json()
        assert result["non_bill_today_cents"] == 231
        inputs = api.get("profile/forecast-inputs").json()
        assert inputs == result["forecast_inputs"]
        assert inputs["current_balance_cents"] == 53769
        assert inputs["upcoming_bills_cents"] == 3000

        # Only yesterday's expense feeds the seven-day baseline. Today's
        # payment and spending have already reduced the current balance.
        assert result["forecast"] is None
        yesterday = (TODAY - timedelta(days=1)).isoformat()
        past = {**expense, "expense_date": yesterday, "amount": "7.00"}
        assert api.post("budget/expenses", json=past).status_code == 201
        forecast = api.get("insights").json()["forecast"]
        assert forecast["daily_spend_cents"] == 100
        assert forecast["projected_balance_cents"] == 53769 - 700 - 3000 - 19 * 100


def test_month_end_recovers_after_february():
    from budget.schedule import occurrences

    assert list(occurrences(date(2027, 1, 31), "MONTHLY", date(2027, 3, 15))) == [
        date(2027, 1, 31),
        date(2027, 2, 28),
        date(2027, 3, 31),
    ]


def test_research_and_setup(database, tmp_path):
    from budget.samples import load

    labels = tmp_path / "labels.csv"
    labels.write_text(
        "filename,source_type,merchant,date,amount,category,direction\n001.txt,synthetic,Cafe,2026-12-01,3.50,Food,expense\n"
    )
    receipt = tmp_path / "001.txt"
    receipt.write_text("Cafe RM3.50")
    assert next(load(tmp_path))[4] == Decimal("3.50")
    receipt.write_text("customer@example.org")
    with pytest.raises(ValueError):
        list(load(tmp_path))
    with database() as db:
        schema = db.execute("select current_schema()").fetchone()[0]
        for filename in ["setup.sql", "setup.sql", "samples.sql"]:
            ddl = (HERE.parents[1] / "budget" / filename).read_text()
            db.execute(
                ddl.replace("public.", schema + ".")
                .replace("budget_research", schema)
                .replace(", anon, authenticated", "")
                .replace("begin;", "")
                .replace("commit;", "")
            )
        assert (
            db.execute(
                "select count(*) from category where name='Transfers'"
            ).fetchone()[0]
            == 1
        )


@pytest.mark.parametrize("prefix", ["/notifications", "/api/v1/notifications"])
def test_alert_ownership(prefix, monkeypatch, database):
    monkeypatch.setattr(security, "JWT_SECRET", secrets.token_hex(32))
    with TestClient(app) as api:
        token = api.post(
            "/api/v1/auth/register",
            json=dict(
                display_name="A", email="test@example.org", password="test-password"
            ),
        ).json()["access_token"]
        for method, suffix, body in [
            ("GET", "", None),
            ("POST", "/check", None),
            ("PUT", "/prefs", {"limit": False}),
            ("POST", "/fcm-token", {"fcm_token": "test-device"}),
        ]:
            url = f"{prefix}/7{suffix}"
            assert api.request(method, url, json=body).status_code == 401
            headers = {"Authorization": "Bearer " + token}
            assert (
                api.request(method, url, json=body, headers=headers).status_code == 403
            )


def test_alerts_and_receipts(database, monkeypatch):
    from notifications import router as alerts
    from notifications import service
    from datetime import datetime, time

    class Clock(datetime):
        @classmethod
        def now(cls, tz=None):
            return cls(2026, 12, 14, 14, tzinfo=tz)

    monkeypatch.setattr(service, "get_connection", database)
    monkeypatch.setattr(service, "datetime", Clock)
    monkeypatch.setattr(alerts, "get_connection", database)
    assert service.in_quiet_hours(time(1), time(22), time(7))
    assert not service.in_quiet_hours(time(12), time(22), time(7))
    with database() as db:
        sql = HERE.parents[1] / "database/postgres"
        tables = (sql / "002_notifications_forecasts.sql").read_text()
        db.execute(
            tables[
                tables.index("CREATE TABLE IF NOT EXISTS notifications") : tables.index(
                    "-- Same protection"
                )
            ]
        )
        imports = (sql / "004_import.sql").read_text()
        db.execute(imports.split("ALTER TABLE")[0].replace("public.", ""))
    with TestClient(app, base_url="http://testserver/api/v1/") as api:
        user = api.post(
            "auth/register",
            json={
                "email": "test@example.org",
                "display_name": "QA",
                "password": "test-password",
            },
        ).json()
        api.headers.update({"Authorization": "Bearer " + user["access_token"]})
        path = f"notifications/{user['user_id']}"
        cycle = api.post(
            "profile/cycle",
            json={
                **BODY,
                "opening_balance": 590,
                "protected_savings": 100,
                "buffer_pct": 5,
                "next_payday": "2027-01-02",
            },
        ).json()
        key = {"cycle_id": cycle["cycle_id"]}
        bill = api.post(
            "budget/bills",
            json={**key, "amount": "50", "due_date": TODAY.isoformat(), "name": "Rent"},
        ).json()
        assert (
            api.post(
                f"budget/bills/{bill['bill_id']}/pay",
                json={**key, "due_date": TODAY.isoformat()},
            ).status_code
            == 200
        )
        assert api.post(path + "/check").json()["created_count"] == 0
        receipt = {
            **key,
            "fingerprint": "a" * 64,
            "category": "Food",
            "expense_date": TODAY.isoformat(),
            "amount": "2.00",
        }
        invalid = {**receipt, "expense_date": (TODAY + timedelta(days=1)).isoformat()}
        assert api.post("budget/receipts", json=invalid).status_code == 422
        # A failed transaction must not consume the message fingerprint.
        assert api.post("budget/receipts", json=receipt).status_code == 201
        assert api.post("budget/receipts", json=receipt).status_code == 409
        with database() as db:
            assert db.execute(
                "SELECT count(*), sum(amount) FROM expense WHERE source='GMAIL'"
            ).fetchone() == (1, Decimal("2.00"))
        assert api.get("insights").json()["remaining_today_cents"] == 1990
        assert (
            api.post(
                "budget/expenses",
                json={
                    **key,
                    "category": "Food",
                    "expense_date": (TODAY - timedelta(days=1)).isoformat(),
                    "amount": "0.50",
                },
            ).status_code
            == 201
        )
        with database() as db:
            db.execute(
                "INSERT INTO forecasts(user_id,will_last,projected_balance) VALUES (%s,false,-25)",
                (user["user_id"],),
            )
        result = api.post(path + "/check").json()
        assert [n["type"] for n in result["notifications"]] == ["anomaly"]
        assert api.post(path + "/check").json()["created_count"] == 0
        for token in ["test-device", None]:
            assert (
                api.post(path + "/fcm-token", json={"fcm_token": token}).status_code
                == 200
            )
        with database() as db:
            assert (
                db.execute("SELECT fcm_token FROM notification_preferences").fetchone()[
                    0
                ]
                is None
            )


def test_historical_imports(database):
    old = "2026-11-19"
    with database() as db:
        sql = HERE.parents[1] / "database/postgres/004_import.sql"
        db.execute(sql.read_text().split("ALTER TABLE")[0].replace("public.", ""))
    with TestClient(app, base_url="http://testserver/api/v1/") as api:
        user = api.post("auth/register", json={
            "display_name": "History", "email": "history@example.org", "password": "test-password"
        }).json()
        api.headers.update({"Authorization": "Bearer " + user["access_token"]})
        cid = api.post("profile/cycle", json=BODY).json()["cycle_id"]
        before = api.get("insights").json()["remaining_today_cents"]
        payment = dict(cycle_id=cid, amount="62.90", category="Other",
                       fingerprint="d"*64, expense_date=old)
        received = dict(cycle_id=cid, amount="10", payer="Test", received_on=old)
        assert api.post("budget/income", json=received).status_code == 422
        assert api.post("budget/receipts", json=payment).status_code == 201
        assert api.post("budget/receipts", json=payment).status_code == 409
        received["fingerprint"] = "e"*64
        assert api.post("budget/income", json=received).status_code == 201
        assert api.post("budget/income", json=received).status_code == 409
        with database() as db:
            assert db.execute("SELECT cycle_id,expense_date FROM expense").fetchone() == (None, date.fromisoformat(old))
            assert db.execute("SELECT cycle_id,received_date FROM income_entries").fetchone() == (None, date.fromisoformat(old))
            prior = db.execute(
                """INSERT INTO pay_cycle(user_id,income_amount,opening_balance,protected_savings,
                   buffer_pct,start_date,next_payday,is_active) VALUES (%s,0,0,0,5,'2026-11-20',
                   '2026-12-04','N') RETURNING cycle_id""", (user["user_id"],)
            ).fetchone()[0]
        payment.update(expense_date="2026-12-03", fingerprint="f"*64)
        assert api.post("budget/receipts", json=payment).status_code == 201
        with database() as db:
            assert db.execute("SELECT count(*) FROM expense WHERE cycle_id=%s", (prior,)).fetchone()[0] == 1
        assert api.get("insights").json()["remaining_today_cents"] == before


def test_recurring_expense(database):
    with TestClient(app, base_url="http://testserver/api/v1/") as api:
        token = api.post("auth/register", json={
            "display_name": "Bills", "email": "bills@example.org", "password": "test-password"
        }).json()["access_token"]
        api.headers.update({"Authorization": f"Bearer {token}"})
        cycle = api.post("profile/cycle", json=BODY).json()["cycle_id"]
        plan = {"name": "Spotify", "frequency": "MONTHLY"}
        item = {"category": "Subscriptions", "amount": 15, "cycle_id": cycle,
                "request_id": uuid4().hex, "recurring": plan}
        first = api.post("budget/expenses", json=item)
        assert first.status_code == 201
        assert api.post("budget/expenses", json=item).json() == first.json()
        assert api.post("budget/expenses", json={**item, "request_id": uuid4().hex}).status_code == 422
        result = api.get("insights").json()
        assert result["spent_today_cents"] == 1500
        assert result["non_bill_today_cents"] == 0
        assert result["upcoming_bills"] == []
        assert result["later_bills"][0]["due_date"] == "2027-01-14"
        assert result["bill_candidates"] == []

        with database() as db:
            sql = HERE.parents[1] / "database/postgres/004_import.sql"
            db.execute(sql.read_text().split("ALTER TABLE")[0].replace("public.", ""))
        path = "budget/subscriptions/cancellation"
        notice = dict(cycle_id=cycle, name="Spotify", amount=15,
                      fingerprint="a"*64, expires_on="2027-01-14")
        assert "message" in api.post(path, json={**notice, "amount": 20}).json()
        preview = api.post(path, json=notice).json()
        assert preview["name"] == "Spotify"
        assert api.get("insights").json()["later_bills"] == result["later_bills"]
        notice["bill_id"] = preview["bill_id"]
        assert api.post(path, json=notice).json()["cancelled"]
        assert "message" in api.post(path, json=notice).json()
        after = api.get("insights").json()
        assert after["later_bills"] == []
        assert after["spent_today_cents"] == 1500
