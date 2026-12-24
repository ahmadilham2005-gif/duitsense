"""Regression tests against an isolated installation of the PostgreSQL migrations."""

import os
import secrets
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta
from pathlib import Path
from uuid import uuid4

import psycopg
import pytest
from auth import router as auth
from auth import security
from fastapi.testclient import TestClient
from main import app
from notifications import router, service
from profiling import router as profiles

ROOT = Path(__file__).resolve().parents[2]
TODAY = datetime.now(service.MALAYSIA).date()


@pytest.fixture
def database(monkeypatch):
    url = os.getenv("PROFILE_TEST_DATABASE_URL")
    if not url:
        pytest.skip("Set PROFILE_TEST_DATABASE_URL to a disposable local database")
    schema = "test_alerts_" + uuid4().hex

    def connect():
        return psycopg.connect(url, options=f"-c search_path={schema} -c timezone=UTC")

    with psycopg.connect(url) as db:
        db.execute(f"CREATE SCHEMA {schema}")
    try:
        directory = ROOT / "database/postgres"
        with connect() as db:
            for line in (directory / "install.sql").read_text().splitlines():
                if line.startswith("\\ir "):
                    sql = (directory / line[4:]).read_text()
                    sql = sql.replace("public.", schema + ".").replace(
                        "'public'", f"'{schema}'"
                    )
                    sql = sql.replace(
                        "search_path TO public", f"search_path TO {schema}"
                    )
                    db.execute(sql)
        for module in (auth, profiles, router, service):
            monkeypatch.setattr(module, "get_connection", connect)
        monkeypatch.setattr(security, "JWT_SECRET", secrets.token_hex(32))
        monkeypatch.setattr(service, "send_push", lambda *args: None)
        monkeypatch.setattr(router, "send_push", service.send_push)
        yield connect
    finally:
        with psycopg.connect(url) as db:
            db.execute(f"DROP SCHEMA {schema} CASCADE")


def account(client, name, opening=590, savings=100, days=19, buffer=5):
    registration = client.post(
        "/api/v1/auth/register",
        json={
            "email": f"{name}@example.org",
            "password": secrets.token_urlsafe(16),
            "display_name": name,
        },
    ).json()
    client.headers["Authorization"] = "Bearer " + registration["access_token"]
    cycle = client.post(
        "/api/v1/profile/cycle",
        json={
            "income_amount": opening,
            "opening_balance": opening,
            "protected_savings": savings,
            "buffer_pct": buffer,
            "next_payday": str(TODAY + timedelta(days=days)),
            "start_date": str(TODAY - timedelta(days=7)),
        },
    ).json()
    return registration["user_id"], cycle["cycle_id"]


def test_budget_and_alerts(database, monkeypatch):
    with TestClient(app) as client:
        uid, cycle = account(client, "budget")
        alerts = f"/api/v1/notifications/{uid}"
        bills = "/api/v1/budget/bills"
        due = {"cycle_id": cycle, "due_date": str(TODAY)}
        bid = client.post(bills, json={**due, "name": "Rent", "amount": 50}).json()[
            "bill_id"
        ]
        evaluated = []
        original = service.candidates

        def capture(cur, user, plan, prefs):
            evaluated.append((user, plan["as_of"], plan["safe_daily_limit_cents"]))
            return original(cur, user, plan, prefs)

        monkeypatch.setattr(service, "candidates", capture)

        def verify_limit(expected):
            for route in ("/api/v1/budget/limit", "/api/v1/insights"):
                data = client.get(route).json()
                assert data["safe_daily_limit_cents"] == expected
            with database() as db:
                assert db.execute(
                    "SELECT calc_date, safe_daily_limit * 100 FROM v_safe_daily_limit "
                    "WHERE user_id=%s AND cycle_id=%s",
                    (uid, cycle),
                ).fetchone() == (TODAY, expected)
            evaluated.clear()
            result = client.post(alerts + "/check").json()
            assert evaluated == [(uid, TODAY, expected)]
            return result

        with database() as db:
            db.execute(
                "UPDATE bill_payment SET due_date=%s", (TODAY - timedelta(days=1),)
            )
            assert (
                db.execute(
                    "SELECT safe_daily_limit FROM v_safe_daily_limit"
                ).fetchone()[0]
                == 22
            )
            db.execute("UPDATE bill_payment SET due_date=%s", (TODAY,))
        assert verify_limit(2200)["notifications"][0]["type"] == "bill"
        assert client.post(f"{bills}/{bid}/pay", json=due).status_code == 200
        assert verify_limit(2200)["created_count"] == 0
        client.post(
            "/api/v1/budget/expenses",
            json={"cycle_id": cycle, "amount": 2, "category": "Food"},
        )
        assert client.get("/api/v1/insights").json()["safe_daily_limit_cents"] == 2190
        assert verify_limit(2190)["created_count"] == 0
        assert len(client.get(alerts).json()) == 1
        uid, _ = account(client, "rounding", 2, 0, 3, 0)
        with database() as db:
            row = db.execute(
                "SELECT safe_daily_limit*100 FROM v_safe_daily_limit WHERE user_id=%s",
                (uid,),
            )
            assert row.fetchone()[0] == 66


