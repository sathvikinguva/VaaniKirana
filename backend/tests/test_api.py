"""API-level tests: JWT validation, role/store authorization, checkout, orders, shopkeeper operations."""

from decimal import Decimal

import pytest

from app.core.errors import UpstreamError
from tests.conftest import STORE_A, STORE_B, STORE_C, SECRET, auth, make_token


# ---- authentication ---------------------------------------------------------
def test_health_is_public(client):
    body = client.get("/api/health").json()
    assert body["status"] == "ok" and body["catalog"] == "mock" and body["llm_available"] is False


@pytest.mark.parametrize("token_kwargs,expected", [
    ({"exp_offset": -120}, "Access token expired"),
    ({"iss": "https://evil.example/auth/v1"}, "Invalid access token"),
    ({"aud": "anon"}, "Invalid access token"),
    ({"secret": "x" * 40}, "Invalid access token"),
    ({"role": "anon"}, "Token is not an authenticated user token"),
])
def test_jwt_rejections(client, fake_db, token_kwargs, expected):
    uid = fake_db.add_user("customer")
    r = client.get("/api/stores", headers={"Authorization": f"Bearer {make_token(uid, **token_kwargs)}"})
    assert r.status_code == 401 and r.json()["error"]["message"] == expected


def test_missing_token_and_unknown_profile(client):
    assert client.get("/api/stores").status_code == 401
    r = client.get("/api/stores", headers=auth("00000000-0000-4000-8000-000000000000"))
    assert r.status_code == 401


def test_role_comes_from_database_not_client(client, fake_db):
    customer = fake_db.add_user("customer")
    assert client.get("/api/shopkeeper/orders", headers=auth(customer)).status_code == 403
    assert client.get("/api/admin/memberships/pending", headers=auth(customer)).status_code == 403
    assert client.get("/api/me", headers=auth(customer)).json()["role"] == "customer"


# ---- stores & membership ------------------------------------------------------
def test_membership_request_and_admin_approval(client, fake_db):
    shop = fake_db.add_user("shopkeeper")
    admin = fake_db.add_user("admin")
    r = client.post(f"/api/stores/{STORE_A}/membership-request", headers=auth(shop))
    assert r.status_code == 200 and r.json()["status"] == "PENDING"
    # pending member cannot operate the store
    assert client.get(f"/api/shopkeeper/orders?store_id={STORE_A}", headers=auth(shop)).status_code == 403
    pending = client.get("/api/admin/memberships/pending", headers=auth(admin)).json()
    assert len(pending) == 1
    mid = pending[0]["id"]
    # shopkeeper cannot approve themself
    assert client.post(f"/api/admin/memberships/{mid}/review", json={"approve": True},
                       headers=auth(shop)).status_code == 403
    r = client.post(f"/api/admin/memberships/{mid}/review", json={"approve": True}, headers=auth(admin))
    assert r.json()["status"] == "APPROVED"
    assert client.get(f"/api/shopkeeper/orders?store_id={STORE_A}", headers=auth(shop)).status_code == 200


def test_customer_cannot_request_membership(client, fake_db):
    customer = fake_db.add_user("customer")
    assert client.post(f"/api/stores/{STORE_A}/membership-request", headers=auth(customer)).status_code == 403


def test_catalog_inactive_items_only_for_store_members(client, fake_db):
    customer = fake_db.add_user("customer")
    shop = fake_db.add_user("shopkeeper")
    fake_db.add_membership(shop, STORE_C)
    assert client.get(f"/api/catalog/{STORE_C}?include_inactive=true", headers=auth(customer)).status_code == 403
    full = client.get(f"/api/catalog/{STORE_C}?include_inactive=true", headers=auth(shop)).json()
    assert any(not p["is_active"] for p in full)
    assert client.get("/api/catalog/not-a-uuid", headers=auth(customer)).status_code == 422


# ---- customer AI ---------------------------------------------------------------
def test_customer_parse_and_match(client, fake_db):
    customer = fake_db.add_user("customer")
    r = client.post("/api/ai/customer/parse", headers=auth(customer),
                    json={"text": "నాకు ఒక కిలో బియ్యం, రెండు లీటర్ల పాలు కావాలి", "store_ids": [STORE_A, STORE_B]})
    body = r.json()
    assert r.status_code == 200 and body["source"] == "deterministic"
    assert [m["item"]["name"] for m in body["matches"]] == ["rice", "milk"]
    r = client.post("/api/ai/customer/match", headers=auth(customer),
                    json={"items": [{"name": "bread", "quantity": 1, "unit": "packet"}], "store_ids": [STORE_B]})
    assert r.json()[0]["status"] == "matched"


