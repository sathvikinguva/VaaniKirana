"""Catalog reads and customer product matching (database-first; no LLM involved)."""

from __future__ import annotations

from decimal import Decimal

from app.repositories.mock_catalog_repository import CatalogRepository
from app.schemas.agent import ExtractedItem, ItemMatch, MatchCandidate
from app.schemas.catalog import Product, ProductOut, convert_quantity

MIN_MATCH_SCORE = 55.0
CLEAR_WINNER_MARGIN = 20.0
MAX_CANDIDATES = 6


def product_warnings(p: Product, quantity: Decimal | None) -> list[str]:
    warnings: list[str] = []
    if p.price is None or p.price_uncertain:
        warnings.append("Price needs shopkeeper confirmation")
    if p.stock is None:
        warnings.append("Availability needs shopkeeper confirmation")
    elif p.stock <= 0:
        warnings.append("Out of stock")
    elif quantity is not None and quantity > p.stock:
        warnings.append(f"Only {p.stock.normalize():f} {p.unit.value} in stock")
    return warnings


class CatalogService:
    def __init__(self, repo: CatalogRepository) -> None:
        self.repo = repo

    def list_store(self, store_id: str, include_inactive: bool = False) -> list[ProductOut]:
        return [ProductOut.of(p) for p in self.repo.list_for_store(store_id, include_inactive)]

    def search(self, store_ids: list[str], query: str, include_inactive: bool = False) -> list[ProductOut]:
        return [ProductOut.of(p) for p, _ in
                self.repo.search(store_ids, query, limit=10, include_inactive=include_inactive)]

    def match_items(self, items: list[ExtractedItem], store_names: dict[str, str]) -> list[ItemMatch]:
        return [self._match_one(item, store_names) for item in items]

    def _match_one(self, item: ExtractedItem, store_names: dict[str, str]) -> ItemMatch:
        hits = [(p, s) for p, s in self.repo.search(list(store_names), item.name, brand=item.brand,
                                                     limit=MAX_CANDIDATES) if s >= MIN_MATCH_SCORE]
        if not hits:
            return ItemMatch(item=item, status="not_found",
                             message=f"'{item.name}' is not in the selected stores' catalogs. "
                                     "Edit the name or search manually.")
        candidates: list[MatchCandidate] = []
        for p, score in hits:
            warnings: list[str] = []
            qty: Decimal | None = None
            if item.quantity is not None:
                from_unit = item.unit.value if item.unit else p.unit.value
                qty = convert_quantity(item.quantity, from_unit, p.unit.value)
                if item.unit is None:
                    warnings.append(f"Unit not specified; assumed {p.unit.value}")
                elif qty is None:
                    warnings.append(f"Sold per {p.unit.value}; '{item.unit.value}' cannot be converted. "
                                    "Edit the quantity.")
            candidates.append(MatchCandidate(product=ProductOut.of(p), store_name=store_names[p.store_id],
                                             score=score, quantity_in_product_unit=qty,
                                             warnings=warnings + product_warnings(p, qty)))

        if item.quantity is None:
            return ItemMatch(item=item, status="needs_input", candidates=candidates,
                             message=f"How much {item.name} do you need?")
        clear = len(candidates) == 1 or candidates[0].score - candidates[1].score >= CLEAR_WINNER_MARGIN
        if clear:
            return ItemMatch(item=item, status="matched", candidates=candidates[:1])
        return ItemMatch(item=item, status="ambiguous", candidates=candidates,
                         message=f"Several products match '{item.name}'. Please choose one.")
