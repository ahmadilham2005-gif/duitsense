"""Rolling-origin benchmark. Only the bundled synthetic ledger is read."""

from csv import DictReader
from datetime import date, timedelta
from math import sqrt
from pathlib import Path
from statistics import mean

from baseline import daily_spending_series
from routine import predict


def features(d, history):
    week = [history[d - timedelta(days=i)] for i in range(1, 8)]
    return [d.weekday(), int(d.weekday() >= 5), d.day, mean(week), week[-1], week[0]]


def compare():
    with (
        Path(__file__).resolve().parents[2] / "data/synthetic_spending.csv"
    ).open() as file:
        rows = list(DictReader(file))
    start = date(2026, 9, 6)
    days = [start + timedelta(days=i) for i in range(90)]
    amounts = daily_spending_series(rows, start, len(days))
    history = dict(zip(days, amounts))
    estimates = {"rolling": [], "weekday": []}
    try:
        from xgboost import XGBRegressor
    except ImportError:
        XGBRegressor = None
    for i in range(42, len(days)):
        estimates["rolling"].append(mean(amounts[i - 7 : i]))
        estimates["weekday"].append(predict(dict(zip(days[:i], amounts[:i])), days[i]))
        if XGBRegressor:
            model = XGBRegressor(
                n_estimators=30,
                max_depth=2,
                learning_rate=0.1,
                n_jobs=1,
                random_state=42,
            )
            model.fit([features(d, history) for d in days[7:i]], amounts[7:i])
            estimates.setdefault("xgboost", []).append(
                float(model.predict([features(days[i], history)])[0])
            )
    for label, values in estimates.items():
        errors = [abs(a - b) for a, b in zip(values, amounts[42:], strict=True)]
        print(
            f"{label} n={len(errors)} MAE RM{mean(errors) / 100:.2f} RMSE RM{sqrt(mean(e * e for e in errors)) / 100:.2f} WAPE {sum(errors) / sum(amounts[42:]):.1%}"
        )


if __name__ == "__main__":
    compare()
