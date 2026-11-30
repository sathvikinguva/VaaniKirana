"""Catalog models (mock catalog — NOT Supabase data)."""

from __future__ import annotations

from decimal import Decimal
from enum import Enum

from pydantic import BaseModel, ConfigDict, Field, field_validator


class Unit(str, Enum):
    KG = "kg"
    G = "g"
    LITRE = "litre"
    ML = "ml"
    PACKET = "packet"
    PIECE = "piece"
    DOZEN = "dozen"


# Units that may be converted into a product's selling unit.
UNIT_CONVERSIONS: dict[tuple[str, str], Decimal] = {
    ("g", "kg"): Decimal("0.001"),
    ("kg", "g"): Decimal("1000"),
    ("ml", "litre"): Decimal("0.001"),
    ("litre", "ml"): Decimal("1000"),
}


def convert_quantity(quantity: Decimal, from_unit: str, to_unit: str) -> Decimal | None:
    """Convert a quantity between compatible units; None when incompatible."""
    if from_unit == to_unit:
        return quantity
    factor = UNIT_CONVERSIONS.get((from_unit, to_unit))
    return None if factor is None else quantity * factor


class Product(BaseModel):
    model_config = ConfigDict(frozen=False)

    id: str = Field(min_length=1, max_length=64)
    store_id: str
    name: str = Field(min_length=1, max_length=120)
    brand: str | None = Field(default=None, max_length=80)
    category: str = Field(min_length=1, max_length=60)
    description: str = Field(default="", max_length=300)
    aliases: list[str] = Field(default_factory=list)
    unit: Unit
    price: Decimal | None = Field(default=None, ge=0, max_digits=10, decimal_places=2)
    price_uncertain: bool = False
    stock: Decimal | None = Field(default=None, ge=0, max_digits=10, decimal_places=3)
    is_active: bool = True

    def availability_status(self) -> str:
        if not self.is_active:
            return "inactive"
        if self.stock is None:
            return "uncertain"
        return "in_stock" if self.stock > 0 else "out_of_stock"


class ProductOut(Product):
    availability: str

    @classmethod
    def of(cls, p: Product) -> "ProductOut":
        return cls(**p.model_dump(), availability=p.availability_status())


class NewProduct(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    brand: str | None = Field(default=None, max_length=80)
    category: str = Field(default="General", min_length=1, max_length=60)
    description: str = Field(default="", max_length=300)
    aliases: list[str] = Field(default_factory=list, max_length=20)
    unit: Unit
    price: Decimal | None = Field(default=None, ge=0, le=Decimal("100000"), decimal_places=2)
    stock: Decimal | None = Field(default=None, ge=0, le=Decimal("100000"), decimal_places=3)

    @field_validator("name", "brand", "category")
    @classmethod
    def _strip(cls, v: str | None) -> str | None:
        return v.strip() if isinstance(v, str) else v
