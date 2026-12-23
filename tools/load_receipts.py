"""
Load redacted receipts + labels.csv into the receipt_samples table.

Folder layout (default):
    C:\\duitsense\\labels.csv
    C:\\duitsense\\clean\\r001.txt ...
    C:\\duitsense\\.env              (contains DATABASE_URL=...)

Run:
    py load_receipts.py --dry-run     # validate only, writes nothing
    py load_receipts.py               # validate, then insert

Safe to run twice: files already loaded are skipped (file_name is unique).
Nothing is inserted unless EVERY row passes validation.
"""
import argparse
import csv
import os
import sys
from datetime import datetime
from decimal import Decimal, InvalidOperation
from pathlib import Path

import psycopg
from dotenv import load_dotenv

DIRECTIONS = {"expense", "income"}
REQUIRED = ["file", "source_type", "merchant", "amount", "txn_date", "label_category", "direction"]


def load_rows(csv_path: Path):
    with open(csv_path, newline="", encoding="utf-8-sig") as f:
        reader = csv.DictReader(f)
        reader.fieldnames = [h.strip() for h in (reader.fieldnames or [])]
        missing = [c for c in REQUIRED if c not in reader.fieldnames]
        if missing:
            sys.exit(f"labels.csv is missing column(s): {', '.join(missing)}")
        return [{k: (v or "").strip() for k, v in row.items()} for row in reader]


CATEGORIES = {
    "Food & Drinks",
    "Transport",
    "Bills & Utilities",
    "Subscriptions",
    "Shopping",
    "Education",
    "Entertainment",
    "Health",
    "Savings",
    "Other",
}

def validate(rows, clean_dir: Path, categories: set[str]):
    errors, good, seen = [], [], set()
    for i, r in enumerate(rows, start=2):  # row 1 is the header
        def bad(msg):
            errors.append(f"row {i} ({r['file'] or '?'}): {msg}")

        n_before = len(errors)
        fname = r["file"]
        if not fname:
            bad("file is empty")
            continue
        if fname in seen:
            bad("file appears twice")
        seen.add(fname)

        path = clean_dir / fname
        if not path.is_file():
            bad(f"{path} not found")

        try:
            amount = Decimal(r["amount"])
            if amount <= 0:
                bad("amount must be greater than 0")
        except InvalidOperation:
            bad(f"amount '{r['amount']}' is not a plain number (no RM, no commas)")
            amount = None

        try:
            txn_date = datetime.strptime(r["txn_date"], "%Y-%m-%d").date()
        except ValueError:
            bad(f"txn_date '{r['txn_date']}' must look like 2026-12-13")
            txn_date = None

        direction = r["direction"]
        if direction not in DIRECTIONS:
            bad(f"direction '{direction}' must be 'expense' or 'income' (lowercase)")

        label = r["label_category"]
        if direction == "expense" and label not in categories:
            bad(f"label_category '{label}' is not one of the categories in the database")
        if direction == "income" and label:
            bad("income rows must have an empty label_category")

        if len(errors) == n_before:
            good.append((
                r["source_type"] or None,
                r["merchant"] or None,
                amount,
                txn_date,
                path.read_text(encoding="utf-8", errors="ignore").strip(),
                label or None,
                direction,
                fname,
            ))
    return errors, good


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--csv", default="labels.csv")
    ap.add_argument("--clean", default="clean")
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    load_dotenv(".env")  # looks in the folder you run the script from
    url = os.getenv("DATABASE_URL")
    if not url:
        sys.exit("DATABASE_URL not found. Create a .env file next to this script.")

    rows = load_rows(Path(args.csv))
    with psycopg.connect(url) as conn:
        errors, good = validate(rows, Path(args.clean), CATEGORIES)
        if errors:
            print(f"{len(errors)} problem(s) found. Nothing was inserted:\n")
            print("\n".join(errors))
            sys.exit(1)

        print(f"All {len(good)} rows are valid.")
        if args.dry_run:
            print("Dry run: nothing inserted.")
            return

        with conn.cursor() as cur:
            cur.executemany(
                """INSERT INTO receipt_samples
                   (source_type, merchant, amount, txn_date, redacted_text,
                    label_category, direction, file_name)
                   VALUES (%s,%s,%s,%s,%s,%s,%s,%s)
                   ON CONFLICT (file_name) DO NOTHING""",
                good,
            )
            print(f"Inserted {cur.rowcount} new row(s); the rest were already loaded.")
        conn.commit()


if __name__ == "__main__":
    main()