def test_forecast_anomaly_and_account_boundaries(database):
    with TestClient(app) as client:
        uid, cycle = account(client, "forecast", 200, 50, 10, 0)
        alerts = f"/api/v1/notifications/{uid}"
        with database() as db:
            db.execute("ALTER TABLE expense DROP COLUMN merchant")
        for offset in range(1, 8):
            assert (
                client.post(
                    "/api/v1/budget/expenses",
                    json={
                        "cycle_id": cycle,
                        "amount": 10,
                        "category": "Food",
                        "expense_date": str(TODAY - timedelta(days=offset)),
                    },
                ).status_code
                == 201
            )
        result = client.post(alerts + "/check").json()
        assert "RM30.00" in result["notifications"][0]["message"]
        client.post(
            "/api/v1/budget/expenses",
            json={"cycle_id": cycle, "amount": 26, "category": "Food"},
        )
        assert {
            n["type"] for n in client.post(alerts + "/check").json()["notifications"]
        } == {"anomaly", "limit"}
        assert (
            client.put(alerts + "/devices", json={"fid": "fixture"}).status_code == 200
        )
        account(client, "second")
        for base in (alerts, f"/notifications/{uid}"):
            for method, suffix, payload in [
                ("GET", "", None),
                ("GET", "/prefs", None),
                ("PUT", "/prefs", {"limit": False}),
                ("POST", "/check", None),
                ("POST", "/fcm-token", {"fcm_token": "fixture"}),
                ("PUT", "/devices", {"fid": "fixture"}),
                ("DELETE", "/devices", {"fid": "fixture"}),
            ]:
                assert (
                    client.request(method, base + suffix, json=payload).status_code
                    == 403
                )


def test_threshold_and_duplicate_checks(database):
    with TestClient(app) as client:
        uid, cycle = account(client, "threshold", 158, 0, 10, 0)
        alerts = f"/api/v1/notifications/{uid}"
        client.post(
            "/api/v1/budget/bills",
            json={
                "cycle_id": cycle,
                "due_date": str(TODAY + timedelta(days=6)),
                "name": "Rent",
                "amount": 50,
            },
        )
        client.post(
            "/api/v1/budget/expenses",
            json={"cycle_id": cycle, "amount": 8, "category": "Food"},
        )
        assert client.put(
            alerts + "/prefs", json={"quiet_start": "00:00", "quiet_end": "23:59:59"}
        ).is_success
        assert client.post(alerts + "/check").json()["created_count"] == 0
        client.put(alerts + "/prefs", json={"quiet_start": None, "quiet_end": None})
        assert client.put(alerts + "/prefs", json={"limit": False}).is_success
        assert client.post(alerts + "/check").json()["created_count"] == 0
        assert client.put(alerts + "/prefs", json={"limit": True}).is_success
        with ThreadPoolExecutor(max_workers=2) as pool:
            checks = list(pool.map(service.generate_alerts, [uid, uid]))
        assert sum(c["created_count"] for c in checks) == 1
        assert "RM10.00" in client.get(alerts).json()[0]["message"]


def test_overnight_malaysia_window():
    start = datetime.fromisoformat("2026-12-23T22:00").time()
    end = datetime.fromisoformat("2026-12-24T07:00").time()
    for utc, expected in [
        ("2026-12-23T14:30Z", True),
        ("2026-12-23T22:30Z", True),
        ("2026-12-24T00:30Z", False),
    ]:
        local = datetime.fromisoformat(utc).astimezone(service.MALAYSIA)
        assert service.in_quiet_hours(local.time(), start, end) is expected


