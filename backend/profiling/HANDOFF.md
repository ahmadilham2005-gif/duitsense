# DuitSense mobile profiling handoff

Copy this prompt into a coding assistant with access to the repository.

> Work on User Profiling and Dashboarding in ahmadilham2005-gif/duitsense. Start from the latest main on a separate branch. Read the root README, mobile/lib, backend/profiling and the existing FastAPI login code. Keep the Flutter app runnable from a clean checkout. Preserve registration, secure sign-in, first-time setup, session expiry, cycle editing and rollover, the five dashboard tabs, and the clearly marked read-only demo.
>
> Use the signed-in app_user ID and active pay_cycle ID for every query. Keep PostgreSQL credentials server-side. Inspect foreign keys before integrating another table. Never assume the IDs in users, profiles or pay_cycles refer to the same accounts. Keep shared Supabase records intact and use a disposable local database for tests.
>
> Check the RM400 balance, RM50 protected savings, 10% buffer and 10-day example. It should yield RM31.50 per day with no bills. Test paid and unpaid bills, a payday boundary, sparse histories and another user's records. Verify the K-Means feature order against the training notebook. Explain that the profile is experimental.
>
> Compare the profile forecast inputs with the latest forecasting baseline in isolation. Pass whole sen, exclude the unfinished day from history, and count each expense once in the current balance. Show all three scenarios when available. Show an explicit unavailable state when there is no forecast. Keep the forecasting, budget and notification implementations on their own branches.
>
> Run Flutter analysis, widget tests and the Python profiling suite. Report actual results and any unverified device builds. Update the README for changed behavior, review the diff against main and submit only the profiling changes for review.
