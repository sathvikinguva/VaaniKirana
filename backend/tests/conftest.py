"""Test fixtures: an in-memory stand-in for Supabase PostgREST + real HS256 JWTs.

The fake emulates the trusted RPCs and RLS read rules closely enough to exercise the
service and API layers. Real SQL/RLS behaviour is covered by tests/test_db_integration.py
against PostgreSQL.
"""

from __future__ import annotations

import time
import uuid
from datetime import datetime, timezone
from decimal import Decimal
from pathlib import Path
from typing import Any

import jwt
import pytest
from fastapi.testclient import TestClient

from app.core.config import Settings
from app.core.dependencies import build_container
from app.core.errors import AuthorizationError, ConflictError, NotFoundError, ValidationFailed
from app.core.security import JwtVerifier
from app.llm.model_factory import StructuredLLM
from app.main import create_app
from app.repositories.mock_catalog_repository import MockCatalogRepository
from app.schemas.order import OrderStatus, can_transition

SECRET = "test-secret-at-least-32-bytes-long-123456"
SUPABASE_URL = "https://example.supabase.co"
SEED = Path(__file__).resolve().parents[1] / "app" / "data" / "catalog_seed.json"

STORE_A = "11111111-1111-4111-8111-111111111111"
STORE_B = "22222222-2222-4222-8222-222222222222"
STORE_C = "33333333-3333-4333-8333-333333333333"


def now() -> str:
    return datetime.now(timezone.utc).isoformat()


def make_token(sub: str, *, exp_offset: int = 3600, iss: str | None = None, aud: str = "authenticated",
               secret: str = SECRET, role: str = "authenticated") -> str:
    claims = {"sub": sub, "exp": int(time.time()) + exp_offset, "iss": iss or f"{SUPABASE_URL}/auth/v1",
              "aud": aud, "role": role, "email": f"{sub[:4]}@test.dev"}
    return jwt.encode(claims, secret, algorithm="HS256")


