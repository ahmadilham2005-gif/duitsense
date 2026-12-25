import os, sys, subprocess as sp, tempfile, secrets, shutil, socket, time
from pathlib import Path
from cryptography.fernet import Fernet

here = Path(__file__).resolve().parent
root = Path.cwd()
assert (root / "backend/database/postgres/install.sql").is_file(), (
    "Run from DuitSense root"
)
pg = shutil.which("initdb") or next(
    (str(p) for p in Path("C:/Program Files/PostgreSQL").glob("*/bin/initdb.exe")), None
)
if not pg:
    sys.exit("Add PostgreSQL bin to PATH in this terminal.")


def run(name, *args, **kw):
    sp.run(
        [str(Path(pg).parent / name) + (".exe" if os.name == "nt" else ""), *args],
        check=True,
        **kw,
    )


def py(*args):
    sp.run([sys.executable, *args], check=True)


os.chdir(root / "backend")
for key in list(os.environ):
    if key.startswith("PG"):
        del os.environ[key]
mode = sys.argv[1] if len(sys.argv) > 1 else "serve"
if mode not in ("serve", "test", "android"):
    sys.exit("Choose serve, test or android")
receipts = sys.argv[1:] == ["android", "--receipts"]
if "--receipts" in sys.argv and not receipts:
    sys.exit("Use android --receipts for the local receipt journey.")
firebase_path = here / ("absent-" + secrets.token_hex(16))
if "--firebase" in sys.argv:
    if sys.argv[1:] != ["serve", "--firebase"]:
        sys.exit("Live Firebase is only supported in manual serve mode.")
    import json

    firebase_path = Path(
        os.environ.get("FIREBASE_KEY_PATH", "firebase-key.json")
    ).resolve()
    android_config = root / "mobile/android/app/google-services.json"
    if not android_config.is_file() or not firebase_path.is_file():
        sys.exit(
            "Missing Android google-services.json or backend Firebase service account."
        )
    try:
        config = json.loads(android_config.read_text(encoding="utf-8-sig"))
        credentials = json.loads(firebase_path.read_text(encoding="utf-8-sig"))
        project = config["project_info"]["project_id"]
        packages = [
            c["client_info"].get("android_client_info", {}).get("package_name")
            for c in config["client"]
        ]
        if "com.example.duitsense" not in packages:
            sys.exit("Android configuration does not include com.example.duitsense.")
        if not project or project != credentials["project_id"]:
            sys.exit("Android and backend Firebase projects differ.")
        if credentials["type"] != "service_account" or not credentials["private_key"]:
            sys.exit("Expected a Firebase service account.")
        del credentials, config
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        sys.exit("Cannot validate Firebase configuration. Check both local JSON files.")
    print("Firebase configuration matches. Live delivery enabled for manual QA.")
pgport = 55878 if mode == "android" else 55876
serve_port = int(os.getenv("DUITSENSE_QA_PORT", "8000")) if mode == "serve" else 8000
if not 1024 <= serve_port <= 65535:
    sys.exit("Choose a QA port between 1024 and 65535.")
for port in (pgport, dict(test=18761, serve=serve_port, android=18080)[mode]):
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", port))
password = secrets.token_hex(24)
url = f"postgresql://qa:{password}@127.0.0.1:{pgport}/duitsense_android_test"
os.environ.update(
    PGHOST="127.0.0.1",
    PGPORT=str(pgport),
    PGUSER="qa",
    PGPASSWORD=password,
    DATABASE_URL=url,
    PROFILE_TEST_DATABASE_URL=url,
    DUITSENSE_DATA_KEY=Fernet.generate_key().decode(),
    JWT_SECRET=secrets.token_hex(32),
    PYTHON_DOTENV_DISABLED="1",
    FIREBASE_KEY_PATH=str(firebase_path),
)
work = Path(tempfile.mkdtemp(prefix="duitsense-qa-"))
data = work / "data"
pw = work / "pw"
pw.write_text(password + "\n", encoding="ascii")
try:
    run(
        "initdb",
        "-D",
        data,
        "-U",
        "qa",
        "-A",
        "scram-sha-256",
        "--pwfile",
        pw,
        "-E",
        "UTF8",
        "--locale=C",
    )
finally:
    pw.unlink(missing_ok=True)
