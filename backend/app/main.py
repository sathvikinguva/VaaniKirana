"""Vaani Kirana FastAPI application."""

from __future__ import annotations

import logging
from contextlib import asynccontextmanager

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from app.api import agent_routes, checkout_routes, order_routes, store_routes
from app.core.config import Settings, get_settings
from app.core.dependencies import Container, build_container
from app.core.errors import AppError
from app.core.logging import configure_logging
from app.core.middleware import BodySizeLimitMiddleware, RateLimitMiddleware

logger = logging.getLogger("vaani")


def create_app(settings: Settings | None = None, container: Container | None = None) -> FastAPI:
    settings = settings or get_settings()
    configure_logging(settings.log_level)

    @asynccontextmanager
    async def lifespan(app: FastAPI):
        app.state.container = container or build_container(settings)
        c: Container = app.state.container
        if not settings.supabase_configured:
            logger.warning("Supabase is NOT configured: auth, stores and orders are unavailable")
        logger.info("startup", extra={"extra_fields": {
            "catalog_products": c.catalog_repo.count(), "llm": c.llm.status}})
        yield
        await c.db.aclose()

    app = FastAPI(title="Vaani Kirana API", version="1.0.0", lifespan=lifespan,
                  description="Voice-first kirana ordering. Catalog data is a MOCK; orders are real (Supabase).",
                  docs_url="/api/docs", openapi_url="/api/openapi.json", redoc_url=None)

    app.add_middleware(RateLimitMiddleware, per_minute=settings.rate_limit_per_minute)
    app.add_middleware(BodySizeLimitMiddleware, max_bytes=settings.max_request_bytes)
    if settings.cors_origin_list:
        app.add_middleware(CORSMiddleware, allow_origins=settings.cors_origin_list, allow_credentials=False,
                           allow_methods=["GET", "POST", "PATCH"], allow_headers=["Authorization", "Content-Type"])

    @app.exception_handler(AppError)
    async def _app_error(_: Request, exc: AppError) -> JSONResponse:
        return JSONResponse({"error": {"code": exc.code, "message": exc.message}}, status_code=exc.status_code)

    @app.exception_handler(RequestValidationError)
    async def _validation(_: Request, exc: RequestValidationError) -> JSONResponse:
        details = [{"loc": list(e.get("loc", [])), "msg": e.get("msg")} for e in exc.errors()]
        return JSONResponse({"error": {"code": "invalid_request", "message": "Request validation failed",
                                       "details": details}}, status_code=422)

    @app.exception_handler(Exception)
    async def _unhandled(_: Request, exc: Exception) -> JSONResponse:
        logger.exception("unhandled error: %s", type(exc).__name__)
        return JSONResponse({"error": {"code": "internal_error", "message": "Something went wrong"}},
                            status_code=500)

    @app.get("/api/health", tags=["health"])
    async def health(request: Request) -> dict:
        c: Container = request.app.state.container
        return {"status": "ok", "supabase_configured": settings.supabase_configured,
                "llm_available": c.llm.available, "catalog": "mock"}

    for module in (store_routes, checkout_routes, order_routes, agent_routes):
        app.include_router(module.router)
    return app


app = create_app()
