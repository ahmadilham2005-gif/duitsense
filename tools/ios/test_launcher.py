"""Exercise the iOS launcher's installer invocation without starting any service."""

import os
import subprocess
import sys
from pathlib import Path


def test_ios_installer_rejects_network_database():
    root = Path(__file__).resolve().parents[2]
    command = next(
        line for line in (root / "Run-iOS.command").read_text().splitlines()
        if "from bootstrap_local import install" in line
    )
    result = subprocess.run(
        ["bash", "-c", command],
        cwd=root,
        env={**os.environ, "py": sys.executable, "DATABASE_URL": "postgresql://localhost/disallowed"},
        text=True, capture_output=True, timeout=10,
    )
    assert result.returncode != 0
    assert "private local PostgreSQL socket" in result.stderr
