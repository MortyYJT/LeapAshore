from contextlib import asynccontextmanager

from fastapi import FastAPI

from app import logs
from app.agent import model_key
from app.config import check_settings, settings
from app.middleware import BodySizeLimitMiddleware
from app.telemetry import alerts, request_id
from app.routers import (
    admin,
    advisor,
    applications,
    application_records,
    auth,
    desktop,
    documents,
    profile,
    programs,
    reminders,
    review_criteria,
    roadmap,
    universities,
)
from app.services.documents import MAX_UPLOAD_BYTES, TOO_LARGE

# Refuse to start with login mode on in production and no real mail backend (account-login D2).
check_settings(settings)
# The unsubscribe token travels in a URL; keep it out of the access log.
logs.install()
# No log record may carry an applicant's model key while a turn uses one (`app.agent.model_key`).
model_key.install_log_scrubbing()
# Every log record and response carries the request's id (openspec observability D5).
request_id.install()


@asynccontextmanager
async def lifespan(app: FastAPI):
    yield
    # The advisor's checkpoint pool opens on its first use; give its connections back on shutdown.
    from app.agent.checkpoint import checkpointer

    checkpointer.close()
    # Send what Langfuse still holds before the process goes.
    from app.telemetry import tracing

    tracing.flush()


app = FastAPI(title="LeapAshore API", lifespan=lifespan)

# Registered before the routes so an oversize upload is refused before the multipart parser spools
# it to a temporary file; the upload service counts the bytes as a second line of defence.
app.add_middleware(
    BodySizeLimitMiddleware,
    max_bytes=MAX_UPLOAD_BYTES,
    paths=("/api/documents",),
    detail=TOO_LARGE,
)
# Desktop endpoints accept only compact JSON, never files or screen data.
app.add_middleware(
    BodySizeLimitMiddleware, max_bytes=64 * 1024, paths=("/api/advisor/desktop/",), detail="请仅发送必要的文字。",
)
# Counts 5xx responses for the burst alert (openspec observability D4).
app.add_middleware(alerts.ServerErrorMiddleware)
# Added last, so it is the outermost layer and every response, an early refusal included, gets the id.
app.add_middleware(request_id.RequestIdMiddleware)

app.include_router(admin.router)
app.include_router(advisor.router)
app.include_router(applications.router)
app.include_router(application_records.router)
app.include_router(auth.router)
app.include_router(desktop.router)
app.include_router(documents.router)
app.include_router(profile.router)
app.include_router(programs.router)
app.include_router(reminders.router)
app.include_router(review_criteria.router)
app.include_router(roadmap.router)
app.include_router(universities.router)


@app.get("/api/health")
def health() -> dict[str, str]:
    """Liveness probe. Kept dependency-free so it works before the database exists."""
    return {"status": "ok"}