def test_device_transfer_and_unlink(database):
    with TestClient(app) as first, TestClient(app) as second:
        old, _ = account(first, "original")
        new, _ = account(second, "next")
        path = "/api/v1/notifications/{}/devices"
        payload = {"fid": "synthetic-installation"}
        for client, uid in [(first, old), (second, new)]:
            assert client.put(path.format(uid), json=payload).is_success
        for client, uid, expected in [(first, old, [(new,)]), (second, new, [])]:
            assert client.request("DELETE", path.format(uid), json=payload).is_success
            with database() as db:
                assert (
                    db.execute("SELECT user_id FROM notification_devices").fetchall()
                    == expected
                )


# Keep the real sender before the database fixture stubs automatic delivery.
_send_under_test = service.send_push


def test_push_envelope_and_sign_out(database, monkeypatch, tmp_path):
    import firebase_admin
    from firebase_admin import messaging

    key = tmp_path / "placeholder"
    key.touch()
    monkeypatch.setenv("FIREBASE_KEY_PATH", str(key))
    monkeypatch.setattr(firebase_admin, "get_app", lambda: object())
    sent = []
    monkeypatch.setattr(messaging, "send", sent.append)
    with TestClient(app) as client:
        uid, _ = account(client, "delivery")
        path = f"/api/v1/notifications/{uid}/devices"
        device = {"fid": "synthetic-installation"}
        assert client.put(path, json=device).is_success
        _send_under_test(uid, [{"message": "private amount"}])
        assert len(sent) == 1
        assert sent[0].fid == device["fid"]
        assert sent[0].data == {"screen": "alerts", "user_id": str(uid)}
        assert "private amount" not in sent[0].notification.body
        assert client.request("DELETE", path, json=device).is_success
        _send_under_test(uid, [{"message": "after sign out"}])
        assert len(sent) == 1


def test_settings(database):
    with TestClient(app, base_url="http://testserver/api/v1/") as api:
        profile = dict(
            email="user@example.org", password="test-password", display_name="User"
        )
        token = api.post("auth/register", json=profile).json()["access_token"]
        api.headers["Authorization"] = "Bearer " + token
        uid = api.get("auth/me").json()["user_id"]
        update = dict(
            profile,
            phone="+60123456789",
            occupation="Student",
            display_name="Sam",
            new_password="new-password",
        )
        assert (
            api.put("auth/me", json=dict(update, password="wrong")).status_code == 403
        )
        assert (
            api.put("auth/me", json=dict(update, display_name="  ")).status_code == 422
        )
        assert api.put("auth/me", json=update).status_code == 200
        assert api.post("auth/login", json=profile).status_code == 401
        assert (
            api.post(
                "auth/login", json=dict(profile, password="new-password")
            ).status_code
            == 200
        )
        assert api.get("auth/me").json()["occupation"] == "Student"
        path = f"notifications/{uid}/prefs"
        assert api.put(path, json={"enabled": False, "bills": True}).status_code == 200
        prefs = api.get(path).json()
        assert prefs["bills"] and not prefs["enabled"]
        assert not list(service.candidates(None, uid, {}, prefs))
        assert api.get("auth/expenses").json()["csv"].splitlines() == [
            "Date,MYR,Category,Merchant,Source"
        ]


def test_warning_thresholds():
    plan = dict(
        as_of=TODAY,
        safe_daily_limit_cents=1000,
        non_bill_today_cents=600,
        shortfall=False,
        spendable_cents=4900,
    )
    prefs = dict(bills=False, forecast=False, anomaly=False)
    assert not list(service.candidates(None, 1, plan, prefs))
    prefs.update(warning_percent=50, low_balance_rm=50)
    assert [row[0] for row in service.candidates(None, 1, plan, prefs)] == [
        "limit",
        "balance",
    ]


def test_csv_scope(database):
    with TestClient(app) as api:
        for name in ["first", "second"]:
            uid, cycle = account(api, name)
            with database() as conn:
                conn.execute(
                    "INSERT INTO expense(user_id,cycle_id,expense_date,amount,merchant) VALUES(%s,%s,%s,12.5,%s)",
                    (uid, cycle, TODAY, "=" + name),
                )
        csv = api.get("/api/v1/auth/expenses").json()["csv"]
        assert "first" not in csv
        assert "'=second" in csv


