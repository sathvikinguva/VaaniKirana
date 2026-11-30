"""Server-side checkout review and atomic, idempotent multi-store order creation."""

from __future__ import annotations

from decimal import ROUND_HALF_UP, Decimal

from app.core.errors import AuthorizationError, ConflictError, NotFoundError, ValidationFailed
from app.repositories.mock_catalog_repository import CatalogRepository
from app.repositories.supabase_repository import SupabaseRepository
from app.schemas.catalog import convert_quantity
from app.schemas.order import (
    CheckoutRequest,
    CheckoutResult,
    CheckoutReview,
    CheckoutStoreGroup,
    ReviewLine,
    ReviewStoreGroup,
)
from app.services.auth_service import CurrentUser
from app.services.catalog_service import product_warnings
from app.services.store_service import StoreService

CENT = Decimal("0.01")


def money(v: Decimal) -> Decimal:
    return v.quantize(CENT, rounding=ROUND_HALF_UP)


class CheckoutService:
    def __init__(self, catalog: CatalogRepository, stores: StoreService, db: SupabaseRepository) -> None:
        self._catalog = catalog
        self._stores = stores
        self._db = db

    async def review(self, groups: list[CheckoutStoreGroup]) -> CheckoutReview:
        store_ids = [g.store_id for g in groups]
        if len(set(store_ids)) != len(store_ids):
            raise ValidationFailed("Each store may appear only once in a checkout")
        names = await self._stores.store_names(store_ids)
        missing = set(store_ids) - set(names)
        if missing:
            raise NotFoundError("One or more stores are unavailable")
        return build_review(self._catalog, groups, names)

    async def confirm(self, user: CurrentUser, req: CheckoutRequest) -> CheckoutResult:
        if user.role != "customer":
            raise AuthorizationError("Only customers can place orders")
        review = await self.review(req.stores)
        if not review.can_confirm:
            raise ValidationFailed("Checkout has blocking issues: " + "; ".join(review.warnings))
        if money(req.expected_total) != review.total:
            raise ConflictError("Prices or availability changed since review. Please review the cart again.",
                                code="review_stale")
        payload = [
            {"store_id": g.store_id, "items": [
                {"product_snapshot_id": line.product_id, "product_name": line.product_name,
                 "quantity": str(line.quantity), "unit": line.unit.value,
                 "unit_price": None if line.price_uncertain else str(line.unit_price)}
                for line in g.items]}
            for g in review.stores
        ]
        result = await self._db.rpc("create_checkout", {
            "p_customer_id": user.id, "p_idempotency_key": req.idempotency_key, "p_orders": payload})
        return CheckoutResult(checkout_session_id=result["checkout_session_id"], replayed=result["replayed"])


def build_review(catalog: CatalogRepository, groups: list[CheckoutStoreGroup],
                 store_names: dict[str, str]) -> CheckoutReview:
    blocking: list[str] = []
    notes: list[str] = []
    out_groups: list[ReviewStoreGroup] = []
    total = Decimal(0)
    for g in groups:
        lines: list[ReviewLine] = []
        subtotal = Decimal(0)
        uncertain_any = False
        seen: set[str] = set()
        for item in g.items:
            if item.product_id in seen:
                raise ValidationFailed("A product appears twice in the same store order; combine quantities")
            seen.add(item.product_id)
            p = catalog.get(item.product_id)
            if p.store_id != g.store_id:
                raise ValidationFailed(f"'{p.name}' does not belong to {store_names[g.store_id]}")
            if not p.is_active:
                blocking.append(f"{p.name} is no longer available at {store_names[g.store_id]}")
            qty = convert_quantity(item.quantity, item.unit.value, p.unit.value)
            if qty is None:
                raise ValidationFailed(f"{p.name} is sold per {p.unit.value}, not {item.unit.value}")
            qty = qty.quantize(Decimal("0.001"))
            if qty <= 0:
                raise ValidationFailed(f"Quantity for {p.name} is too small")
            warnings = product_warnings(p, qty)
            if p.stock is not None and qty > p.stock:
                blocking.append(f"{p.name}: only {p.stock.normalize():f} {p.unit.value} available "
                                f"at {store_names[g.store_id]}")
            uncertain = p.price is None or p.price_uncertain
            line_total = None if uncertain else money(qty * p.price)  # type: ignore[operator]
            if uncertain:
                uncertain_any = True
                notes.append(f"{p.name} at {store_names[g.store_id]}: price will be confirmed by the shopkeeper")
            else:
                subtotal += line_total  # type: ignore[operator]
            lines.append(ReviewLine(product_id=p.id, product_name=p.name, quantity=qty, unit=p.unit,
                                    unit_price=p.price, line_total=line_total, price_uncertain=uncertain,
                                    warnings=warnings))
        subtotal = money(subtotal)
        total += subtotal
        out_groups.append(ReviewStoreGroup(store_id=g.store_id, store_name=store_names[g.store_id],
                                           items=lines, subtotal=subtotal, has_uncertain_prices=uncertain_any))
    return CheckoutReview(stores=out_groups, total=money(total), warnings=blocking + notes,
                          can_confirm=not blocking)
