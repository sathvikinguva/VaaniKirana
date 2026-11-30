"""Customer ordering workflow:
parse -> validate -> retrieve+match -> build reviewable cart -> END.
Checkout execution happens only after explicit customer confirmation (POST /api/checkout/confirm).
"""

from __future__ import annotations

import logging

from langgraph.graph import END, START, StateGraph

from app.graphs.state import CustomerState
from app.llm.deterministic import parse_customer_request
from app.llm.model_factory import LLMUnavailable, StructuredLLM
from app.llm.prompts import CUSTOMER_EXTRACTION_SYSTEM
from app.schemas.agent import CustomerExtraction, ParseSource
from app.services.catalog_service import CatalogService

logger = logging.getLogger(__name__)


def build_customer_graph(llm: StructuredLLM, catalog: CatalogService):
    async def parse(state: CustomerState) -> CustomerState:
        if llm.available:
            try:
                res = await llm.invoke(CustomerExtraction, CUSTOMER_EXTRACTION_SYSTEM, state["text"])
                return {"extraction": res.value, "source": res.source, "usage": res.usage}  # type: ignore[typeddict-item]
            except LLMUnavailable as exc:
                logger.warning("customer parse falling back to deterministic parser: %s", exc)
        return {"extraction": parse_customer_request(state["text"]), "source": ParseSource.DETERMINISTIC,
                "usage": None}

    def validate(state: CustomerState) -> CustomerState:
        ex = state["extraction"]
        seen: set[tuple[str, str | None]] = set()
        items = []
        for item in ex.items:
            key = (item.name, item.brand)
            if item.name and key not in seen:
                seen.add(key)
                items.append(item)
        ex = CustomerExtraction(intent=ex.intent if items else "unknown", items=items)
        update: CustomerState = {"extraction": ex}
        if not items:
            update["message"] = ("I couldn't find grocery items in that request. "
                                 "Please edit the text, e.g. '1 kg rice, 2 litres milk'.")
        return update

    def route_after_validate(state: CustomerState) -> str:
        has_items = bool(state["extraction"].items)
        return "match" if has_items and state.get("store_names") else END

    def match(state: CustomerState) -> CustomerState:
        return {"matches": catalog.match_items(state["extraction"].items, state["store_names"])}

    def build_cart(state: CustomerState) -> CustomerState:
        matches = state["matches"]
        pending = sum(1 for m in matches if m.status != "matched")
        msg = "All items matched. Review and add them to your cart." if not pending else \
            f"{pending} item(s) need your attention before adding to the cart."
        return {"message": msg}

    g = StateGraph(CustomerState)
    g.add_node("parse", parse)
    g.add_node("validate", validate)
    g.add_node("match", match)
    g.add_node("build_cart", build_cart)
    g.add_edge(START, "parse")
    g.add_edge("parse", "validate")
    g.add_conditional_edges("validate", route_after_validate, {"match": "match", END: END})
    g.add_edge("match", "build_cart")
    g.add_edge("build_cart", END)
    return g.compile()