class FakeSupabase:
    def __init__(self) -> None:
        self.tables: dict[str, list[dict[str, Any]]] = {t: [] for t in (
            "profiles", "stores", "store_memberships", "checkout_sessions", "orders", "order_items",
            "order_status_history", "pending_operations", "audit_logs")}
        for sid, name in ((STORE_A, "Sri Lakshmi Kirana"), (STORE_B, "Sai General Store"),
                          (STORE_C, "Venkateswara Provisions")):
            self.tables["stores"].append({"id": sid, "name": name, "description": "", "address": "",
                                          "city": "Hyderabad", "is_active": True})
        self.fail_next_rpc: Exception | None = None

    async def aclose(self) -> None:
        return None

    # -- helpers used by tests
    def add_user(self, role: str) -> str:
        uid = str(uuid.uuid4())
        self.tables["profiles"].append({"id": uid, "full_name": role.title(), "phone": None,
                                        "email": f"{role}@test.dev", "role": role})
        return uid

    def add_membership(self, user_id: str, store_id: str, status: str = "APPROVED") -> dict:
        row = {"id": str(uuid.uuid4()), "store_id": store_id, "user_id": user_id, "status": status,
               "requested_at": now(), "approved_at": None, "approved_by": None}
        self.tables["store_memberships"].append(row)
        return row

    # -- repository interface
    async def get_profile(self, user_id: str) -> dict | None:
        return next((p for p in self.tables["profiles"] if p["id"] == user_id), None)

    async def approved_store_ids(self, user_id: str) -> set[str]:
        return {m["store_id"] for m in self.tables["store_memberships"]
                if m["user_id"] == user_id and m["status"] == "APPROVED"}

    async def select(self, table: str, params: dict[str, str], *, user_token: str | None = None) -> list[dict]:
        rows = [dict(r) for r in self.tables[table] if _matches(r, params)]
        if user_token:
            uid = jwt.decode(user_token, options={"verify_signature": False})["sub"]
            rows = [r for r in rows if await self._visible(table, r, uid)]
        if table == "orders":
            rows = [self._enrich_order(r) for r in rows]
        if table == "checkout_sessions":
            for r in rows:
                r["orders"] = [self._enrich_order(dict(o)) for o in self.tables["orders"]
                               if o["checkout_session_id"] == r["id"]]
        if table == "store_memberships":
            for r in rows:
                r["store"] = next(s for s in self.tables["stores"] if s["id"] == r["store_id"])
        if params.get("order", "").endswith(".desc"):
            rows.reverse()
        return rows

    async def insert(self, table: str, row: dict[str, Any]) -> dict:
        row = {"id": str(uuid.uuid4()), "created_at": now(), **row}
        self.tables[table].append(row)
        return dict(row)

    async def update(self, table: str, filters: dict[str, str], changes: dict[str, Any]) -> list[dict]:
        out = []
        for r in self.tables[table]:
            if _matches(r, filters):
                r.update(changes)
                out.append(dict(r))
        return out

    async def rpc(self, fn: str, args: dict[str, Any]) -> Any:
        if self.fail_next_rpc:
            exc, self.fail_next_rpc = self.fail_next_rpc, None
            raise exc
        return await getattr(self, f"_rpc_{fn}")(**args)

    # -- RPC emulation (mirrors supabase/migrations/*_rpc.sql)
    async def _rpc_create_checkout(self, p_customer_id: str, p_idempotency_key: str, p_orders: list) -> dict:
        for s in self.tables["checkout_sessions"]:
            if s["customer_id"] == p_customer_id and s["idempotency_key"] == p_idempotency_key:
                return {"checkout_session_id": s["id"], "replayed": True}
        snapshot = {t: [dict(r) for r in rows] for t, rows in self.tables.items()}
        try:
            sid = str(uuid.uuid4())
            total = Decimal(0)
            self.tables["checkout_sessions"].append({"id": sid, "customer_id": p_customer_id,
                                                     "status": "CONFIRMED", "total_amount": "0",
                                                     "idempotency_key": p_idempotency_key, "created_at": now()})
            for o in p_orders:
                if not any(s["id"] == o["store_id"] and s["is_active"] for s in self.tables["stores"]):
                    raise ValidationFailed("store not available")
                oid = str(uuid.uuid4())
                subtotal = Decimal(0)
                for it in o["items"]:
                    price = None if it["unit_price"] is None else Decimal(it["unit_price"])
                    qty = Decimal(it["quantity"])
                    line = None if price is None else (qty * price).quantize(Decimal("0.01"))
                    subtotal += line or 0
                    self.tables["order_items"].append({
                        "id": str(uuid.uuid4()), "order_id": oid, **it, "line_total": None if line is None else str(line),
                        "price_uncertain": price is None})
                self.tables["orders"].append({
                    "id": oid, "checkout_session_id": sid, "store_id": o["store_id"], "customer_id": p_customer_id,
                    "status": "PLACED", "subtotal": str(subtotal), "has_uncertain_prices": False,
                    "created_at": now(), "updated_at": now()})
                self.tables["order_status_history"].append({
                    "id": str(uuid.uuid4()), "order_id": oid, "old_status": None, "new_status": "PLACED",
                    "changed_by": p_customer_id, "created_at": now()})
                total += subtotal
            self.tables["checkout_sessions"][-1]["total_amount"] = str(total)
            return {"checkout_session_id": sid, "replayed": False}
        except Exception:
            self.tables = snapshot  # atomic rollback
            raise

    async def _rpc_update_order_status(self, p_order_id: str, p_actor: str, p_new_status: str) -> dict:
        order = next((o for o in self.tables["orders"] if o["id"] == p_order_id), None)
        if order is None:
            raise NotFoundError("order not found")
        if order["store_id"] not in await self.approved_store_ids(p_actor):
            raise AuthorizationError("not authorised for this store")
        if not can_transition(OrderStatus(order["status"]), OrderStatus(p_new_status)):
            raise ValidationFailed("invalid transition")
        old = order["status"]
        order["status"] = p_new_status
        self.tables["order_status_history"].append({
            "id": str(uuid.uuid4()), "order_id": p_order_id, "old_status": old, "new_status": p_new_status,
            "changed_by": p_actor, "created_at": now()})
        self.tables["audit_logs"].append({"operation_type": "ORDER_STATUS_CHANGE", "entity_reference": p_order_id})
        return {"order_id": p_order_id, "old_status": old, "new_status": p_new_status}

    async def _rpc_request_store_membership(self, p_user: str, p_store: str) -> dict:
        profile = await self.get_profile(p_user)
        if not profile or profile["role"] != "shopkeeper":
            raise AuthorizationError("only shopkeepers")
        for m in self.tables["store_memberships"]:
            if m["user_id"] == p_user and m["store_id"] == p_store:
                if m["status"] == "REJECTED":
                    m.update(status="PENDING", approved_at=None, approved_by=None)
                return dict(m)
        return self.add_membership(p_user, p_store, "PENDING")

    async def _rpc_review_store_membership(self, p_admin: str, p_membership_id: str, p_approve: bool) -> dict:
        admin = await self.get_profile(p_admin)
        if not admin or admin["role"] != "admin":
            raise AuthorizationError("admin role required")
        m = next((m for m in self.tables["store_memberships"] if m["id"] == p_membership_id), None)
        if m is None:
            raise NotFoundError("membership not found")
        if m["user_id"] == p_admin:
            raise AuthorizationError("cannot review your own membership")
        if m["status"] != "PENDING":
            raise ValidationFailed("already reviewed")
        m.update(status="APPROVED" if p_approve else "REJECTED", approved_at=now(), approved_by=p_admin)
        return dict(m)

    # -- RLS emulation for reads with a user token
    async def _visible(self, table: str, row: dict, uid: str) -> bool:
        if table in ("stores",):
            return row["is_active"]
        if table in ("profiles",):
            return row["id"] == uid
        if table in ("store_memberships", "pending_operations"):
            return row["user_id"] == uid
        if table == "checkout_sessions":
            return row["customer_id"] == uid
        if table == "orders":
            return row["customer_id"] == uid or row["store_id"] in await self.approved_store_ids(uid)
        return False

    def _enrich_order(self, o: dict) -> dict:
        o["store"] = {"name": next(s["name"] for s in self.tables["stores"] if s["id"] == o["store_id"])}
        o["items"] = [dict(i) for i in self.tables["order_items"] if i["order_id"] == o["id"]]
        o["history"] = [dict(h) for h in self.tables["order_status_history"] if h["order_id"] == o["id"]]
        return o