def test_customer_parse_rejects_blank_and_unknown_store(client, fake_db):
    customer = fake_db.add_user("customer")
    assert client.post("/api/ai/customer/parse", headers=auth(customer),
                       json={"text": "   ", "store_ids": []}).status_code == 422
    assert client.post("/api/ai/customer/parse", headers=auth(customer),
                       json={"text": "rice", "store_ids": ["99999999-9999-4999-8999-999999999999"]}).status_code == 422


# ---- checkout ------------------------------------------------------------------
CART = [
    {"store_id": STORE_A, "items": [{"product_id": "slk-rice-sona", "quantity": 1, "unit": "kg"},
                                    {"product_id": "slk-dal-toor", "quantity": 1, "unit": "kg"}]},
    {"store_id": STORE_B, "items": [{"product_id": "sai-milk-heritage", "quantity": 2, "unit": "litre"},
                                    {"product_id": "sai-bread", "quantity": 1, "unit": "packet"}]},
]


def test_checkout_review_totals(client, fake_db):
    customer = fake_db.add_user("customer")
    review = client.post("/api/checkout/review", headers=auth(customer), json=CART).json()
    assert [g["subtotal"] for g in review["stores"]] == ["180.00", "90.00"]
    assert review["total"] == "270.00" and review["can_confirm"] is True


def test_checkout_review_uncertain_price_and_stock_block(client, fake_db):
    customer = fake_db.add_user("customer")
    cart = [{"store_id": STORE_B, "items": [{"product_id": "sai-tomato", "quantity": 1, "unit": "kg"},
                                            {"product_id": "sai-rice", "quantity": 5, "unit": "kg"}]}]
    review = client.post("/api/checkout/review", headers=auth(customer), json=cart).json()
    assert review["can_confirm"] is False
    assert any("only 3" in w for w in review["warnings"])
    assert any("price will be confirmed" in w for w in review["warnings"])
    tomato = review["stores"][0]["items"][0]
    assert tomato["price_uncertain"] is True and tomato["line_total"] is None


def test_checkout_rejects_product_from_wrong_store(client, fake_db):
    customer = fake_db.add_user("customer")
    cart = [{"store_id": STORE_A, "items": [{"product_id": "sai-bread", "quantity": 1, "unit": "packet"}]}]
    assert client.post("/api/checkout/review", headers=auth(customer), json=cart).status_code == 422


def test_multi_store_checkout_creates_independent_orders(client, fake_db):
    customer = fake_db.add_user("customer")
    req = {"idempotency_key": "test-key-0001", "stores": CART, "expected_total": "270.00"}
    r = client.post("/api/checkout/confirm", headers=auth(customer), json=req)
    assert r.status_code == 201 and r.json()["replayed"] is False
    assert len(fake_db.tables["checkout_sessions"]) == 1 and len(fake_db.tables["orders"]) == 2
    items = fake_db.tables["order_items"]
    assert {i["product_name"] for i in items} >= {"Sona Masoori Rice", "Heritage Toned Milk"}

    # idempotent replay
    r2 = client.post("/api/checkout/confirm", headers=auth(customer), json=req)
    assert r2.json() == {"checkout_session_id": r.json()["checkout_session_id"], "replayed": True}
    assert len(fake_db.tables["orders"]) == 2

    history = client.get("/api/orders", headers=auth(customer)).json()
    assert len(history) == 1 and len(history[0]["orders"]) == 2
    assert history[0]["aggregate_status"] == "IN_PROGRESS"
    assert {o["store_name"] for o in history[0]["orders"]} == {"Sri Lakshmi Kirana", "Sai General Store"}


def test_checkout_stale_total_and_role(client, fake_db):
    customer = fake_db.add_user("customer")
    shop = fake_db.add_user("shopkeeper")
    req = {"idempotency_key": "test-key-0002", "stores": CART, "expected_total": "260.00"}
    r = client.post("/api/checkout/confirm", headers=auth(customer), json=req)
    assert r.status_code == 409 and r.json()["error"]["code"] == "review_stale"
    assert client.post("/api/checkout/confirm", headers=auth(shop), json=req).status_code == 403
    assert fake_db.tables["orders"] == []