def test_data_lifecycle(database, monkeypatch):
    from cryptography.fernet import Fernet

    monkeypatch.setenv("DUITSENSE_DATA_KEY", Fernet.generate_key().decode())
    with TestClient(app) as api:
        path = "/api/v1/settings/"
        password = {"password": "test-password"}
        login = dict(**password, email="case@example.org", display_name="Case")
        token = api.post("/api/v1/auth/register", json=login).json()["access_token"]
        api.headers["Authorization"] = "Bearer " + token
        cycle = api.post(
            "/api/v1/profile/cycle",
            json=dict(
                income_amount=500,
                opening_balance=500,
                start_date=str(TODAY),
                next_payday=str(TODAY + timedelta(days=10)),
            ),
        ).json()
        assert api.post(
            path + "categories", json={"name": "Books", "icon": 2}
        ).is_success
        data = dict(
            file=f"Date,MYR,Category\n{TODAY},20,Books\n{TODAY},20,Books",
            cycle_id=cycle["cycle_id"],
        )
        assert api.post(path + "import", json=data).json()["count"] == 1
        assert (
            api.post(path + "import", json=dict(data, confirm=True)).json()["count"]
            == 1
        )
        assert api.post(path + "import", json=data).json()["count"] == 0
        backup = api.post(path + "backup", json=password).json()
        assert api.post(path + "erase", json=dict(password, confirm="reset")).is_success
        assert api.post(path + "restore", json=backup).json()["expenses"] == 1
        assert api.post(
            path + "restore", json=dict(backup, approval=password)
        ).is_success
        assert "Books" in api.get("/api/v1/auth/expenses").json()["csv"]
        assert (
            api.post(
                path + "erase", json={"password": "wrong", "confirm": "account"}
            ).status_code
            == 403
        )
        assert api.post(
            path + "erase", json=dict(password, confirm="account")
        ).is_success
        assert api.get("/api/v1/auth/me").status_code == 401


def test_password_login_and_sessions_without_backup_key(database, monkeypatch):
    monkeypatch.delenv("DUITSENSE_DATA_KEY", raising=False)
    with TestClient(app) as api:
        path = "/api/v1/settings/"
        password = {"password": "test-password"}
        login = dict(**password, email="case@example.org", display_name="Case")
        token = api.post("/api/v1/auth/register", json=login).json()["access_token"]
        api.headers["Authorization"] = "Bearer " + token
        other = api.post("/api/v1/auth/login", json=login).json()["access_token"]
        assert len(api.get(path + "sessions").json()["items"]) == 2
        assert api.post(path + "factor/start", json=password).status_code == 404
        assert "mfa" not in api.get("/api/v1/auth/me").json()
        sessions = api.get(path + "sessions").json()["items"]
        sid = next(item["id"] for item in sessions if not item["current"])
        assert api.delete(path + "sessions/" + sid).is_success
        assert (
            api.get(
                path + "sessions", headers={"Authorization": "Bearer " + other}
            ).status_code
            == 401
        )
        wrong = dict(login, password="wrong-password")
        assert api.post("/api/v1/auth/login", json=wrong).status_code == 401
        assert api.post("/api/v1/auth/login", json=login).is_success
        assert api.post(path + "logout").is_success
        assert api.get(path + "sessions").status_code == 401


def test_avatar_and_archive(database):
    from PIL import Image
    from io import BytesIO
    import base64

    with TestClient(app, base_url="http://testserver/api/v1/") as api:
        profile = dict(
            email="qa@example.org", password="test-password", display_name="QA"
        )
        token = api.post("auth/register", json=profile).json()["access_token"]
        api.headers["Authorization"] = "Bearer " + token
        file = BytesIO()
        Image.new("RGB", (45, 30), "teal").save(file, "PNG")
        assert api.put(
            "auth/me",
            json=dict(profile, avatar=base64.b64encode(file.getvalue()).decode()),
        ).is_success
        image = api.get("auth/me").json()["avatar"]
        assert Image.open(BytesIO(base64.b64decode(image))).size == (256, 256)
        assert api.put("auth/me", json=dict(profile, avatar=None)).is_success
        assert api.get("auth/me").json()["avatar"] is None
        assert api.post("settings/categories", json={"name": "Travel"}).is_success
        cat = api.get("settings/categories").json()["items"][0]
        assert api.post("settings/categories", json=dict(cat, archived=True)).is_success
        assert api.get("settings/categories").json()["items"][0]["archived"]
        assert api.post("settings/feedback", json={"message": "test only"}).is_success
