"""Simple, explainable forecasting baseline for DuitSense expense history."""

from __future__ import annotations

import math
from collections import defaultdict
from collections.abc import Iterable, Mapping, Sequence
from datetime import date, datetime, timedelta
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP


def rolling_average_predictions(
    daily_spending_cents: Sequence[int], window: int = 7
) -> list[tuple[int, float, int]]:
    """Return one-day-ahead predictions as (index, estimate, actual) tuples."""
    if window < 1:
        raise ValueError("The baseline window must be at least one day.")
    if any(type(value) is not int or value < 0 for value in daily_spending_cents):
        raise ValueError("Daily spending must be non-negative integer cents.")

    return [
        (
            index,
            sum(daily_spending_cents[index - window:index]) / window,
            daily_spending_cents[index],
        )
        for index in range(window, len(daily_spending_cents))
    ]


def evaluate_rolling_average(
    daily_spending_cents: Sequence[int], window: int = 7
) -> dict[str, int | None]:
    """Evaluate the one-day-ahead rolling average with MAE and RMSE in cents."""
    predictions = rolling_average_predictions(daily_spending_cents, window)
    errors = [predicted - actual for _, predicted, actual in predictions]
    if not errors:
        return {"mae_cents": None, "rmse_cents": None, "samples": 0}

    return {
        "mae_cents": int(round(sum(abs(error) for error in errors) / len(errors))),
        "rmse_cents": int(round(math.sqrt(sum(error * error for error in errors) / len(errors)))),
        "samples": len(errors),
    }


def daily_spending_series(
    expenses: Iterable[Mapping[str, object]], start_date: date, days: int
) -> list[int]:
    """Aggregate schema-shaped expense rows into a zero-filled daily series."""
    if days < 0:
        raise ValueError("The number of days cannot be negative.")

    totals: defaultdict[str, int] = defaultdict(int)
    end_date = start_date + timedelta(days=days)
    for expense in expenses:
        spent_at = expense.get("spent_at")
        try:
            spent_on = datetime.fromisoformat(str(spent_at)).date()
        except ValueError as exc:
            raise ValueError("Each expense needs an ISO timestamp in spent_at.") from exc

        amount_cents = _amount_cents(expense)
        if start_date <= spent_on < end_date:
            totals[spent_on.isoformat()] += amount_cents

    return [
        totals[(start_date + timedelta(days=offset)).isoformat()]
        for offset in range(days)
    ]


def _amount_cents(expense: Mapping[str, object]) -> int:
    if "amount_cents" in expense:
        amount = expense["amount_cents"]
        if type(amount) is not int or amount < 0:
            raise ValueError("Expense amounts must be non-negative integer cents.")
        return amount

    try:
        amount_rm = Decimal(str(expense["amount"]))
        if not amount_rm.is_finite() or amount_rm < 0:
            raise ValueError("Expense amounts must be finite and non-negative.")
        return int(amount_rm.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP) * 100)
    except (KeyError, InvalidOperation, ValueError) as exc:
        raise ValueError("Each expense needs a valid non-negative amount.") from exc


def forecast_period(
    daily_spending_cents: Sequence[int],
    *,
    current_balance_cents: int,
    protected_savings_cents: int = 0,
    upcoming_bills_cents: int = 0,
    days_remaining: int = 0,
    window: int = 7,
) -> dict[str, object]:
    """Forecast daily spend and period-end balance under three simple scenarios."""
    rolling_average_predictions(daily_spending_cents, window)
    for label, amount in (
        ("Protected savings", protected_savings_cents),
        ("Upcoming bills", upcoming_bills_cents),
    ):
        if type(amount) is not int or amount < 0:
            raise ValueError(f"{label} must be non-negative integer cents.")
    if type(current_balance_cents) is not int:
        raise ValueError("Current balance must be integer cents.")
    if type(days_remaining) is not int or days_remaining < 0:
        raise ValueError("Days remaining must be a non-negative integer.")

    recent_history = daily_spending_cents[-window:]
    baseline_daily_cents = (
        int(round(sum(recent_history) / len(recent_history)))
        if recent_history else 0
    )
    confidence = round(min(1.0, len(daily_spending_cents) / 30), 2)

    scenarios: dict[str, dict[str, int | bool]] = {}
    for name, multiplier in (("careful", 0.8), ("normal", 1.0), ("excessive", 1.25)):
        daily_cents = int(round(baseline_daily_cents * multiplier))
        projected_spend_cents = daily_cents * days_remaining
        projected_balance_cents = (
            current_balance_cents - upcoming_bills_cents - projected_spend_cents
        )
        scenarios[name] = {
            "daily_spend_cents": daily_cents,
            "projected_spend_cents": projected_spend_cents,
            "projected_balance_cents": projected_balance_cents,
            "will_last": projected_balance_cents >= protected_savings_cents,
        }

    normal_scenario = scenarios["normal"]
    return {
        "model": f"{window}-day rolling average",
        "daily_spend_cents": baseline_daily_cents,
        "projected_balance_cents": normal_scenario["projected_balance_cents"],
        "will_last": normal_scenario["will_last"],
        "confidence": confidence,
        "history_days": len(daily_spending_cents),
        "days_remaining": days_remaining,
        "scenarios": scenarios,
    }
