"""Shopkeeper catalog workflows.

Proposal graph:  understand -> identify -> retrieve -> build proposal -> authorize -> persist -> END
Execution graph: revalidate -> execute -> audit -> END   (only after explicit confirmation)
The LLM only proposes; the backend validates everything and the shopkeeper confirms.
"""

from __future__ import annotations

import logging
from decimal import Decimal
from typing import Any, Awaitable, Callable

from langgraph.graph import END, START, StateGraph

from app.core.errors import AppError, ConflictError, NotFoundError, ValidationFailed
from app.graphs.state import ExecutionState, ShopkeeperState
from app.llm.deterministic import parse_shopkeeper_command
from app.llm.model_factory import LLMUnavailable, StructuredLLM
from app.llm.prompts import SHOPKEEPER_COMMAND_SYSTEM
from app.repositories.mock_catalog_repository import CatalogRepository
from app.schemas.agent import OperationType, ParseSource, Proposal, ShopkeeperIntent
from app.schemas.catalog import NewProduct, Product, ProductOut, convert_quantity
from app.services.confirmation_service import ConfirmationService

logger = logging.getLogger(__name__)

AuthorizeFn = Callable[[str, str], Awaitable[None]]


def _fmt(v: Decimal | None, unit: str = "") -> str:
    if v is None:
        return "unknown"
    return f"{v.normalize():f}{(' ' + unit) if unit else ''}"


def _clarify(state: ShopkeeperState, summary: str, candidates: list[Product] | None = None) -> ShopkeeperState:
    intent = state.get("intent")
    op = OperationType(intent.operation) if intent and intent.operation != "UNKNOWN" else None
    return {"done": True, "proposal": Proposal(
        operation_id=None, operation_type=op, store_id=state["store_id"], status="NEEDS_CLARIFICATION",
        summary=summary, candidates=[ProductOut.of(p) for p in candidates or []],
        source=state.get("source"), usage=state.get("usage"))}


