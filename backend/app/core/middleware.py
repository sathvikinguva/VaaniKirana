"""Request-size limiting and a simple per-client rate limiter (single-instance demo scale)."""

from __future__ import annotations

import time
from collections import defaultdict, deque

from starlette.middleware.base import BaseHTTPMiddleware, RequestResponseEndpoint
from starlette.requests import Request
from starlette.responses import JSONResponse, Response


class BodySizeLimitMiddleware(BaseHTTPMiddleware):
    def __init__(self, app, max_bytes: int) -> None:  # type: ignore[no-untyped-def]
        super().__init__(app)
        self._max = max_bytes

    async def dispatch(self, request: Request, call_next: RequestResponseEndpoint) -> Response:
        length = request.headers.get("content-length")
        if length and length.isdigit() and int(length) > self._max:
            return JSONResponse({"error": {"code": "payload_too_large", "message": "Request body too large"}},
                                status_code=413)
        if request.method in ("POST", "PUT", "PATCH"):
            body = await request.body()
            if len(body) > self._max:
                return JSONResponse({"error": {"code": "payload_too_large", "message": "Request body too large"}},
                                    status_code=413)
        return await call_next(request)


class RateLimitMiddleware(BaseHTTPMiddleware):
    def __init__(self, app, per_minute: int) -> None:  # type: ignore[no-untyped-def]
        super().__init__(app)
        self._limit = per_minute
        self._hits: dict[str, deque[float]] = defaultdict(deque)

    async def dispatch(self, request: Request, call_next: RequestResponseEndpoint) -> Response:
        if self._limit <= 0 or request.url.path == "/api/health":
            return await call_next(request)
        auth = request.headers.get("authorization", "")
        key = auth[-32:] if auth else (request.client.host if request.client else "anon")
        now = time.monotonic()
        window = self._hits[key]
        while window and now - window[0] > 60:
            window.popleft()
        if len(window) >= self._limit:
            return JSONResponse({"error": {"code": "rate_limited", "message": "Too many requests"}},
                                status_code=429, headers={"Retry-After": "60"})
        window.append(now)
        return await call_next(request)
