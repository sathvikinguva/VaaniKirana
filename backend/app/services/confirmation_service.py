"""Pending AI operations (propose -> confirm -> execute) and audit records in Supabase."""

from __future__ import annotations

import logging
from datetime import datetime, timedelta, timezone
from typing import Any, NoReturn

from app.core.errors import AuthorizationError, ConflictError, NotFoundError
from app.repositories.supabase_repository import SupabaseRepository
from app.schemas.agent import OperationType
from app.services.store_service import ensure_uuid

logger = logging.getLogger(__name__)


def _now() -> datetime:
    return datetime.now(timezone.utc)


class ConfirmationService:
    def __init__(self, db: SupabaseRepository, ttl_seconds: int) -> None:
        self._db = db
        self._ttl = ttl_seconds

    async def create(self, user_id: str, store_id: str, op: OperationType, payload: dict[str, Any]) -> dict:
        now = _now()
        return await self._db.insert("pending_operations", {
            "user_id": user_id, "store_id": store_id, "operation_type": op.value, "payload": payload,
            "status": "PENDING", "created_at": now.isoformat(),
            "expires_at": (now + timedelta(seconds=self._ttl)).isoformat()})

    async def claim(self, operation_id: str, user_id: str) -> dict:
        """Atomically move PENDING -> CONFIRMING. Guarantees single confirmation."""
        ensure_uuid(operation_id, "operation id")
        rows = await self._db.update("pending_operations", {
            "id": f"eq.{operation_id}", "user_id": f"eq.{user_id}", "status": "eq.PENDING",
            "expires_at": f"gt.{_now().isoformat()}"},
            {"status": "CONFIRMING", "confirmed_at": _now().isoformat()})
        if rows:
            return rows[0]
        await self._raise_unclaimable(operation_id, user_id)

    async def reject(self, operation_id: str, user_id: str) -> dict:
        ensure_uuid(operation_id, "operation id")
        rows = await self._db.update("pending_operations", {
            "id": f"eq.{operation_id}", "user_id": f"eq.{user_id}", "status": "eq.PENDING"},
            {"status": "REJECTED"})
        if rows:
            return rows[0]
        await self._raise_unclaimable(operation_id, user_id)

    async def finish(self, operation_id: str, status: str, result: dict[str, Any]) -> None:
        await self._db.update("pending_operations", {"id": f"eq.{operation_id}", "status": "eq.CONFIRMING"},
                              {"status": status, "result": result})

    async def audit(self, user_id: str, store_id: str, operation_type: str, entity: str,
                    success: bool, details: dict[str, Any]) -> None:
        await self._db.insert("audit_logs", {
            "user_id": user_id, "store_id": store_id, "operation_type": operation_type,
            "entity_reference": entity, "result": "SUCCESS" if success else "FAILURE", "details": details})

    async def _raise_unclaimable(self, operation_id: str, user_id: str) -> NoReturn:
        rows = await self._db.select("pending_operations", {"id": f"eq.{operation_id}", "select": "*"})
        if not rows:
            raise NotFoundError("Operation not found")
        op = rows[0]
        if op["user_id"] != user_id:
            raise AuthorizationError("This operation belongs to another user")
        if op["status"] == "PENDING":
            await self._db.update("pending_operations", {"id": f"eq.{operation_id}", "status": "eq.PENDING"},
                                  {"status": "EXPIRED"})
            raise ConflictError("This proposal has expired. Please issue the command again.", code="expired")
        raise ConflictError(f"This proposal was already {op['status'].lower()}", code="already_processed")
