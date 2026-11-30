from __future__ import annotations

import re

from app.core.errors import AuthorizationError, NotFoundError, ValidationFailed
from app.repositories.supabase_repository import SupabaseRepository
from app.schemas.store import Membership, Store
from app.services.auth_service import CurrentUser

_UUID_RE = re.compile(r"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")


def ensure_uuid(value: str, label: str = "id") -> str:
    if not _UUID_RE.match(value):
        raise ValidationFailed(f"Invalid {label}")
    return value


class StoreService:
    def __init__(self, db: SupabaseRepository) -> None:
        self._db = db

    async def list_stores(self, user: CurrentUser) -> list[Store]:
        rows = await self._db.select("stores", {"select": "*", "order": "name.asc"}, user_token=user.token)
        return [Store(**r) for r in rows]

    async def get_store(self, user: CurrentUser, store_id: str) -> Store:
        ensure_uuid(store_id, "store id")
        rows = await self._db.select("stores", {"id": f"eq.{store_id}", "select": "*"}, user_token=user.token)
        if not rows:
            raise NotFoundError("Store not found")
        return Store(**rows[0])

    async def store_names(self, store_ids: list[str]) -> dict[str, str]:
        for sid in store_ids:
            ensure_uuid(sid, "store id")
        if not store_ids:
            return {}
        rows = await self._db.select("stores", {
            "id": f"in.({','.join(store_ids)})", "is_active": "eq.true", "select": "id,name"})
        return {r["id"]: r["name"] for r in rows}

    async def request_membership(self, user: CurrentUser, store_id: str) -> Membership:
        ensure_uuid(store_id, "store id")
        if user.role != "shopkeeper":
            raise AuthorizationError("Only shopkeepers can request store membership")
        row = await self._db.rpc("request_store_membership", {"p_user": user.id, "p_store": store_id})
        return Membership(**row)

    async def my_memberships(self, user: CurrentUser) -> list[Membership]:
        rows = await self._db.select("store_memberships", {
            "user_id": f"eq.{user.id}", "select": "*,store:stores(*)", "order": "requested_at.desc"},
            user_token=user.token)
        return [Membership(**r) for r in rows]

    async def pending_memberships(self, user: CurrentUser) -> list[Membership]:
        self._require_admin(user)
        rows = await self._db.select("store_memberships", {
            "status": "eq.PENDING", "select": "*,store:stores(*)", "order": "requested_at.asc"})
        return [Membership(**r) for r in rows]

    async def review_membership(self, user: CurrentUser, membership_id: str, approve: bool) -> Membership:
        self._require_admin(user)
        ensure_uuid(membership_id, "membership id")
        row = await self._db.rpc("review_store_membership", {
            "p_admin": user.id, "p_membership_id": membership_id, "p_approve": approve})
        return Membership(**row)

    @staticmethod
    def _require_admin(user: CurrentUser) -> None:
        if user.role != "admin":
            raise AuthorizationError("Admin role required")
