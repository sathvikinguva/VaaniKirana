from __future__ import annotations

from fastapi import APIRouter, Depends, Query

from app.core.dependencies import Container, current_user, get_container, require_role
from app.schemas.catalog import ProductOut
from app.schemas.store import Membership, MembershipReview, Profile, Store
from app.services.auth_service import CurrentUser
from app.services.store_service import ensure_uuid

router = APIRouter(prefix="/api", tags=["stores"])


@router.get("/me", response_model=Profile)
async def me(user: CurrentUser = Depends(current_user), c: Container = Depends(get_container)) -> Profile:
    profile = await c.db.get_profile(user.id)
    return Profile(**profile)  # type: ignore[arg-type]


@router.get("/stores", response_model=list[Store])
async def list_stores(user: CurrentUser = Depends(current_user), c: Container = Depends(get_container)):
    return await c.stores.list_stores(user)


@router.get("/stores/{store_id}", response_model=Store)
async def get_store(store_id: str, user: CurrentUser = Depends(current_user), c: Container = Depends(get_container)):
    return await c.stores.get_store(user, store_id)


@router.post("/stores/{store_id}/membership-request", response_model=Membership)
async def request_membership(store_id: str, user: CurrentUser = Depends(require_role("shopkeeper")),
                             c: Container = Depends(get_container)):
    return await c.stores.request_membership(user, store_id)


@router.get("/shopkeeper/membership", response_model=list[Membership])
async def my_memberships(user: CurrentUser = Depends(require_role("shopkeeper")),
                         c: Container = Depends(get_container)):
    return await c.stores.my_memberships(user)


@router.get("/admin/memberships/pending", response_model=list[Membership])
async def pending_memberships(user: CurrentUser = Depends(require_role("admin")),
                              c: Container = Depends(get_container)):
    return await c.stores.pending_memberships(user)


@router.post("/admin/memberships/{membership_id}/review", response_model=Membership)
async def review_membership(membership_id: str, body: MembershipReview,
                            user: CurrentUser = Depends(require_role("admin")),
                            c: Container = Depends(get_container)):
    return await c.stores.review_membership(user, membership_id, body.approve)


@router.get("/catalog/{store_id}", response_model=list[ProductOut], tags=["catalog"])
async def store_catalog(store_id: str, q: str | None = Query(default=None, max_length=80),
                        include_inactive: bool = False,
                        user: CurrentUser = Depends(current_user), c: Container = Depends(get_container)):
    """Mock catalog for one store. Inactive products are visible only to the store's shopkeepers."""
    ensure_uuid(store_id, "store id")
    await c.stores.get_store(user, store_id)
    if include_inactive:
        await c.auth.require_store_access(user, store_id)
    if q:
        return c.catalog.search([store_id], q, include_inactive=include_inactive)
    return c.catalog.list_store(store_id, include_inactive=include_inactive)
