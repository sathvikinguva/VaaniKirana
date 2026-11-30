"""Shared in-memory MOCK catalog repository.

Both the customer and shopkeeper experiences read and write this single source.
Data is loaded from JSON seed and persists for the life of the process only.
Replace this class with a database-backed implementation of `CatalogRepository`
to move to a real catalog without touching services or routes.
"""

from __future__ import annotations

import json
import re
import threading
import unicodedata
import uuid
from decimal import Decimal
from difflib import SequenceMatcher
from pathlib import Path
from typing import Protocol

from app.core.errors import NotFoundError, ValidationFailed
from app.schemas.catalog import NewProduct, Product

_TOKEN_RE = re.compile(r"[\wఀ-౿]+", re.UNICODE)


def normalize(text: str) -> str:
    return unicodedata.normalize("NFC", text).casefold().strip()


def tokens(text: str) -> set[str]:
    return set(_TOKEN_RE.findall(normalize(text)))


class CatalogRepository(Protocol):
    def list_for_store(self, store_id: str, include_inactive: bool = False) -> list[Product]: ...
    def get(self, product_id: str) -> Product: ...
    def search(self, store_ids: list[str], query: str, brand: str | None = None,
               limit: int = 5, include_inactive: bool = False) -> list[tuple[Product, float]]: ...
    def add(self, store_id: str, data: NewProduct) -> Product: ...
    def update_price(self, product_id: str, price: Decimal) -> Product: ...
    def update_stock(self, product_id: str, stock: Decimal) -> Product: ...
    def deactivate(self, product_id: str) -> Product: ...


class MockCatalogRepository:
    def __init__(self, seed_path: str | Path) -> None:
        self._seed_path = Path(seed_path)
        self._lock = threading.RLock()
        self._products: dict[str, Product] = {}
        self.reset()

    def reset(self) -> None:
        raw = json.loads(self._seed_path.read_text(encoding="utf-8"))
        products = {p["id"]: Product(**p) for p in raw["products"]}
        with self._lock:
            self._products = products

    # ---- reads -------------------------------------------------------
    def count(self) -> int:
        with self._lock:
            return len(self._products)

    def list_for_store(self, store_id: str, include_inactive: bool = False) -> list[Product]:
        with self._lock:
            items = [p.model_copy() for p in self._products.values() if p.store_id == store_id]
        if not include_inactive:
            items = [p for p in items if p.is_active]
        return sorted(items, key=lambda p: (p.category, p.name))

    def get(self, product_id: str) -> Product:
        with self._lock:
            product = self._products.get(product_id)
            if product is None:
                raise NotFoundError(f"Product '{product_id}' not found in catalog")
            return product.model_copy()

    def search(self, store_ids: list[str], query: str, brand: str | None = None,
               limit: int = 5, include_inactive: bool = False) -> list[tuple[Product, float]]:
        q = normalize(query)
        if not q:
            return []
        q_tokens = tokens(q)
        wanted_brand = normalize(brand) if brand else None
        with self._lock:
            pool = [p.model_copy() for p in self._products.values() if p.store_id in store_ids]
        results: list[tuple[Product, float]] = []
        for p in pool:
            if not include_inactive and not p.is_active:
                continue
            score = _score(p, q, q_tokens)
            if score <= 0:
                continue
            if wanted_brand:
                pb = normalize(p.brand or "")
                score += 15 if pb and (wanted_brand in pb or pb in wanted_brand) else -10
            results.append((p, round(min(score, 100.0), 1)))
        results.sort(key=lambda r: (-r[1], r[0].name))
        return results[:limit]

    # ---- writes ------------------------------------------------------
    def add(self, store_id: str, data: NewProduct) -> Product:
        with self._lock:
            duplicate = any(
                p.store_id == store_id and normalize(p.name) == normalize(data.name)
                and normalize(p.brand or "") == normalize(data.brand or "") and p.is_active
                for p in self._products.values()
            )
            if duplicate:
                raise ValidationFailed(f"'{data.name}' already exists in this store's catalog")
            product = Product(
                id=f"p-{uuid.uuid4().hex[:12]}",
                store_id=store_id,
                aliases=sorted({normalize(a) for a in [data.name, *data.aliases] if a.strip()}),
                price_uncertain=data.price is None,
                is_active=True,
                **data.model_dump(exclude={"aliases"}),
            )
            self._products[product.id] = product
            return product.model_copy()

    def update_price(self, product_id: str, price: Decimal) -> Product:
        if price < 0:
            raise ValidationFailed("Price cannot be negative")
        return self._mutate(product_id, price=price, price_uncertain=False)

    def update_stock(self, product_id: str, stock: Decimal) -> Product:
        if stock < 0:
            raise ValidationFailed("Stock cannot be negative")
        return self._mutate(product_id, stock=stock)

    def deactivate(self, product_id: str) -> Product:
        return self._mutate(product_id, is_active=False)

    def _mutate(self, product_id: str, **changes: object) -> Product:
        with self._lock:
            current = self._products.get(product_id)
            if current is None:
                raise NotFoundError(f"Product '{product_id}' not found in catalog")
            updated = Product(**{**current.model_dump(), **changes})
            self._products[product_id] = updated
            return updated.model_copy()


def _score(p: Product, q: str, q_tokens: set[str]) -> float:
    names = [normalize(p.name), *(normalize(a) for a in p.aliases)]
    if p.brand:
        names.append(normalize(f"{p.brand} {p.name}"))
    best = 0.0
    for n in names:
        if not n:
            continue
        if n == q:
            best = max(best, 100.0)
        elif q in n or n in q:
            best = max(best, 75.0)
        else:
            n_tokens = tokens(n)
            overlap = len(q_tokens & n_tokens)
            if overlap:
                best = max(best, 40.0 + 30.0 * overlap / max(len(q_tokens), 1))
            ratio = SequenceMatcher(None, q, n).ratio()
            if ratio >= 0.8:
                best = max(best, 60.0 * ratio)
    return best