def build_shopkeeper_graph(llm: StructuredLLM, catalog: CatalogRepository,
                           confirmations: ConfirmationService, authorize: AuthorizeFn):
    async def understand(state: ShopkeeperState) -> ShopkeeperState:
        if llm.available:
            try:
                res = await llm.invoke(ShopkeeperIntent, SHOPKEEPER_COMMAND_SYSTEM, state["text"])
                return {"intent": res.value, "source": res.source, "usage": res.usage}  # type: ignore[typeddict-item]
            except LLMUnavailable as exc:
                logger.warning("shopkeeper parse falling back to deterministic parser: %s", exc)
        return {"intent": parse_shopkeeper_command(state["text"]), "source": ParseSource.DETERMINISTIC,
                "usage": None}

    def from_explicit(state: ShopkeeperState) -> ShopkeeperState:
        e = state["explicit"] or {}
        intent = ShopkeeperIntent(operation=e["operation"], product_name=e.get("name"), brand=e.get("brand"),
                                  unit=e.get("unit"), price=e.get("price"), stock=e.get("stock"),
                                  category=e.get("category"))
        return {"intent": intent, "context_product_id": e.get("product_id"), "source": None, "usage": None}

    def identify(state: ShopkeeperState) -> ShopkeeperState:
        i = state["intent"]
        if i.operation == "UNKNOWN":
            return _clarify(state, "I didn't understand that command. Try e.g. 'Change atta price to 100' "
                                   "or 'Set rice stock to 25 kg'.")
        has_target = bool(i.product_name) or (bool(state.get("context_product_id")) and i.operation != "ADD_PRODUCT")
        if not has_target:
            return _clarify(state, "Which product? Please say the product name or select it.")
        if i.operation == "UPDATE_PRICE" and i.price is None:
            return _clarify(state, "What should the new price be?")
        if i.operation == "UPDATE_STOCK" and i.stock is None:
            return _clarify(state, "What should the new stock quantity be?")
        if i.operation == "ADD_PRODUCT" and i.unit is None:
            return _clarify(state, "What unit is this product sold in (kg, litre, packet, piece...)?")
        return {}

    def retrieve(state: ShopkeeperState) -> ShopkeeperState:
        i = state["intent"]
        store_id = state["store_id"]
        if i.operation == "ADD_PRODUCT":
            dupes = [p for p, s in catalog.search([store_id], i.product_name or "", brand=i.brand, limit=3)
                     if s >= 100]
            return {"product": None, "candidates": dupes}
        ctx = state.get("context_product_id")
        if ctx:
            product = catalog.get(ctx)
            if product.store_id != store_id:
                raise NotFoundError("Product not found in this store")
            return {"product": product, "candidates": []}
        include_inactive = i.operation == "SEARCH_PRODUCT"
        hits = catalog.search([store_id], i.product_name or "", brand=i.brand, limit=6,
                              include_inactive=include_inactive)
        hits = [(p, s) for p, s in hits if s >= 55]
        if i.operation == "SEARCH_PRODUCT":
            return {"product": None, "candidates": [p for p, _ in hits]}
        if not hits:
            return _clarify(state, f"No product matching '{i.product_name}' in your catalog.")
        if len(hits) > 1 and hits[0][1] - hits[1][1] < 20:
            return _clarify(state, f"Several products match '{i.product_name}'. Select the one you mean.",
                            [p for p, _ in hits])
        return {"product": hits[0][0], "candidates": []}

    def build_proposal(state: ShopkeeperState) -> ShopkeeperState:
        i = state["intent"]
        op = OperationType(i.operation)
        store_id = state["store_id"]
        base = dict(operation_id=None, operation_type=op, store_id=store_id, source=state.get("source"),
                    usage=state.get("usage"))
        if op is OperationType.SEARCH_PRODUCT:
            found = state.get("candidates") or []
            return {"done": True, "proposal": Proposal(
                **base, status="SEARCH_RESULTS", candidates=[ProductOut.of(p) for p in found],
                summary=f"Found {len(found)} product(s) for '{i.product_name}'." if found
                else f"No products found for '{i.product_name}'.")}

        if op is OperationType.ADD_PRODUCT:
            if state.get("candidates"):
                return _clarify(state, f"'{i.product_name}' already exists in your catalog.", state["candidates"])
            new = NewProduct(name=(i.product_name or "").strip().title(), brand=i.brand, unit=i.unit,  # type: ignore[arg-type]
                             price=i.price, stock=i.stock, category=i.category or "General")
            payload = {"new_product": new.model_dump(mode="json")}
            summary = (f"Add '{new.name}' sold per {new.unit.value}, price "
                       f"{'₹' + _fmt(new.price) if new.price is not None else 'not set (uncertain)'}, "
                       f"stock {_fmt(new.stock, new.unit.value)}")
            return {"proposal": Proposal(**base, status="PENDING", summary=summary, payload=payload,
                                         current_value=None, proposed_value=new.name)}

        p: Product = state["product"]  # type: ignore[assignment]
        payload: dict[str, Any] = {"product_id": p.id, "product_name": p.name}
        if op is OperationType.UPDATE_PRICE:
            payload |= {"current_price": None if p.price is None else str(p.price), "new_price": str(i.price)}
            cur, new_v = f"₹{_fmt(p.price)}", f"₹{_fmt(i.price)}"
            summary = f"Change price of {p.name} from {cur} to {new_v} per {p.unit.value}"
        elif op is OperationType.UPDATE_STOCK:
            stock = i.stock
            if i.unit is not None:
                stock = convert_quantity(i.stock, i.unit.value, p.unit.value)  # type: ignore[arg-type]
                if stock is None:
                    return _clarify(state, f"{p.name} is stocked in {p.unit.value}, not {i.unit.value}.")
            payload |= {"current_stock": None if p.stock is None else str(p.stock), "new_stock": str(stock)}
            cur, new_v = _fmt(p.stock, p.unit.value), _fmt(stock, p.unit.value)
            summary = f"Set stock of {p.name} from {cur} to {new_v}"
        else:  # DEACTIVATE_PRODUCT
            if not p.is_active:
                return _clarify(state, f"{p.name} is already inactive.")
            cur, new_v = "active", "inactive"
            summary = f"Deactivate {p.name} (customers will no longer see it)"
        return {"proposal": Proposal(**base, status="PENDING", summary=summary, payload=payload,
                                     product=ProductOut.of(p), current_value=cur, proposed_value=new_v)}

    async def authorize_node(state: ShopkeeperState) -> ShopkeeperState:
        await authorize(state["user_id"], state["store_id"])
        return {}

    async def persist(state: ShopkeeperState) -> ShopkeeperState:
        proposal = state["proposal"]
        row = await confirmations.create(state["user_id"], state["store_id"], proposal.operation_type,  # type: ignore[arg-type]
                                         {**proposal.payload, "summary": proposal.summary})
        return {"proposal": Proposal.model_validate({**proposal.model_dump(), "operation_id": row["id"],
                                                     "expires_at": row["expires_at"]})}

    def stop_if_done(next_node: str) -> Callable[[ShopkeeperState], str]:
        return lambda s: END if s.get("done") else next_node

    g = StateGraph(ShopkeeperState)
    g.add_node("understand", understand)
    g.add_node("from_explicit", from_explicit)
    g.add_node("identify", identify)
    g.add_node("retrieve", retrieve)
    g.add_node("build_proposal", build_proposal)
    g.add_node("authorize", authorize_node)
    g.add_node("persist", persist)
    g.add_conditional_edges(START, lambda s: "from_explicit" if s.get("explicit") else "understand",
                            {"from_explicit": "from_explicit", "understand": "understand"})
    g.add_edge("understand", "identify")
    g.add_edge("from_explicit", "identify")
    g.add_conditional_edges("identify", stop_if_done("retrieve"), {"retrieve": "retrieve", END: END})
    g.add_conditional_edges("retrieve", stop_if_done("build_proposal"), {"build_proposal": "build_proposal", END: END})
    g.add_conditional_edges("build_proposal", stop_if_done("authorize"), {"authorize": "authorize", END: END})
    g.add_edge("authorize", "persist")
    g.add_edge("persist", END)
    return g.compile()


