# Forecasting baseline

This module starts with a 7-day rolling-average baseline. It averages the previous seven daily expense totals to predict the next day. `evaluate_rolling_average` reports one-day-ahead MAE and RMSE in cents. `forecast_period` projects an end-of-period balance for careful, normal, and excessive spending and returns a confidence score from 0 to 1 based on the amount of history available.

The confidence score is a history-length heuristic, not a calibrated probability. The evaluator zero-fills dates without expense rows; as a result, data completeness affects the reported errors.

## Generate shared test data and run the baseline

From the repository root:

```sh
python3 backend/forecasting/generate_spending_data.py --days 90 --seed 42 --end-date 2026-12-04
```

This writes `data/synthetic_spending.csv` and reports baseline MAE and RMSE. Use an explicit end date and seed to reproduce the same fixture.

For the checked-in 90-day fixture (seed 42, ending 2026-12-04), the one-day-ahead backtest has 83 predictions, MAE **RM33.59**, and RMSE **RM46.04**. These are baseline results on synthetic data, not a claim about real-user forecast accuracy.

The CSV fields are `spent_at`, `amount`, `merchant`, `category`, and `source`, matching the `expenses` table in `docs/schema.sql` except for `user_id`, generated database columns, and `source_ref`. Assign a test profile's `user_id` when loading rows into a database; the fixture contains no real user IDs or account details.

## Forecast API

`forecast_period` accepts daily totals as integer cents, current balance, protected savings, upcoming bills, and the number of days remaining. Its normal scenario supplies `projected_balance_cents` and `will_last`; the `scenarios` result includes careful and excessive alternatives.

```python
from backend.forecasting.baseline import forecast_period

result = forecast_period(
    daily_spending_cents=[7200, 6800, 7600, 8200, 9600, 11800, 9100],
    current_balance_cents=120000,
    protected_savings_cents=20000,
    upcoming_bills_cents=15000,
    days_remaining=14,
)
```
