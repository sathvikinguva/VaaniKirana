"""Supabase (PostgREST) data access for transactional data.

Two credentials are used:
* the caller's own JWT for reads, so PostgreSQL RLS restricts what is returned;
* the server-only service-role key for trusted RPCs and internal writes. The backend
  passes the actor ID taken from a verified JWT; the RPCs re-check authorization.
"""

from __future__ import annotations

import logging
from typing import Any

import httpx

from app.core.config import Settings
from app.core.errors import (
    AppError,
    AuthorizationError,
    ConfigurationError,
    ConflictError,
    NotFoundError,
    UpstreamError,
    ValidationFailed,
)

logger = logging.getLogger(__name__)

_PG_ERRORS: dict[str, type[AppError]] = {
    "42501": AuthorizationError,
    "P0002": NotFoundError,
    "22023": ValidationFailed,
    "22P02": ValidationFailed,
    "23505": ConflictError,
    "23514": ValidationFailed,
}


class SupabaseRepository:
    def __init__(self, settings: Settings, client: httpx.AsyncClient | None = None) -> None:
        self._settings = settings
        self._client = client or httpx.AsyncClient(timeout=settings.supabase_timeout_seconds)
        self._rest = f"{settings.supabase_url.rstrip('/')}/rest/v1"

    async def aclose(self) -> None:
        await self._client.aclose()

    # ---- low level ---------------------------------------------------
    def _headers(self, user_token: str | None) -> dict[str, str]:
        if not self._settings.supabase_configured:
            raise ConfigurationError("Supabase is not configured on the server")
        if user_token:
            key, bearer = self._settings.supabase_anon_key, user_token
        else:
            key = bearer = self._settings.supabase_service_role_key
        return {"apikey": key, "Authorization": f"Bearer {bearer}", "Content-Type": "application/json"}

    async def _request(self, method: str, path: str, *, user_token: str | None = None,
                       params: dict[str, str] | None = None, json: Any = None,
                       prefer: str | None = None) -> Any:
        headers = self._headers(user_token)
        if prefer:
            headers["Prefer"] = prefer
        try:
            resp = await self._client.request(method, f"{self._rest}/{path}", params=params,
                                              json=json, headers=headers)
        except httpx.HTTPError as exc:
            logger.warning("supabase request failed: %s", type(exc).__name__)
            raise UpstreamError("Database is temporarily unreachable") from exc
        if resp.status_code >= 400:
            raise _map_error(resp)
        if resp.status_code == 204 or not resp.content:
            return None
        return resp.json()

    async def rpc(self, fn: str, args: dict[str, Any]) -> Any:
        return await self._request("POST", f"rpc/{fn}", json=args)

    async def select(self, table: str, params: dict[str, str], *, user_token: str | None = None) -> list[dict]:
        return await self._request("GET", table, params=params, user_token=user_token) or []

    async def insert(self, table: str, row: dict[str, Any]) -> dict:
        data = await self._request("POST", table, json=row, prefer="return=representation")
        return data[0]

    async def update(self, table: str, filters: dict[str, str], changes: dict[str, Any]) -> list[dict]:
        return await self._request("PATCH", table, params=filters, json=changes,
                                   prefer="return=representation") or []

    # ---- domain helpers ---------------------------------------------
    async def get_profile(self, user_id: str) -> dict | None:
        rows = await self.select("profiles", {"id": f"eq.{user_id}", "select": "*"})
        return rows[0] if rows else None

    async def approved_store_ids(self, user_id: str) -> set[str]:
        rows = await self.select("store_memberships", {
            "user_id": f"eq.{user_id}", "status": "eq.APPROVED", "select": "store_id"})
        return {r["store_id"] for r in rows}

    async def active_store_ids(self) -> set[str]:
        rows = await self.select("stores", {"is_active": "eq.true", "select": "id"})
        return {r["id"] for r in rows}


def _map_error(resp: httpx.Response) -> AppError:
    try:
        body = resp.json()
    except ValueError:
        body = {}
    code = str(body.get("code", ""))
    message = str(body.get("message") or "Database request failed")
    exc_type = _PG_ERRORS.get(code)
    if exc_type:
        return exc_type(message)
    if resp.status_code in (401, 403):
        return AuthorizationError("Not permitted by database policy")
    logger.error("supabase error status=%s code=%s", resp.status_code, code)
    return UpstreamError("Database request failed")