def build_execution_graph(catalog: CatalogRepository, confirmations: ConfirmationService,
                          authorize: AuthorizeFn):
    async def revalidate(state: ExecutionState) -> ExecutionState:
        op = state["operation"]
        try:
            await authorize(state["user_id"], op["store_id"])
            payload = op["payload"]
            kind = OperationType(op["operation_type"])
            if kind is OperationType.ADD_PRODUCT:
                NewProduct(**payload["new_product"])
                return {"error": None}
            p = catalog.get(payload["product_id"])
            if p.store_id != op["store_id"]:
                raise ValidationFailed("Product does not belong to this store")
            if not p.is_active:
                raise ConflictError("Product is no longer active")
            if kind is OperationType.UPDATE_PRICE and _dec(payload.get("current_price")) != p.price:
                raise ConflictError("Price changed since the proposal was created")
            if kind is OperationType.UPDATE_STOCK and _dec(payload.get("current_stock")) != p.stock:
                raise ConflictError("Stock changed since the proposal was created")
            return {"product": p, "error": None}
        except AppError as exc:
            return {"error": exc.message, "error_code": exc.code}

    def execute(state: ExecutionState) -> ExecutionState:
        op = state["operation"]
        payload = op["payload"]
        try:
            kind = OperationType(op["operation_type"])
            if kind is OperationType.ADD_PRODUCT:
                product = catalog.add(op["store_id"], NewProduct(**payload["new_product"]))
            elif kind is OperationType.UPDATE_PRICE:
                product = catalog.update_price(payload["product_id"], Decimal(payload["new_price"]))
            elif kind is OperationType.UPDATE_STOCK:
                product = catalog.update_stock(payload["product_id"], Decimal(payload["new_stock"]))
            elif kind is OperationType.DEACTIVATE_PRODUCT:
                product = catalog.deactivate(payload["product_id"])
            else:
                raise ValidationFailed("Operation is not executable")
            return {"product": product, "error": None}
        except AppError as exc:
            return {"error": exc.message, "error_code": exc.code}

    async def audit(state: ExecutionState) -> ExecutionState:
        op = state["operation"]
        ok = not state.get("error")
        product = state.get("product")
        entity = product.id if product else str(op["payload"].get("product_id", op["id"]))
        await confirmations.audit(state["user_id"], op["store_id"], op["operation_type"], entity, ok,
                                  {"operation_id": op["id"], "error": state.get("error"),
                                   "summary": op["payload"].get("summary")})
        await confirmations.finish(op["id"], "EXECUTED" if ok else "FAILED",
                                   {"product_id": product.id if product else None, "error": state.get("error")})
        return {}

    g = StateGraph(ExecutionState)
    g.add_node("revalidate", revalidate)
    g.add_node("execute", execute)
    g.add_node("audit", audit)
    g.add_edge(START, "revalidate")
    g.add_conditional_edges("revalidate", lambda s: "audit" if s.get("error") else "execute",
                            {"audit": "audit", "execute": "execute"})
    g.add_edge("execute", "audit")
    g.add_edge("audit", END)
    return g.compile()


def _dec(v: Any) -> Decimal | None:
    return None if v is None else Decimal(str(v))
