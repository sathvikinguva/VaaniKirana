from __future__ import annotations

from fastapi import APIRouter, Depends

from app.core.dependencies import Container, get_container, require_role
from app.schemas.order import CheckoutRequest, CheckoutResult, CheckoutReview, CheckoutStoreGroup
from app.services.auth_service import CurrentUser

router = APIRouter(prefix="/api/checkout", tags=["checkout"])


@router.post("/review", response_model=CheckoutReview)
async def review(groups: list[CheckoutStoreGroup], _: CurrentUser = Depends(require_role("customer")),
                 c: Container = Depends(get_container)):
    """Server-computed review: store-wise lines, subtotals, total and warnings. Creates nothing."""
    return await c.checkout.review(groups)


@router.post("/confirm", response_model=CheckoutResult, status_code=201)
async def confirm(req: CheckoutRequest, user: CurrentUser = Depends(require_role("customer")),
                  c: Container = Depends(get_container)):
    """Atomically create one checkout session and one order per store (idempotent)."""
    return await c.checkout.confirm(user, req)