opts = f"-h 127.0.0.1 -p {pgport}" + (" -k ''" if os.name != "nt" else "")
run("pg_ctl", "-D", data, "-l", work / "postgres.log", "-o", opts, "-w", "start")
try:
    run("createdb", "duitsense_android_test")
    run(
        "psql",
        "-X",
        "-q",
        "-d",
        "duitsense_android_test",
        "-f",
        "database/postgres/install.sql",
    )
    if mode == "test":
        py("-m", "pytest", "-q")
        py(here / "check_demo.py")
    elif mode == "serve":
        marker = here / "stop.request"
        if marker.exists():
            sys.exit("Remove old stop.request before starting")
        proc = sp.Popen(
            [
                sys.executable,
                "-m",
                "uvicorn",
                "main:app",
                "--host",
                "127.0.0.1",
                "--port",
                str(serve_port),
                "--no-access-log",
            ]
        )
        try:
            while proc.poll() is None and not marker.exists():
                time.sleep(0.5)
        finally:
            if proc.poll() is None:
                proc.terminate()
            proc.wait()
            marker.unlink(missing_ok=True)

    else:
        import http.client

        flutter = shutil.which("flutter")
        if not flutter:
            sys.exit("Flutter not found on PATH")
        dest = work / "mobile"
        dest.mkdir()
        src = root / "mobile"
        for name in ["lib", "android", "assets", "fonts", "brand", "integration_test"]:
            if (src / name).is_dir():
                shutil.copytree(
                    src / name,
                    dest / name,
                    ignore=shutil.ignore_patterns(
                        "build",
                        ".gradle",
                        ".kotlin",
                        ".cxx",
                        ".dart_tool",
                        ".idea",
                        "google-services.json",
                        "key.properties",
                        "*.jks",
                        "*.keystore",
                        ".env*",
                        "local.properties",
                        "GeneratedPluginRegistrant.java",
                    ),
                )
        for name in ["pubspec.yaml", "pubspec.lock", ".metadata"]:
            if (src / name).exists():
                shutil.copy2(src / name, dest / name)

        def replace(path, old, new):
            f = dest / path
            code = f.read_text(encoding="utf8")
            if code.count(old) != 1:
                raise RuntimeError("Unexpected file layout " + path)
            f.write_text(code.replace(old, new), encoding="utf8")

        # Flutter resolves the cleanup target from the namespace before the
        # APK exists. Changing only applicationId can uninstall the real app.
        original = "com.example.duitsense"
        isolated = original + ".journeyqa"
        for field in ("namespace", "applicationId"):
            replace(
                "android/app/build.gradle.kts",
                f'{field} = "{original}"',
                f'{field} = "{isolated}"',
            )
        kotlin = dest / "android/app/src/main/kotlin/com/example/duitsense"
        if not (kotlin / "MainActivity.kt").is_file():
            raise RuntimeError("Missing Android QA activity")
        for source in kotlin.glob("*.kt"):
            replace(
                source.relative_to(dest).as_posix(),
                "package " + original,
                "package " + isolated,
            )
        replace(
            "android/app/src/main/AndroidManifest.xml",
            'android:label="DuitSense"',
            'android:label="DuitSense QA"',
        )
        env = {
            k: v
            for k, v in os.environ.items()
            if not k.startswith(("PG", "DATABASE", "PROFILE_TEST", "JWT", "FIREBASE"))
        }

        def fl(*args):
            sp.run([flutter, *args], cwd=dest, env=env, check=True)

        fl("pub", "get")
        proc = sp.Popen(
            [
                sys.executable,
                "-m",
                "uvicorn",
                "main:app",
                "--host",
                "127.0.0.1",
                "--port",
                "18080",
                "--no-access-log",
            ]
        )
        try:
            for _ in range(100):
                if proc.poll() is not None:
                    raise RuntimeError("API startup failed")
                try:
                    c = http.client.HTTPConnection("127.0.0.1", 18080, timeout=2)
                    c.request("GET", "/")
                    if c.getresponse().status == 200:
                        break
                except OSError:
                    pass
                finally:
                    c.close()
                time.sleep(0.2)
            else:
                raise RuntimeError("API health timeout")
            fl(
                "test",
                "integration_test/receipt_import_test.dart"
                if receipts else "integration_test/duitsense_test.dart",
                "-d",
                "emulator-5554",
                "--dart-define=DUITSENSE_API_URL=http://10.0.2.2:18080/api/v1",
                "--dart-define=DUITSENSE_PUSH=false",
                "--dart-define=QA_EMAIL="
                + os.getenv("DUITSENSE_QA_EMAIL", "qa@example.org"),
                "--reporter",
                "expanded",
            )
            print("Android test completed")
        finally:
            if proc.poll() is None:
                proc.terminate()
            proc.wait()
finally:
    run("pg_ctl", "-D", data, "-m", "fast", "-w", "stop")
    print("Stopped. Disposable workspace retained in", work)
