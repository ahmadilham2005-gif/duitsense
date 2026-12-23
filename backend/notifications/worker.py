"""Compatibility entry point for existing scheduled jobs."""

from .run_checks import main as run

if __name__ == "__main__":
    run()
