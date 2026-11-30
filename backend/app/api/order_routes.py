from __future__ import annotations

from fastapi import APIRouter, Depends

from app.core.dependencies import Container, current_user, get_container, require_role
from app.schemas.order import CheckoutSession, Order, OrderStatus, StatusUpdate
from app.services.auth_service import CurrentUser

router = APIRouter(prefix="/api", tags=["orders"])


@router.get("/orders", response_model=list[CheckoutSession])
async def my_orders(user: CurrentUser = Depends(require_role("customer")), c: Container = Depends(get_container)):
    """Customer's checkout sessions, each with its independent store orders."""
    return await c.orders.customer_checkouts(user)


@router.get("/orders/{order_id}", response_model=Order)
async def get_order(order_id: str, user: CurrentUser = Depends(current_user), c: Container = Depends(get_container)):
    return await c.orders.get_order(user, order_id)


@router.get("/shopkeeper/orders", response_model=list[Order])
async def shop_orders(store_id: str | None = None, status: OrderStatus | None = None,
                      user: CurrentUser = Depends(require_role("shopkeeper")),
                      c: Container = Depends(get_container)):
    return await c.orders.shopkeeper_orders(user, store_id, status)


@router.patch("/orders/{order_id}/status", response_model=Order)
async def update_status(order_id: str, body: StatusUpdate,
                        user: CurrentUser = Depends(require_role("shopkeeper")),
                        c: Container = Depends(get_container)):
    return await c.orders.update_status(user, order_id, body.status)
