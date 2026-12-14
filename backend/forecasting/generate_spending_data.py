"""Generate schema-shaped synthetic expenses and evaluate the baseline model."""

from __future__ import annotations

import argparse
import csv
import random
from datetime import date, datetime, time, timedelta, timezone
from pathlib import Path

from baseline import daily_spending_series, evaluate_rolling_average


REPOSITORY_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_OUTPUT = REPOSITORY_ROOT / "data" / "synthetic_spending.csv"
CSV_FIELDS = ("spent_at", "amount", "merchant", "category", "source")
WEEKDAY_SPENDING_CENTS = (7_200, 6_800, 7_600, 8_200, 9_600, 11_800, 9_100)
CATEGORY_MERCHANTS = (
    ("Food", ("Campus cafe", "Grocery shop", "Coffee shop", "Food court"), 5),
    ("Transport", ("Bus service", "Train service", "Fuel station", "Parking"), 2),
    ("Shopping", ("Bookshop", "Clothing shop", "Household shop"), 1),
    ("Bills", ("Mobile provider", "Internet provider", "Utilities"), 1),
    ("Education", ("Campus printing", "Stationery shop", "Course materials"), 1),
    ("Health", ("Pharmacy", "Clinic"), 1),
    ("Entertainment", ("Cinema", "Streaming service", "Games shop"), 1),
    ("Other", ("Convenience shop", "Personal expense"), 1),
)


def generate_synthetic_expenses(
    days: int = 90, end_date: date | None = None, seed: int = 42
) -> tuple[list[dict[str, object]], list[int], date]:
    """Return expense rows, daily totals in cents, and the first history date."""
    if days < 1:
        raise ValueError("Generate at least one day of spending.")
    end_date = end_date or (date.today() - timedelta(days=1))
    start_date = end_date - timedelta(days=days - 1)
    rng = random.Random(seed)
    category_names = [category for category, _, _ in CATEGORY_MERCHANTS]
    category_weights = [weight for _, _, weight in CATEGORY_MERCHANTS]
    expenses: list[dict[str, object]] = []
    daily_totals: list[int] = []

    for offset in range(days):
        spent_on = start_date + timedelta(days=offset)
        weekday_average = WEEKDAY_SPENDING_CENTS[spent_on.weekday()]
        trend = 1 + offset * 0.0012

        if rng.random() < 0.07:
            daily_total = 0
        else:
            expected = weekday_average * trend
            daily_total = max(100, int(round(rng.gauss(expected, expected * 0.28))))
            if rng.random() < 0.06:
                daily_total = int(daily_total * rng.uniform(1.7, 2.5))
        daily_totals.append(daily_total)
        if daily_total == 0:
            continue

        count = min(rng.randint(1, 4), daily_total)
        cut_points = sorted(rng.sample(range(1, daily_total), count - 1))
        amounts = [
            right - left
            for left, right in zip([0, *cut_points], [*cut_points, daily_total])
        ]
        for amount_cents in amounts:
            category = rng.choices(category_names, weights=category_weights, k=1)[0]
            merchants = next(items for name, items, _ in CATEGORY_MERCHANTS if name == category)
            expenses.append({
                "spent_at": datetime.combine(
                    spent_on, time(hour=12), tzinfo=timezone(timedelta(hours=8))
                ).isoformat(timespec="seconds"),
                "amount_cents": amount_cents,
                "merchant": rng.choice(merchants),
                "category": category,
                "source": "manual",
            })

    return expenses, daily_totals, start_date


def write_csv(expenses: list[dict[str, object]], output_path: Path) -> None:
    output_path.parent.mkdir(parents=True, exist_ok=True)
    with output_path.open("w", newline="", encoding="utf-8") as output_file:
        writer = csv.DictWriter(output_file, fieldnames=CSV_FIELDS)
        writer.writeheader()
        for expense in expenses:
            amount_cents = int(expense["amount_cents"])
            writer.writerow({
                "spent_at": expense["spent_at"],
                "amount": f"{amount_cents // 100}.{amount_cents % 100:02d}",
                "merchant": expense["merchant"],
                "category": expense["category"],
                "source": expense["source"],
            })


def parse_iso_date(value: str) -> date:
    try:
        return date.fromisoformat(value)
    except ValueError as exc:
        raise argparse.ArgumentTypeError("Use a date in YYYY-MM-DD format.") from exc


def format_rm(amount_cents: int | None) -> str:
    if amount_cents is None:
        return "n/a"
    return f"RM{amount_cents // 100:,}.{amount_cents % 100:02d}"


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Generate synthetic DuitSense expenses and evaluate a 7-day baseline."
    )
    parser.add_argument("--days", type=int, default=90, help="History length (default: 90 days).")
    parser.add_argument("--seed", type=int, default=42, help="Random seed for repeatable output.")
    parser.add_argument(
        "--end-date",
        type=parse_iso_date,
        default=date.today() - timedelta(days=1),
        help="Last history date as YYYY-MM-DD (default: yesterday).",
    )
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT, help="CSV output path.")
    args = parser.parse_args()

    expenses, _, start_date = generate_synthetic_expenses(args.days, args.end_date, args.seed)
    write_csv(expenses, args.output)
    with args.output.open(newline="", encoding="utf-8") as input_file:
        daily_totals = daily_spending_series(
            csv.DictReader(input_file), start_date, args.days
        )
    evaluation = evaluate_rolling_average(daily_totals, window=7)
    print(f"Wrote {len(expenses)} synthetic expenses across {args.days} days to {args.output}.")
    print("Baseline: 7-day rolling average, one-day-ahead backtest.")
    print(f"Backtest samples: {evaluation['samples']}")
    print(f"MAE: {format_rm(evaluation['mae_cents'])}")
    print(f"RMSE: {format_rm(evaluation['rmse_cents'])}")


if __name__ == "__main__":
    main()
