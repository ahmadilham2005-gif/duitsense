# DuitSense demonstration rehearsal

**Question for the audience** — Can a student pay rent and still afford today's spending before payday?

Use a disposable account on the [local QA server](../tools/local_qa/README.md#standard-emulator-app-alongside-an-existing-api). Start it before the presentation and keep it running. A new server run starts with an empty database. Open the standard package `com.example.duitsense`. Leave push disabled for this rehearsal.

| Time | Presenter | Action and evidence |
| --- | --- | --- |
| 0–1 min | Ilham | Sign in. Set cycle income and opening balance to RM590 each, protect RM100, set a 5% buffer and choose payday 19 days from today. Show RM24.50 on Today. Income already included in opening cash is counted once. |
| 1–2 min | Arif | Add RM50 rent due today. Show RM22.00. Mark it paid. Balance falls to RM540 and the reservation clears. Record RM2 under Food. |
| 2–3 min | Ilham | Show RM538 cash. Tap the Today card. Explain why RM20.00 remains today while RM21.90 is the recalculated daily limit. Show Income and Goal, then dismiss without saving. |
| 3–4 min | Ammar | Open Payday and Insights. A new account may have too little history. Use a prepared account with past spending for a forecast, change the simulator and confirm the real balance stays unchanged. |
| 4–5 min | Aiman | Open the Alerts bell. Explain thresholds, quiet hours and duplicate suppression. Distinguish an in-app history entry from delivery to a device. |
| 5–6 min | Ilham | Show amount privacy, then restore visibility. Relaunch and confirm the same account returns. Explain why sparse data can delay K-Means classification. |

## What to show if a dependency is unavailable

- **No network or backend** — Select **Explore a read-only demo** from the login screen. Identify the data as synthetic. Skip saving and session claims.
- **No approved mailbox** — Use the [OCR evidence](ANDROID_GMAIL_TEST_REPORT.md) and describe the duplicate checks. Do not open personal mail during the demonstration.
- **No push delivery** — Show notification settings and the [25 December live emulator results](../tools/local_qa/README.md#live-firebase-delivery--25-december-2026-myt). Explain that the rehearsal uses push disabled and that the live test used a Pixel 7 emulator. Physical-device delivery is pending.

For report figures, use the [forecast comparison](financial-insights.md#forecast-evaluation). The evaluation uses synthetic history. Keep student data, tokens, email addresses and backend configuration out of screenshots.