def test_checkout_database_failure_creates_nothing(client, fake_db):
    customer = fake_db.add_user("customer")
    fake_db.fail_next_rpc = UpstreamError("db down")
    req = {"idempotency_key": "test-key-0003", "stores": CART, "expected_total": "270.00"}
    assert client.post("/api/checkout/confirm", headers=auth(customer), json=req).status_code == 502
    assert fake_db.tables["checkout_sessions"] == [] and fake_db.tables["orders"] == []


# ---- order management ------------------------------------------------------------
def _place(client, fake_db):
    customer = fake_db.add_user("customer")
    client.post("/api/checkout/confirm", headers=auth(customer),
                json={"idempotency_key": "order-key-001", "stores": CART, "expected_total": "270.00"})
    by_store = {o["store_id"]: o["id"] for o in fake_db.tables["orders"]}
    return customer, by_store


def test_shopkeeper_sees_only_own_store_orders(client, fake_db):
    _, orders = _place(client, fake_db)
    shop_a = fake_db.add_user("shopkeeper")
    fake_db.add_membership(shop_a, STORE_A)
    visible = client.get("/api/shopkeeper/orders", headers=auth(shop_a)).json()
    assert [o["id"] for o in visible] == [orders[STORE_A]]
    assert client.get(f"/api/orders/{orders[STORE_B]}", headers=auth(shop_a)).status_code == 404
    assert client.get(f"/api/shopkeeper/orders?store_id={STORE_B}", headers=auth(shop_a)).status_code == 403


def test_order_lifecycle_independent_per_store(client, fake_db):
    customer, orders = _place(client, fake_db)
    shop_a, shop_b = fake_db.add_user("shopkeeper"), fake_db.add_user("shopkeeper")
    fake_db.add_membership(shop_a, STORE_A)
    fake_db.add_membership(shop_b, STORE_B)

    def move(shop, oid, status):
        return client.patch(f"/api/orders/{oid}/status", headers=auth(shop), json={"status": status})

    assert move(shop_a, orders[STORE_A], "READY").status_code == 422  # skipping states
    for s in ("ACCEPTED", "PREPARING", "READY", "COMPLETED"):
        assert move(shop_a, orders[STORE_A], s).json()["status"] == s
    assert move(shop_b, orders[STORE_B], "REJECTED").json()["status"] == "REJECTED"
    assert move(shop_b, orders[STORE_B], "ACCEPTED").status_code == 422  # terminal
    assert move(shop_b, orders[STORE_A], "COMPLETED").status_code in (403, 404)  # other store
    # customers cannot change status
    assert client.patch(f"/api/orders/{orders[STORE_A]}/status", headers=auth(customer),
                        json={"status": "COMPLETED"}).status_code == 403

    session = client.get("/api/orders", headers=auth(customer)).json()[0]
    assert session["aggregate_status"] == "PARTIALLY_REJECTED"
    order_a = next(o for o in session["orders"] if o["store_id"] == STORE_A)
    assert [h["new_status"] for h in order_a["history"]] == ["PLACED", "ACCEPTED", "PREPARING", "READY", "COMPLETED"]


# ---- shopkeeper catalog operations (propose -> confirm -> execute) ---------------
@pytest.fixture
def shop(fake_db):
    uid = fake_db.add_user("shopkeeper")
    fake_db.add_membership(uid, STORE_A)
    return uid


def _command(client, shop, text, **extra):
    return client.post("/api/ai/shopkeeper/command", headers=auth(shop),
                       json={"store_id": STORE_A, "text": text, **extra})


def test_price_change_requires_confirmation(client, shop, catalog_repo, fake_db):
    p = _command(client, shop, "Change atta price from 80 to 100 rupees.").json()
    assert p["status"] == "PENDING" and p["current_value"] == "₹80" and p["proposed_value"] == "₹100"
    assert catalog_repo.get("slk-atta").price == Decimal("80.00")  # unchanged until confirmed
    r = client.post(f"/api/ai/operations/{p['operation_id']}/confirm", headers=auth(shop)).json()
    assert r["status"] == "EXECUTED" and catalog_repo.get("slk-atta").price == Decimal("100")
    # cannot confirm twice
    r2 = client.post(f"/api/ai/operations/{p['operation_id']}/confirm", headers=auth(shop))
    assert r2.status_code == 409 and r2.json()["error"]["code"] == "already_processed"
    assert any(a.get("operation_type") == "UPDATE_PRICE" and a["result"] == "SUCCESS"
               for a in fake_db.tables["audit_logs"])


