"""DuitSense backend entry point.

Run from the backend folder:
    uvicorn main:app --reload --host 0.0.0.0 --port 8000

Each teammate adds their own router below (budget, forecasting, notifications).
Check the repo first: if main.py already exists, just add your include_router line.
"""
from fastapi import FastAPI
from profiling.router import router as profiling_router
from auth.router import router as auth_router
from notifications.router import router as notifications_router

app = FastAPI(title="DuitSense API")

app.include_router(auth_router)
# app.include_router(budget_router)          # Arif
# app.include_router(forecast_router)        # Ammar
app.include_router(notifications_router)   # Aiman
app.include_router(profiling_router)

@app.get("/")
def health():
    return {"status": "ok"}
