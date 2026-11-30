from __future__ import annotations

from app.core.errors import ValidationFailed
from app.graphs.customer_graph import build_customer_graph
from app.llm.model_factory import StructuredLLM
from app.schemas.agent import CustomerExtraction, CustomerParseResponse, ExtractedItem, ItemMatch
from app.services.catalog_service import CatalogService
from app.services.store_service import StoreService


class CustomerAgent:
    def __init__(self, llm: StructuredLLM, catalog: CatalogService, stores: StoreService) -> None:
        self._graph = build_customer_graph(llm, catalog)
        self._catalog = catalog
        self._stores = stores

    async def _names(self, store_ids: list[str]) -> dict[str, str]:
        names = await self._stores.store_names(store_ids)
        if len(names) != len(set(store_ids)):
            raise ValidationFailed("One or more selected stores are unavailable")
        return names

    async def parse(self, text: str, store_ids: list[str]) -> CustomerParseResponse:
        cleaned = text.strip()
        if not cleaned:
            raise ValidationFailed("The transcription is empty. Please speak or type your order.")
        names = await self._names(store_ids) if store_ids else {}
        state = await self._graph.ainvoke({"text": cleaned, "store_names": names})
        extraction: CustomerExtraction = state["extraction"]
        return CustomerParseResponse(extraction=extraction, source=state["source"],
                                     matches=state.get("matches", []), message=state.get("message", ""),
                                     usage=state.get("usage"))

    async def match(self, items: list[ExtractedItem], store_ids: list[str]) -> list[ItemMatch]:
        return self._catalog.match_items(items, await self._names(store_ids))
