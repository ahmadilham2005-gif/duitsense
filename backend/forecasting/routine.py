"""Payday projections in integer sen. Never extrapolate scheduled bills."""

from collections import Counter
from datetime import timedelta
from statistics import mean

DAY = timedelta(days=1)


def predict(history, day):
    samples = [(d, v) for d, v in history.items() if day > d]
    if not samples:
        return 0
    recent = sorted(samples)[-7:]
    base = mean(v for _, v in recent)
    matches = [
        (v, 0.85 ** ((day - d).days // 7))
        for d, v in samples
        if d.weekday() == day.weekday()
    ]
    if len(matches) < 2:
        return round(base)
    routine = sum(v * w for v, w in matches) / sum(w for _, w in matches)
    return round(0.8 * routine + 0.2 * base)


def project(plan, history, category_totals):
    inputs = plan["forecast_inputs"]
    if not any(history.values()):
        return None
    today = plan["as_of"]
    days = inputs["days_remaining"]
    # Keep pathological multi-year cycles from allocating an unbounded response.
    if days > 366:
        return None
    bills = Counter()
    for bill in plan["upcoming_bills"]:
        bills[max(0, (bill["due_date"] - today).days)] += bill["amount_cents"]
    weekday_rates = [predict(history, today + i * DAY) for i in range(7)]
    rates = [weekday_rates[i % 7] for i in range(days)]
    target = inputs["protected_savings_cents"]
    scenarios = {}
    for name, pct in [("careful", 80), ("normal", 100), ("excessive", 125)]:
        balance = inputs["current_balance_cents"]
        path = []
        for i, rate in enumerate(rates):
            spend = max(
                0,
                round(rate * pct / 100)
                - (
                    plan.get("routine_today_cents", plan["non_bill_today_cents"])
                    if i == 0
                    else 0
                ),
            )
            balance -= spend + bills[i]
            path.append(
                {
                    "date": str(today + i * DAY),
                    "spend_cents": spend,
                    "bill_cents": bills[i],
                    "balance_cents": balance,
                }
            )
        total = sum(x["spend_cents"] for x in path)
        scenarios[name] = {
            "daily_spend_cents": round(total / days),
            "projected_spend_cents": total,
            "projected_balance_cents": balance,
            "will_last": balance >= target,
            "daily_projection": path,
        }
    normal = scenarios["normal"]
    end = normal["projected_balance_cents"]
    risk = (
        "shortfall"
        if end < 0
        else "savings_at_risk"
        if end < target
        else "watch"
        if end - target < normal["daily_spend_cents"]
        else "on_track"
    )
    errors = [abs(predict(history, d) - history[d]) for d in sorted(history)[14:][-28:]]
    actual = [history[d] for d in sorted(history)[14:][-28:]]
    window = sorted(errors)
    band = window[int(0.9 * (len(window) - 1))] if len(window) >= 20 else None
    total = sum(category_totals.values())
    return dict(
        **normal,
        model="weekday-v1",
        risk_level=risk,
        days_remaining=days,
        history_days=len(history),
        confidence=min(1, len(history) / 30),
        scenarios=scenarios,
        mae_cents=round(mean(errors)) if errors else None,
        rmse_cents=round(mean(e * e for e in errors) ** 0.5) if errors else None,
        wape_pct=round(100 * sum(errors) / sum(actual), 1) if sum(actual) else None,
        prediction_interval=None
        if band is None
        else {
            "low": max(0, rates[0] - band),
            "high": rates[0] + band,
            "samples": len(window),
        },
        category_projection={
            k: round(v * normal["projected_spend_cents"] / total)
            for k, v in category_totals.items()
        }
        if total
        else {},
    )
