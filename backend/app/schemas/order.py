from __future__ import annotations

from datetime import datetime
from decimal import Decimal
from enum import Enum
from typing import Literal

from pydantic import BaseModel, Field

from app.schemas.catalog import Unit


class OrderStatus(str, Enum):
    PLACED = "PLACED"
    ACCEPTED = "ACCEPTED"
    PREPARING = "PREPARING"
    READY = "READY"
    COMPLETED = "COMPLETED"
    REJECTED = "REJECTED"


# Mirrors public.update_order_status in SQL; both layers enforce it.
ALLOWED_TRANSITIONS: dict[OrderStatus, frozenset[OrderStatus]] = {
    OrderStatus.PLACED: frozenset({OrderStatus.ACCEPTED, OrderStatus.REJECTED}),
    OrderStatus.ACCEPTED: frozenset({OrderStatus.PREPARING, OrderStatus.REJECTED}),
    OrderStatus.PREPARING: frozenset({OrderStatus.READY}),
    OrderStatus.READY: frozenset({OrderStatus.COMPLETED}),
    OrderStatus.COMPLETED: frozenset(),
    OrderStatus.REJECTED: frozenset(),
}


def can_transition(old: OrderStatus, new: OrderStatus) -> bool:
    return new in ALLOWED_TRANSITIONS[old]


# ---- checkout ---------------------------------------------------------
class CheckoutLine(BaseModel):
    product_id: str = Field(min_length=1, max_length=64)
    quantity: Decimal = Field(gt=0, le=Decimal("1000"), decimal_places=3)
    unit: Unit


class CheckoutStoreGroup(BaseModel):
    store_id: str
    items: list[CheckoutLine] = Field(min_length=1, max_length=50)


class CheckoutRequest(BaseModel):
    idempotency_key: str = Field(min_length=8, max_length=100, pattern=r"^[A-Za-z0-9_-]+$")
    stores: list[CheckoutStoreGroup] = Field(min_length=1, max_length=10)
    # The total the customer reviewed; the server recomputes and rejects mismatches.
    expected_total: Decimal = Field(ge=0, decimal_places=2)


class ReviewLine(BaseModel):
    product_id: str
    product_name: str
    quantity: Decimal
    unit: Unit
    unit_price: Decimal | None
    line_total: Decimal | None
    price_uncertain: bool
    warnings: list[str] = []


class ReviewStoreGroup(BaseModel):
    store_id: str
    store_name: str
    items: list[ReviewLine]
    subtotal: Decimal
    has_uncertain_prices: bool


class CheckoutReview(BaseModel):
    stores: list[ReviewStoreGroup]
    total: Decimal
    warnings: list[str]
    can_confirm: bool


class CheckoutResult(BaseModel):
    checkout_session_id: str
    replayed: bool


# ---- orders -----------------------------------------------------------
class OrderItem(BaseModel):
    id: str
    product_snapshot_id: str
    product_name: str
    quantity: Decimal
    unit: str
    unit_price: Decimal | None
    line_total: Decimal | None
    price_uncertain: bool = False


class StatusChange(BaseModel):
    old_status: OrderStatus | None
    new_status: OrderStatus
    changed_by: str
    created_at: datetime


class Order(BaseModel):
    id: str
    checkout_session_id: str
    store_id: str
    store_name: str | None = None
    customer_id: str
    status: OrderStatus
    subtotal: Decimal
    has_uncertain_prices: bool = False
    created_at: datetime
    updated_at: datetime
    items: list[OrderItem] = []
    history: list[StatusChange] = []


CheckoutAggregate = Literal["IN_PROGRESS", "COMPLETED", "PARTIALLY_REJECTED", "REJECTED", "PARTIALLY_COMPLETED"]


class CheckoutSession(BaseModel):
    id: str
    status: str
    aggregate_status: CheckoutAggregate
    total_amount: Decimal
    created_at: datetime
    orders: list[Order]


class StatusUpdate(BaseModel):
    status: OrderStatus
