"""Order retrieval (RLS-scoped) and shopkeeper status transitions."""

from __future__ import annotations

from app.core.errors import AuthorizationError, NotFoundError, ValidationFailed
from app.repositories.supabase_repository import SupabaseRepository
from app.schemas.order import (
    CheckoutAggregate,
    CheckoutSession,
    Order,
    OrderStatus,
    can_transition,
)
from app.services.auth_service import CurrentUser
from app.services.store_service import ensure_uuid

_ORDER_SELECT = ("*,store:stores(name),items:order_items(*),"
                 "history:order_status_history(old_status,new_status,changed_by,created_at)")


def _order(row: dict) -> Order:
    store = row.pop("store", None) or {}
    row["history"] = sorted(row.get("history") or [], key=lambda h: h["created_at"])
    return Order(**row, store_name=store.get("name"))


def aggregate_status(statuses: list[OrderStatus]) -> CheckoutAggregate:
    terminal_ok = {OrderStatus.COMPLETED}
    rejected = [s for s in statuses if s == OrderStatus.REJECTED]
    if statuses and len(rejected) == len(statuses):
        return "REJECTED"
    if all(s in terminal_ok or s == OrderStatus.REJECTED for s in statuses):
        return "PARTIALLY_REJECTED" if rejected else "COMPLETED"
    if any(s == OrderStatus.COMPLETED for s in statuses):
        return "PARTIALLY_COMPLETED"
    return "PARTIALLY_REJECTED" if rejected else "IN_PROGRESS"


class OrderService:
    def __init__(self, db: SupabaseRepository) -> None:
        self._db = db

    async def customer_checkouts(self, user: CurrentUser) -> list[CheckoutSession]:
        rows = await self._db.select("checkout_sessions", {
            "customer_id": f"eq.{user.id}",
            "select": f"*,orders({_ORDER_SELECT})",
            "order": "created_at.desc", "limit": "50"}, user_token=user.token)
        sessions: list[CheckoutSession] = []
        for r in rows:
            orders = [_order(o) for o in r.pop("orders", [])]
            sessions.append(CheckoutSession(
                id=r["id"], status=r["status"], total_amount=r["total_amount"], created_at=r["created_at"],
                aggregate_status=aggregate_status([o.status for o in orders]), orders=orders))
        return sessions

    async def get_order(self, user: CurrentUser, order_id: str) -> Order:
        ensure_uuid(order_id, "order id")
        rows = await self._db.select("orders", {"id": f"eq.{order_id}", "select": _ORDER_SELECT},
                                     user_token=user.token)
        if not rows:  # RLS hides orders the caller may not see
            raise NotFoundError("Order not found")
        return _order(rows[0])

    async def shopkeeper_orders(self, user: CurrentUser, store_id: str | None,
                                status: OrderStatus | None) -> list[Order]:
        if user.role != "shopkeeper":
            raise AuthorizationError("Shopkeeper role required")
        allowed = await self._db.approved_store_ids(user.id)
        if store_id:
            ensure_uuid(store_id, "store id")
            if store_id not in allowed:
                raise AuthorizationError("You are not an approved member of this store")
            allowed = {store_id}
        if not allowed:
            return []
        params = {"store_id": f"in.({','.join(sorted(allowed))})", "select": _ORDER_SELECT,
                  "order": "created_at.desc", "limit": "100"}
        if status:
            params["status"] = f"eq.{status.value}"
        rows = await self._db.select("orders", params, user_token=user.token)
        return [_order(r) for r in rows]

    async def update_status(self, user: CurrentUser, order_id: str, new_status: OrderStatus) -> Order:
        if user.role != "shopkeeper":
            raise AuthorizationError("Only store shopkeepers can change order status")
        order = await self.get_order(user, order_id)
        if order.store_id not in await self._db.approved_store_ids(user.id):
            raise AuthorizationError("You are not an approved member of this store")
        if not can_transition(order.status, new_status):
            raise ValidationFailed(f"Cannot change order from {order.status.value} to {new_status.value}")
        await self._db.rpc("update_order_status", {
            "p_order_id": order_id, "p_actor": user.id, "p_new_status": new_status.value})
        return await self.get_order(user, order_id)
