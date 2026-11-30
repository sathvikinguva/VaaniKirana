from __future__ import annotations

from datetime import datetime
from typing import Literal

from pydantic import BaseModel

MembershipStatus = Literal["PENDING", "APPROVED", "REJECTED"]


class Store(BaseModel):
    id: str
    name: str
    description: str = ""
    address: str = ""
    city: str = ""
    is_active: bool = True


class Membership(BaseModel):
    id: str
    store_id: str
    user_id: str
    status: MembershipStatus
    requested_at: datetime
    approved_at: datetime | None = None
    approved_by: str | None = None
    store: Store | None = None


class MembershipReview(BaseModel):
    approve: bool


class Profile(BaseModel):
    id: str
    full_name: str = ""
    phone: str | None = None
    email: str | None = None
    role: Literal["customer", "shopkeeper", "admin"]
