from datetime import date, timedelta
from decimal import Decimal
from unittest import TestCase

from profiling.insights import forecast_if_available, summarize


class IncomeForecastTest(TestCase):
    def test_opening_income_is_not_counted_twice(self):
        today = date(2026, 12, 15)
        cycle = dict(
            cycle_id=1, start_date=today - timedelta(days=8),
            next_payday=today + timedelta(days=7), buffer_pct=5,
            opening_balance=Decimal("500"), income_amount=Decimal("500"),
            protected_savings=Decimal("100"),
        )
        expenses = [dict(expense_date=today - timedelta(days=1),
                         amount=Decimal("20"), category="Food & Drinks")]
        bills = [{"amount_cents": 4000}]

        def inputs():
            return summarize(cycle, expenses, bills, today)["forecast_inputs"]

        before = inputs()
        self.assertEqual(before["current_balance_cents"], 48000)
        cycle["received"] = Decimal("80")
        after = inputs()
        self.assertEqual(after["current_balance_cents"], 56000)
        self.assertEqual(after["protected_savings_cents"], 10000)
        self.assertEqual(after["daily_spending_cents"], before["daily_spending_cents"])
        self.assertEqual(
            forecast_if_available(after)["projected_balance_cents"]
            - forecast_if_available(before)["projected_balance_cents"], 8000,
        )
