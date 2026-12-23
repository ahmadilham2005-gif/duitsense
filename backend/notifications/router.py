@router.post("/{user_id}/check")
def check_and_generate_alerts(user_id: int):
    """
    Core Smart Notification engine aligned with PostgreSQL schema:
    Uses app_user, notification_preferences, pay_cycle, user_profile, expense, bill, forecasts, notifications.
    """
    today = date.today()
    now_local = datetime.now().time()
    alerts_to_create = []

    with get_connection() as conn:
        with conn.cursor() as cur:
            # 1. Verify user exists in app_user
            cur.execute("SELECT user_id FROM app_user WHERE user_id = %s", (user_id,))
            if not cur.fetchone():
                raise HTTPException(status_code=404, detail="User not found")

            # 2. Fetch notification preferences, quiet hours & fcm_token
            cur.execute(
                """
                SELECT notif_prefs, quiet_start, quiet_end, fcm_token
                FROM notification_preferences
                WHERE user_id = %s
                """,
                (user_id,),
            )
            np_row = cur.fetchone()
            if np_row:
                notif_prefs, quiet_start, quiet_end, fcm_token = np_row
            else:
                notif_prefs, quiet_start, quiet_end, fcm_token = None, None, None, None

            # 3. Fetch active pay_cycle for balance, protected_savings & next_payday
            cur.execute(
                """
                SELECT cycle_id, opening_balance, protected_savings, next_payday
                FROM pay_cycle
                WHERE user_id = %s AND is_active = 'Y'
                ORDER BY start_date DESC
                LIMIT 1
                """,
                (user_id,),
            )
            cycle_row = cur.fetchone()
            if cycle_row:
                cycle_id, opening_balance, protected_savings, next_payday = cycle_row
            else:
                cycle_id, opening_balance, protected_savings, next_payday = None, Decimal(0), Decimal(0), None

            # 4. Fetch latest spending_type from user_profile
            cur.execute(
                """
                SELECT spending_type FROM user_profile
                WHERE user_id = %s
                ORDER BY computed_at DESC
                LIMIT 1
                """,
                (user_id,),
            )
            up_row = cur.fetchone()
            spending_type = up_row[0] if up_row else "balanced"

            prefs = notif_prefs or {"limit": True, "bills": True, "forecast": True, "anomaly": True}
            in_quiet_hours = _is_in_quiet_hours(now_local, quiet_start, quiet_end)
            persona = (spending_type or "balanced").lower()

            # 5. Check which alert types were already sent today (anti-spam)
            cur.execute(
                """
                SELECT DISTINCT type FROM notifications
                WHERE user_id = %s AND sent_at::date = %s
                """,
                (user_id, today),
            )
            sent_today = {row[0] for row in cur.fetchall()}

            # 6. Rule 1: Daily Spending Limit Alert
            if prefs.get("limit", True) and "limit" not in sent_today and next_payday:
                days_left = max((next_payday - today).days, 1)

                # Calculate current balance from opening_balance minus cycle expenses
                if cycle_id:
                    cur.execute(
                        "SELECT COALESCE(SUM(amount), 0) FROM expense WHERE user_id = %s AND cycle_id = %s",
                        (user_id, cycle_id),
                    )
                    spent_in_cycle = cur.fetchone()[0]
                else:
                    spent_in_cycle = Decimal(0)

                current_balance = (opening_balance or Decimal(0)) - spent_in_cycle
                spendable = max(current_balance - (protected_savings or Decimal(0)), Decimal(0))
                safe_daily_limit = spendable / days_left

                cur.execute(
                    """
                    SELECT COALESCE(SUM(amount), 0) FROM expense
                    WHERE user_id = %s AND expense_date = %s
                    """,
                    (user_id, today),
                )
                spent_today = cur.fetchone()[0]

                if safe_daily_limit > 0 and spent_today >= safe_daily_limit:
                    if persona == "impulsive":
                        msg = (
                            f"Stop and review: you've spent RM{spent_today:.2f} today, passing your "
                            f"RM{safe_daily_limit:.2f} limit. Try pausing non-essential spending until tomorrow."
                        )
                    elif persona == "saver":
                        msg = (
                            f"Gentle reminder: today's spending (RM{spent_today:.2f}) went slightly past "
                            f"your RM{safe_daily_limit:.2f} daily target, though your protected savings are safe."
                        )
                    else:
                        msg = (
                            f"You have spent RM{spent_today:.2f} today, exceeding your safe daily limit "
                            f"of RM{safe_daily_limit:.2f}."
                        )
                    alerts_to_create.append(("limit", "urgent", msg))

                elif safe_daily_limit > 0 and spent_today >= safe_daily_limit * Decimal("0.8"):
                    if persona == "impulsive":
                        msg = (
                            f"Heads up: you've hit 80%+ of your daily budget (RM{spent_today:.2f} / "
                            f"RM{safe_daily_limit:.2f}). Hold off on extras today!"
                        )
                    else:
                        msg = (
                            f"Heads up: you've used RM{spent_today:.2f} of your "
                            f"RM{safe_daily_limit:.2f} safe daily limit today."
                        )
                    alerts_to_create.append(("limit", "info", msg))

            # 7. Rule 2: Upcoming Bills Due Within 3 Days
            if prefs.get("bills", True) and "bill" not in sent_today:
                cur.execute(
                    """
                    SELECT name, amount, next_due_date FROM bill
                    WHERE user_id = %s AND is_active = 'Y'
                      AND next_due_date BETWEEN %s AND (%s + interval '3 days')
                    ORDER BY next_due_date ASC
                    LIMIT 1
                    """,
                    (user_id, today, today),
                )
                bill = cur.fetchone()
                if bill:
                    b_name, b_amount, b_due = bill
                    days_to_due = (b_due - today).days
                    when = "today" if days_to_due == 0 else f"in {days_to_due} day(s)"
                    alerts_to_create.append(
                        (
                            "bill",
                            "urgent" if days_to_due <= 1 else "info",
                            f"Upcoming bill: {b_name} (RM{b_amount:.2f}) is due {when}.",
                        )
                    )

            # 8. Rule 3: Forecast Shortfall Alert
            if prefs.get("forecast", True) and "forecast" not in sent_today:
                cur.execute(
                    """
                    SELECT will_last, projected_balance FROM forecasts
                    WHERE user_id = %s
                    ORDER BY created_at DESC
                    LIMIT 1
                    """,
                    (user_id,),
                )
                forecast = cur.fetchone()
                if forecast and forecast[0] is False:
                    proj = forecast[1] or Decimal(0)
                    if persona == "impulsive":
                        msg = (
                            f"Forecast warning: at your current pace, you're projected to run short "
                            f"before payday (RM{proj:.2f}). Cut back on wants this week to stay on track."
                        )
                    elif persona == "saver":
                        msg = (
                            f"Forecast note: your balance is projected at RM{proj:.2f} by payday. "
                            f"A small tweak now will keep your usual savings streak intact."
                        )
                    else:
                        msg = (
                            f"Forecast warning: at your current pace, your balance may run short "
                            f"before payday (projected: RM{proj:.2f})."
                        )
                    alerts_to_create.append(("forecast", "urgent", msg))

            # 9. Rule 4: Anomaly Detection (single expense > 2.5x user's average)
            if prefs.get("anomaly", True) and "anomaly" not in sent_today:
                cur.execute(
                    """
                    SELECT AVG(amount) FROM expense
                    WHERE user_id = %s AND expense_date < %s
                    """,
                    (user_id, today),
                )
                avg_row = cur.fetchone()
                avg_amount = avg_row[0] if avg_row and avg_row[0] else None

                if avg_amount:
                    cur.execute(
                        """
                        SELECT merchant, amount FROM expense
                        WHERE user_id = %s AND expense_date = %s
                          AND amount > %s
                        ORDER BY amount DESC
                        LIMIT 1
                        """,
                        (user_id, today, avg_amount * Decimal("2.5")),
                    )
                    unusual = cur.fetchone()
                    if unusual:
                        merchant, amount = unusual
                        label = merchant or "a transaction"
                        alerts_to_create.append(
                            (
                                "anomaly",
                                "urgent",
                                f"Unusual spending detected: RM{amount:.2f} at {label} is much higher than your usual average (RM{avg_amount:.2f}).",
                            )
                        )

            # 10. Quiet Hours filter
            final_alerts = [
                (n_type, priority, message)
                for n_type, priority, message in alerts_to_create
                if not (in_quiet_hours and priority == "info")
            ]

            # 11. Save generated alerts & send FCM push notification
            created = []
            for n_type, priority, message in final_alerts:
                cur.execute(
                    """
                    INSERT INTO notifications (user_id, type, priority, message, sent_at)
                    VALUES (%s, %s, %s, %s, %s)
                    RETURNING id, type, priority, message, sent_at
                    """,
                    (user_id, n_type, priority, message, datetime.now(timezone.utc)),
                )
                row = cur.fetchone()
                created.append(
                    {
                        "id": row[0],
                        "type": row[1],
                        "priority": row[2],
                        "message": row[3],
                        "sent_at": row[4].isoformat(),
                    }
                )
                send_push_notification(
                    fcm_token,
                    title=f"DuitSense Alert ({n_type.title()})",
                    body=message,
                )
        conn.commit()

    return {
        "in_quiet_hours": in_quiet_hours,
        "spending_type": persona,
        "created_count": len(created),
        "notifications": created,
    }


class FcmTokenUpdate(BaseModel):
    fcm_token: str


@router.post("/{user_id}/fcm-token")
def save_fcm_token(user_id: int, payload: FcmTokenUpdate):
    """Save the device's Firebase Cloud Messaging token in notification_preferences."""
    with get_connection() as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT user_id FROM app_user WHERE user_id = %s", (user_id,))
            if not cur.fetchone():
                raise HTTPException(status_code=404, detail="User not found")

            cur.execute(
                """
                INSERT INTO notification_preferences (user_id, fcm_token, updated_at)
                VALUES (%s, %s, now())
                ON CONFLICT (user_id)
                DO UPDATE SET fcm_token = EXCLUDED.fcm_token, updated_at = now()
                """,
                (user_id, payload.fcm_token),
            )
        conn.commit()
    return {"status": "token_saved"}