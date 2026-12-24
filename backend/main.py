"""DuitSense backend entry point.

Run from the backend folder:
    uvicorn main:app --reload --host 0.0.0.0 --port 8000
"""

from auth.router import router as auth_router
from auth.settings import router as settings_router
from budget.router import router as budget_router
from fastapi import FastAPI
from notifications.router import router as notifications_router
from profiling.router import router as profiling_router

app = FastAPI(title="DuitSense API")

app.include_router(auth_router)
app.include_router(budget_router)
app.include_router(notifications_router, prefix="/api/v1")
app.include_router(notifications_router, deprecated=True)
app.include_router(profiling_router)


@app.get("/")
def health():
    return {"status": "ok"}


app.include_router(settings_router)
