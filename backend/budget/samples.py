"""Validate manually redacted samples offline. Import only on explicit request."""

import argparse
import csv
import os
import re
from datetime import date
from decimal import Decimal
from pathlib import Path

import psycopg

CATEGORIES = {
    "Food",
    "Transport",
    "Bills",
    "Entertainment",
    "Shopping",
    "Education",
    "Health",
    "Savings",
    "Subscriptions",
    "Transfers",
    "Other",
}
FIELDS = [
    "filename",
    "source_type",
    "merchant",
    "date",
    "amount",
    "category",
    "direction",
]


def load(folder):
    seen = set()
    with (folder / "labels.csv").open(encoding="utf-8-sig", newline="") as f:
        reader = csv.DictReader(f)
        if sorted(reader.fieldnames or []) != sorted(FIELDS):
            raise ValueError("Check CSV columns")
        for number, row in enumerate(reader, 2):
            filename = row["filename"]
            if (
                None in row
                or not all(v and v.strip() for v in row.values())
                or not re.fullmatch(r"[0-9]{3,}\.txt", filename)
                or filename in seen
            ):
                raise ValueError(
                    f"Invalid fields or duplicate filename at row {number}"
                )
            seen.add(filename)
            path = folder / filename
            if path.is_symlink() or not path.is_file():
                raise ValueError(f"Missing or unsafe file at row {number}")
            body = path.read_text(encoding="utf-8").strip()
            if not body or re.search(
                r"@|(?:\d[ -]?){9}",
                body + " " + row["merchant"] + " " + row["source_type"],
            ):
                raise ValueError(f"Review redaction at row {number}")
            if (
                row["category"] not in CATEGORIES
                or row["direction"] not in ("expense", "income")
                or not re.fullmatch(r"\d{1,8}\.\d{2}", row["amount"])
                or Decimal(row["amount"]) <= 0
            ):
                raise ValueError(f"Invalid label at row {number}")
            day = date.fromisoformat(row["date"])
            if day.isoformat() != row["date"]:
                raise ValueError(f"Use YYYY-MM-DD at row {number}")
            yield (
                filename,
                row["source_type"],
                row["merchant"],
                day,
                Decimal(row["amount"]),
                row["category"],
                row["direction"],
                body,
            )


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("folder", type=Path)
    parser.add_argument("--import-reviewed", action="store_true")
    args = parser.parse_args()
    rows = list(load(args.folder))
    print(f"Validated {len(rows)} rows")
    if args.import_reviewed:
        with (
            psycopg.connect(os.environ["RESEARCH_DATABASE_URL"]) as conn,
            conn.cursor() as cur,
        ):
            cur.executemany(
                """INSERT INTO budget_research.receipt_samples
                 (filename,source_type,merchant,receipt_date,amount,category,direction,redacted_text)
                 VALUES (%s,%s,%s,%s,%s,%s,%s,%s)
                 ON CONFLICT(filename) DO NOTHING""",
                rows,
            )
            print(f"Imported {cur.rowcount} new rows")
