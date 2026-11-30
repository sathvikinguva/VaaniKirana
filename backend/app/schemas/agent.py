"""Schemas for AI workflows. LLM output is ALWAYS validated against these models."""

from __future__ import annotations

from datetime import datetime
from decimal import Decimal
from enum import Enum
from typing import Literal

from pydantic import BaseModel, Field, field_validator

from app.schemas.catalog import ProductOut, Unit


# ---- customer -----------------------------------------------------------
class ExtractedItem(BaseModel):
    name: str = Field(min_length=1, max_length=80, description="Product name in English, singular, lowercase")
    quantity: Decimal | None = Field(default=None, gt=0, le=Decimal("1000"))
    unit: Unit | None = None
    brand: str | None = Field(default=None, max_length=60)
    attributes: list[str] = Field(default_factory=list, max_length=5)

    @field_validator("name")
    @classmethod
    def _clean(cls, v: str) -> str:
        return v.strip().lower()


class CustomerExtraction(BaseModel):
    intent: Literal["create_order", "unknown"]
    items: list[ExtractedItem] = Field(default_factory=list, max_length=25)


class ParseSource(str, Enum):
    PRIMARY = "primary"
    FALLBACK = "fallback"
    DETERMINISTIC = "deterministic"


class TokenUsage(BaseModel):
    input_tokens: int = 0
    output_tokens: int = 0
    total_tokens: int = 0


class CustomerParseRequest(BaseModel):
    text: str = Field(min_length=1, max_length=1000)
    store_ids: list[str] = Field(default_factory=list, max_length=10)


class MatchCandidate(BaseModel):
    product: ProductOut
    store_name: str
    score: float
    quantity_in_product_unit: Decimal | None
    warnings: list[str] = []


class ItemMatch(BaseModel):
    item: ExtractedItem
    status: Literal["matched", "ambiguous", "not_found", "needs_input"]
    candidates: list[MatchCandidate] = []
    message: str = ""


class CustomerParseResponse(BaseModel):
    extraction: CustomerExtraction
    source: ParseSource
    matches: list[ItemMatch] = []
    message: str = ""
    usage: TokenUsage | None = None


class CustomerMatchRequest(BaseModel):
    items: list[ExtractedItem] = Field(min_length=1, max_length=25)
    store_ids: list[str] = Field(min_length=1, max_length=10)


# ---- shopkeeper ---------------------------------------------------------
class OperationType(str, Enum):
    ADD_PRODUCT = "ADD_PRODUCT"
    SEARCH_PRODUCT = "SEARCH_PRODUCT"
    UPDATE_PRICE = "UPDATE_PRICE"
    UPDATE_STOCK = "UPDATE_STOCK"
    DEACTIVATE_PRODUCT = "DEACTIVATE_PRODUCT"


class ShopkeeperIntent(BaseModel):
    """Structured interpretation of a shopkeeper command."""

    operation: Literal["ADD_PRODUCT", "SEARCH_PRODUCT", "UPDATE_PRICE", "UPDATE_STOCK",
                       "DEACTIVATE_PRODUCT", "UNKNOWN"]
    product_name: str | None = Field(default=None, max_length=120)
    brand: str | None = Field(default=None, max_length=80)
    category: str | None = Field(default=None, max_length=60)
    unit: Unit | None = None
    price: Decimal | None = Field(default=None, ge=0, le=Decimal("100000"))
    stock: Decimal | None = Field(default=None, ge=0, le=Decimal("100000"))
    refers_to_context: bool = Field(default=False, description="True when the user says 'this product'")


class ShopkeeperCommandRequest(BaseModel):
    store_id: str
    text: str = Field(min_length=1, max_length=500)
    context_product_id: str | None = Field(default=None, max_length=64)


class StructuredOperationRequest(BaseModel):
    """Manual (non-voice) catalog change; follows the same confirm flow."""

    store_id: str
    operation: OperationType
    product_id: str | None = Field(default=None, max_length=64)
    name: str | None = Field(default=None, max_length=120)
    brand: str | None = Field(default=None, max_length=80)
    category: str | None = Field(default=None, max_length=60)
    unit: Unit | None = None
    price: Decimal | None = Field(default=None, ge=0, le=Decimal("100000"), decimal_places=2)
    stock: Decimal | None = Field(default=None, ge=0, le=Decimal("100000"), decimal_places=3)


class Proposal(BaseModel):
    operation_id: str | None
    operation_type: OperationType | None
    store_id: str
    status: Literal["PENDING", "NEEDS_CLARIFICATION", "SEARCH_RESULTS"]
    summary: str
    product: ProductOut | None = None
    current_value: str | None = None
    proposed_value: str | None = None
    payload: dict = {}
    candidates: list[ProductOut] = []
    expires_at: datetime | None = None
    source: ParseSource | None = None
    usage: TokenUsage | None = None


class OperationResult(BaseModel):
    operation_id: str
    status: Literal["EXECUTED", "REJECTED", "FAILED"]
    message: str
    product: ProductOut | None = None
