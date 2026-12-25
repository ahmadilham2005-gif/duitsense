"""Materialize unpaid occurrences while retaining the original monthly anchor."""

from calendar import monthrange
from datetime import date, timedelta


def recurring_category(category):
    label = " ".join(category.lower().replace("&", " and ").split())
    return label in {"bills and utilities", "bills", "utilities", "subscription", "subscriptions"}


def occurrences(start, frequency, payday):
    """Include the first date on/after payday so payment can advance next_due_date."""
    due = start
    n = 0
    while True:
        yield due
        if frequency == "ONCE" or due >= payday:
            return
        n += 1
        if frequency == "WEEKLY":
            due += timedelta(days=7)
        else:
            months = n * {"MONTHLY": 1, "YEARLY": 12}[frequency]
            year, index = divmod(start.month - 1 + months, 12)
            year += start.year
            day = min(start.day, monthrange(year, index + 1)[1])
            due = date(year, index + 1, day)


def schedule(cur, uid, payday):
    cur.execute(
        """SELECT b.bill_id,b.amount,b.frequency,b.next_due_date,
      coalesce(min(p.due_date),b.next_due_date) AS anchor
      FROM bill b LEFT JOIN bill_payment p USING(bill_id)
      WHERE b.user_id=%s AND b.is_active='Y'
        AND b.frequency IN ('ONCE','WEEKLY','MONTHLY','YEARLY')
      GROUP BY b.bill_id,b.amount,b.frequency,b.next_due_date""",
        (uid,),
    )
    for row in cur.fetchall():
        dates = [
            d
            for d in occurrences(row["anchor"], row["frequency"], payday)
            if d >= row["next_due_date"]
        ]
        cur.execute(
            """INSERT INTO bill_payment(bill_id,due_date,amount,status)
            SELECT %s,unnest(%s::date[]),%s,'UNPAID'
            ON CONFLICT (bill_id,due_date) DO NOTHING""",
            (row["bill_id"], dates, row["amount"]),
        )