def _matches(row: dict, params: dict[str, str]) -> bool:
    for key, cond in params.items():
        if key in ("select", "order", "limit"):
            continue
        op, _, val = cond.partition(".")
        cell = row.get(key)
        if op == "eq" and str(cell).lower() != val.lower():
            return False
        if op == "in" and str(cell) not in val.strip("()").split(","):
            return False
        if op == "gt" and not (cell is not None and str(cell) > val):
            return False
    return True


@pytest.fixture
def settings() -> Settings:
    return Settings(_env_file=None, supabase_url=SUPABASE_URL, supabase_anon_key="anon",
                    supabase_service_role_key="service", supabase_jwt_secret=SECRET,
                    catalog_seed_path=str(SEED), rate_limit_per_minute=0, llm_provider="", llm_model="")


@pytest.fixture
def fake_db() -> FakeSupabase:
    return FakeSupabase()


@pytest.fixture
def catalog_repo() -> MockCatalogRepository:
    return MockCatalogRepository(SEED)


@pytest.fixture
def container(settings, fake_db, catalog_repo):
    return build_container(settings, db=fake_db, verifier=JwtVerifier(settings, jwk_client=None),  # type: ignore[arg-type]
                           llm=StructuredLLM(settings), catalog_repo=catalog_repo)


@pytest.fixture
def client(settings, container):
    app = create_app(settings, container)
    with TestClient(app) as c:
        yield c


def auth(uid: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {make_token(uid)}"}