def test_all_five_operations(client, shop, catalog_repo):
    found = _command(client, shop, "Find Tata Salt").json()
    assert found["status"] == "SEARCH_RESULTS" and found["candidates"][0]["id"] == "slk-salt"

    add = _command(client, shop, "Add Ragi flour, 10 kg at 55").json()
    assert add["status"] == "PENDING"
    res = client.post(f"/api/ai/operations/{add['operation_id']}/confirm", headers=auth(shop)).json()
    assert res["status"] == "EXECUTED" and res["product"]["stock"] == "10"

    stock = _command(client, shop, "Set Tata salt stock to 25 kg").json()
    client.post(f"/api/ai/operations/{stock['operation_id']}/confirm", headers=auth(shop))
    assert catalog_repo.get("slk-salt").stock == Decimal(25)

    deact = _command(client, shop, "Deactivate this product", context_product_id="slk-salt").json()
    assert deact["status"] == "PENDING"
    client.post(f"/api/ai/operations/{deact['operation_id']}/confirm", headers=auth(shop))
    assert catalog_repo.get("slk-salt").is_active is False


def test_ambiguous_product_asks_for_clarification(client, shop):
    p = _command(client, shop, "Set rice stock to 25 kg").json()
    assert p["status"] == "NEEDS_CLARIFICATION" and len(p["candidates"]) == 2 and p["operation_id"] is None


def test_structured_manual_operation_and_reject(client, shop, catalog_repo):
    r = client.post("/api/shopkeeper/operations", headers=auth(shop),
                    json={"store_id": STORE_A, "operation": "UPDATE_STOCK", "product_id": "slk-sugar", "stock": 5})
    p = r.json()
    assert p["status"] == "PENDING"
    assert client.post(f"/api/ai/operations/{p['operation_id']}/reject", headers=auth(shop)).json()["status"] == "REJECTED"
    assert catalog_repo.get("slk-sugar").stock == Decimal(35)
    assert client.post(f"/api/ai/operations/{p['operation_id']}/confirm", headers=auth(shop)).status_code == 409


def test_expired_operation_cannot_be_confirmed(client, shop, fake_db):
    p = _command(client, shop, "Change sugar price to 50").json()
    fake_db.tables["pending_operations"][-1]["expires_at"] = "2000-01-01T00:00:00+00:00"
    r = client.post(f"/api/ai/operations/{p['operation_id']}/confirm", headers=auth(shop))
    assert r.status_code == 409 and r.json()["error"]["code"] == "expired"


def test_stale_proposal_is_revalidated(client, shop, catalog_repo):
    p = _command(client, shop, "Change sugar price to 50").json()
    catalog_repo.update_price("slk-sugar", Decimal("47"))  # changed by someone else meanwhile
    r = client.post(f"/api/ai/operations/{p['operation_id']}/confirm", headers=auth(shop)).json()
    assert r["status"] == "FAILED" and "changed" in r["message"]
    assert catalog_repo.get("slk-sugar").price == Decimal("47")


def test_other_users_and_unapproved_stores_are_blocked(client, shop, fake_db):
    other = fake_db.add_user("shopkeeper")
    fake_db.add_membership(other, STORE_A)
    p = _command(client, shop, "Change sugar price to 50").json()
    assert client.post(f"/api/ai/operations/{p['operation_id']}/confirm", headers=auth(other)).status_code == 403
    r = client.post("/api/ai/shopkeeper/command", headers=auth(shop),
                    json={"store_id": STORE_B, "text": "Find milk"})
    assert r.status_code == 403
    # membership revoked after proposal -> revalidation fails
    fake_db.tables["store_memberships"][0]["status"] = "REJECTED"
    r = client.post(f"/api/ai/operations/{p['operation_id']}/confirm", headers=auth(shop)).json()
    assert r["status"] == "FAILED"


def test_request_size_limit(client, fake_db):
    customer = fake_db.add_user("customer")
    r = client.post("/api/ai/customer/parse", headers=auth(customer),
                    json={"text": "a" * 70000, "store_ids": []})
    assert r.status_code == 413
