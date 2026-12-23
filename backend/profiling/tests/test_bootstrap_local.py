import runpy
from pathlib import Path

import pytest


def test_launcher_invokes_database_installer(monkeypatch):
    """The launcher executes the file directly. Its safety check must run."""
    monkeypatch.setenv("DATABASE_URL", "postgresql://localhost/disallowed")
    script = Path(__file__).resolve().parents[2] / "bootstrap_local.py"
    with pytest.raises(RuntimeError, match="private local PostgreSQL socket"):
        runpy.run_path(str(script), run_name="__main__")
