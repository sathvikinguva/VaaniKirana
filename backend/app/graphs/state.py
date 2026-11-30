"""LangGraph state. Only what is needed for one request is held; nothing authoritative
(authorization, transactions) relies on LLM memory."""

from __future__ import annotations

from typing import Any, TypedDict

from app.schemas.agent import (
    CustomerExtraction,
    ItemMatch,
    ParseSource,
    Proposal,
    ShopkeeperIntent,
    TokenUsage,
)
from app.schemas.catalog import Product


class CustomerState(TypedDict, total=False):
    text: str
    store_names: dict[str, str]
    extraction: CustomerExtraction
    source: ParseSource
    usage: TokenUsage | None
    matches: list[ItemMatch]
    message: str


class ShopkeeperState(TypedDict, total=False):
    user_id: str
    store_id: str
    text: str
    context_product_id: str | None
    explicit: dict[str, Any] | None  # structured manual request (skips the LLM)
    intent: ShopkeeperIntent
    source: ParseSource | None
    usage: TokenUsage | None
    product: Product | None
    candidates: list[Product]
    proposal: Proposal
    done: bool


class ExecutionState(TypedDict, total=False):
    user_id: str
    operation: dict[str, Any]
    product: Product | None
    error: str | None
    error_code: str | None
