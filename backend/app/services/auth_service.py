"""Resolve the authenticated caller. Roles come from the database, never from the client."""

from __future__ import annotations

from dataclasses import dataclass
from typing import Literal

from app.core.errors import AuthenticationError, AuthorizationError
from app.core.security import JwtVerifier
from app.repositories.supabase_repository import SupabaseRepository

Role = Literal["customer", "shopkeeper", "admin"]


@dataclass(frozen=True)
class CurrentUser:
    id: str
    role: Role
    email: str | None
    token: str
    full_name: str = ""


class AuthService:
    def __init__(self, verifier: JwtVerifier, db: SupabaseRepository) -> None:
        self._verifier = verifier
        self._db = db

    async def authenticate(self, token: str) -> CurrentUser:
        verified = self._verifier.verify(token)
        profile = await self._db.get_profile(verified.user_id)
        if profile is None:
            raise AuthenticationError("No profile exists for this account")
        return CurrentUser(id=verified.user_id, role=profile["role"], email=verified.email,
                           token=verified.raw, full_name=profile.get("full_name") or "")

    async def require_store_access(self, user: CurrentUser, store_id: str) -> None:
        if user.role != "shopkeeper":
            raise AuthorizationError("Shopkeeper role required")
        if store_id not in await self._db.approved_store_ids(user.id):
            raise AuthorizationError("You are not an approved member of this store")
