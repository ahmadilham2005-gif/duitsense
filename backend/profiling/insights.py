"""Pure calculations shared by the profile, dashboard and forecast adapter."""

import json
from collections import Counter
from datetime import date, timedelta
from decimal import ROUND_HALF_UP, Decimal
from math import dist
from pathlib import Path

MODEL = json.loads(Path(__file__).with_name("centroids.json").read_text())
DAY = timedelta(days=1)


def cents(ringgit: Decimal) -> int:
    return int((ringgit * 100).to_integral_value(rounding=ROUND_HALF_UP))


def classify(history, daily_plan, categories, weekend):
    """Nearest K-Means centroid, with a cold start for sparse or missing records."""
    total = sum(history)
    if len(history) < 7 or sum(x > 0 for x in history) < 3 or daily_plan <= 0:
        return None
    features = {
        "spend_to_plan": min(2, total / len(history) / daily_plan),
        "food_share": (categories["food"] + categories["food & drinks"]) / total,
        "shopping_share": categories["shopping"] / total,
        "weekend_share": weekend / total,
        "over_plan_share": sum(x > daily_plan for x in history) / len(history),
    }
    index = min(range(3), key=lambda i: dist(features.values(), MODEL["centres"][i]))
    return {
        "cluster_id": index,
        "spending_type": MODEL["labels"][index],
        "features": features,
    }


def summarize(cycle, expenses, bills, today: date):
    start, payday = cycle["start_date"], cycle["next_payday"]
    remaining = max(0, (payday - today).days)
    history_start = max(start, today - 30 * DAY)
    daily, categories, history_categories = Counter(), Counter(), Counter()
    weekend = 0
    paid_today = 0
    for row in expenses:
        day = row["expense_date"]
        if not start <= day < payday or day > today:
            continue
        amount = cents(row["amount"])
        name = row["category"] or "Other"
        daily[day] += amount
        if day == today and row.get("source") == "BILL":
            paid_today += amount
        categories[name] += amount
        if history_start <= day < today:
            history_categories[name.lower()] += amount
            if day.weekday() >= 5:
                weekend += amount

    history = [
        daily[history_start + i * DAY] for i in range((today - history_start).days)
    ]
    dates = [today - i * DAY for i in reversed(range(7))]
    opening = cents(cycle["opening_balance"])
    received = cents(cycle.get("received", Decimal(0)))
    balance = opening + received - sum(daily.values())
    savings = cents(cycle["protected_savings"])
    upcoming = sum(b["amount_cents"] for b in bills)
    factor = 100 - int(cycle["buffer_pct"])
    spendable = max(0, balance - savings - upcoming) * factor // 100
    limit = spendable // remaining if remaining else 0
    non_bill = daily[today] - paid_today
    # Use a fixed opening plan for classification. Today's limit changes with spending.
    plan = max(0, opening - savings) * factor / (100 * (payday - start).days)
    profile = classify(history, plan, history_categories, weekend)
    inputs = {
        "daily_spending_cents": history,
        "current_balance_cents": balance,
        "protected_savings_cents": savings,
        "upcoming_bills_cents": upcoming,
        "days_remaining": remaining,
    }
    return {
        "cycle_id": cycle["cycle_id"],
        "as_of": today,
        "received_cents": received,
        "spending_type": profile["spending_type"] if profile else None,
        "profile": profile,
        "weekly_trend": [{"date": d, "amount_cents": daily[d]} for d in dates],
        "by_category": [
            {"category": k, "amount_cents": v} for k, v in categories.most_common()
        ],
        "spent_today_cents": daily[today],
        "spendable_cents": spendable,
        "safe_daily_limit_cents": limit,
        "before_buffer_cents": balance - savings - upcoming,
        "shortfall": balance < savings + upcoming,
        "non_bill_today_cents": non_bill,
        "remaining_today_cents": limit - non_bill,
        "upcoming_bills": bills,
        "forecast_inputs": inputs,
    }


def forecast_if_available(inputs):
    """Use the team's implementation when installed. Never invent a projection."""
    if not inputs["days_remaining"] or not any(inputs["daily_spending_cents"]):
        return None
    try:
        from forecasting.baseline import forecast_period
    except ModuleNotFoundError as error:
        if error.name not in ("forecasting", "forecasting.baseline"):
            raise
        return None
    return forecast_period(**inputs)
