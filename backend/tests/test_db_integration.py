"""Integration tests for supabase/migrations against a real PostgreSQL.

Run with a disposable database (see README "Database integration tests"):
    VK_TEST_DATABASE_URL=postgresql://postgres:postgres@localhost:54329/postgres pytest tests/test_db_integration.py
Skipped when VK_TEST_DATABASE_URL is not set.
"""

from __future__ import annotations

import json
import os
import uuid
from pathlib import Path

import pytest

psycopg2 = pytest.importorskip("psycopg2")

DB_URL = os.getenv("VK_TEST_DATABASE_URL")
pytestmark = pytest.mark.skipif(not DB_URL, reason="VK_TEST_DATABASE_URL not set")

ROOT = Path(__file__).resolve().parents[2]
STORE_A = "11111111-1111-4111-8111-111111111111"
STORE_B = "22222222-2222-4222-8222-222222222222"


@pytest.fixture(scope="module")
def conn():
    c = psycopg2.connect(DB_URL)
    c.autocommit = True
    with c.cursor() as cur:
        cur.execute("drop schema if exists public cascade; drop schema if exists auth cascade; create schema public;")
        cur.execute((Path(__file__).parent / "db" / "supabase_stub.sql").read_text(encoding="utf-8"))
        for f in sorted((ROOT / "supabase" / "migrations").glob("*.sql")):
            cur.execute(f.read_text(encoding="utf-8"))
    yield c
    c.close()


def new_user(conn, role: str) -> str:
    uid = str(uuid.uuid4())
    with conn.cursor() as cur:
        cur.execute("insert into auth.users (id, email, raw_user_meta_data) values (%s, %s, %s)",
                    (uid, f"{uid[:6]}@t.dev", json.dumps({"role": role, "full_name": "T"})))
    return uid


def make_admin(conn, uid: str) -> None:
    with conn.cursor() as cur:
        cur.execute("update public.profiles set role = 'admin' where id = %s", (uid,))


def as_role(conn, role: str, sub: str | None, sql: str, params=()):
    """Run one statement as a Supabase role inside a transaction, returning rows."""
    conn.autocommit = False
    try:
        with conn.cursor() as cur:
            cur.execute(f"set local role {role}")
            cur.execute("select set_config('request.jwt.claim.sub', %s, true)", (sub or "",))
            cur.execute(sql, params)
            rows = cur.fetchall() if cur.description else []
        conn.commit()
        return rows
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.autocommit = True


def checkout(conn, customer: str, key: str, orders: list) -> dict:
    return as_role(conn, "service_role", None, "select public.create_checkout(%s, %s, %s::jsonb)",
                   (customer, key, json.dumps(orders)))[0][0]


ORDERS = [
    {"store_id": STORE_A, "items": [{"product_snapshot_id": "slk-rice-sona", "product_name": "Rice",
                                     "quantity": "1", "unit": "kg", "unit_price": "60.00"}]},
    {"store_id": STORE_B, "items": [{"product_snapshot_id": "sai-milk-heritage", "product_name": "Milk",
                                     "quantity": "2", "unit": "litre", "unit_price": "30.00"},
                                    {"product_snapshot_id": "sai-tomato", "product_name": "Tomatoes",
                                     "quantity": "1", "unit": "kg", "unit_price": None}]},
]


def count(conn, table: str) -> int:
    with conn.cursor() as cur:
        cur.execute(f"select count(*) from public.{table}")
        return cur.fetchone()[0]


def test_signup_cannot_self_assign_admin(conn):
    uid = new_user(conn, "admin")
    assert as_role(conn, "authenticated", uid, "select role from public.profiles")[0][0] == "customer"
    shop = new_user(conn, "shopkeeper")
    assert as_role(conn, "authenticated", shop, "select role from public.profiles")[0][0] == "shopkeeper"


def test_users_cannot_change_role_or_write_orders(conn):
    uid = new_user(conn, "customer")
    with pytest.raises(psycopg2.Error):
        as_role(conn, "authenticated", uid, "update public.profiles set role = 'admin' where id = %s", (uid,))
    as_role(conn, "authenticated", uid, "update public.profiles set full_name = 'Renamed' where id = %s", (uid,))
    with pytest.raises(psycopg2.Error):
        as_role(conn, "authenticated", uid, "select public.create_checkout(%s, 'abcdefgh1', '[]'::jsonb)", (uid,))
    with pytest.raises(psycopg2.Error):
        as_role(conn, "authenticated", uid,
                "insert into public.store_memberships (store_id, user_id, status) values (%s, %s, 'APPROVED')",
                (STORE_A, uid))


def test_atomic_multi_store_checkout_and_idempotency(conn):
    customer = new_user(conn, "customer")
    before = count(conn, "orders")
    res = checkout(conn, customer, "idem-key-0001", ORDERS)
    assert res["replayed"] is False
    assert count(conn, "orders") == before + 2
    rows = as_role(conn, "authenticated", customer,
                   "select o.store_id::text, o.subtotal, o.has_uncertain_prices, o.status from public.orders o "
                   "where checkout_session_id = %s order by store_id", (res["checkout_session_id"],))
    assert [(r[0], str(r[1]), r[2], r[3]) for r in rows] == [
        (STORE_A, "60.00", False, "PLACED"), (STORE_B, "60.00", True, "PLACED")]
    total = as_role(conn, "authenticated", customer, "select total_amount from public.checkout_sessions where id = %s",
                    (res["checkout_session_id"],))[0][0]
    assert str(total) == "120.00"
    again = checkout(conn, customer, "idem-key-0001", ORDERS)
    assert again == {"checkout_session_id": res["checkout_session_id"], "replayed": True}
    assert count(conn, "orders") == before + 2


def test_checkout_rolls_back_entirely_on_failure(conn):
    customer = new_user(conn, "customer")
    before = (count(conn, "checkout_sessions"), count(conn, "orders"), count(conn, "order_items"))
    bad = [ORDERS[0], {"store_id": STORE_B, "items": [{"product_snapshot_id": "x", "product_name": "X",
                                                        "quantity": "-1", "unit": "kg", "unit_price": "1"}]}]
    with pytest.raises(psycopg2.Error):
        checkout(conn, customer, "idem-key-0002", bad)
    inactive = [ORDERS[0], {**ORDERS[1], "store_id": str(uuid.uuid4())}]
    with pytest.raises(psycopg2.Error):
        checkout(conn, customer, "idem-key-0003", inactive)
    assert (count(conn, "checkout_sessions"), count(conn, "orders"), count(conn, "order_items")) == before


def test_rls_order_visibility(conn):
    customer, other = new_user(conn, "customer"), new_user(conn, "customer")
    shop_a, pending_shop = new_user(conn, "shopkeeper"), new_user(conn, "shopkeeper")
    admin = new_user(conn, "customer")
    make_admin(conn, admin)
    sid = checkout(conn, customer, "idem-key-0004", ORDERS)["checkout_session_id"]

    m = as_role(conn, "service_role", None, "select public.request_store_membership(%s, %s)", (shop_a, STORE_A))[0][0]
    as_role(conn, "service_role", None, "select public.review_store_membership(%s, %s, true)", (admin, m["id"]))
    as_role(conn, "service_role", None, "select public.request_store_membership(%s, %s)", (pending_shop, STORE_B))

    q = "select store_id::text from public.orders where checkout_session_id = %s"
    assert len(as_role(conn, "authenticated", customer, q, (sid,))) == 2
    assert as_role(conn, "authenticated", other, q, (sid,)) == []
    assert as_role(conn, "authenticated", shop_a, q, (sid,)) == [(STORE_A,)]
    assert as_role(conn, "authenticated", pending_shop, q, (sid,)) == []
    items = as_role(conn, "authenticated", shop_a,
                    "select count(*) from public.order_items i join public.orders o on o.id = i.order_id "
                    "where o.checkout_session_id = %s", (sid,))
    assert items[0][0] == 1
    assert as_role(conn, "authenticated", other, "select count(*) from public.checkout_sessions where id = %s",
                   (sid,))[0][0] == 0


def test_anon_cannot_read_anything(conn):
    with pytest.raises(psycopg2.Error):
        as_role(conn, "anon", None, "select * from public.orders")


def test_order_status_transitions_and_authorization(conn):
    customer, shop, outsider = new_user(conn, "customer"), new_user(conn, "shopkeeper"), new_user(conn, "shopkeeper")
    admin = new_user(conn, "customer")
    make_admin(conn, admin)
    m = as_role(conn, "service_role", None, "select public.request_store_membership(%s, %s)", (shop, STORE_A))[0][0]
    as_role(conn, "service_role", None, "select public.review_store_membership(%s, %s, true)", (admin, m["id"]))
    sid = checkout(conn, customer, "idem-key-0005", ORDERS)["checkout_session_id"]
    oid = as_role(conn, "authenticated", customer,
                  "select id::text from public.orders where checkout_session_id = %s and store_id = %s",
                  (sid, STORE_A))[0][0]
    upd = "select public.update_order_status(%s, %s, %s)"
    with pytest.raises(psycopg2.Error):
        as_role(conn, "service_role", None, upd, (oid, shop, "READY"))      # skip states
    with pytest.raises(psycopg2.Error):
        as_role(conn, "service_role", None, upd, (oid, outsider, "ACCEPTED"))  # not a member
    with pytest.raises(psycopg2.Error):
        as_role(conn, "service_role", None, upd, (oid, customer, "ACCEPTED"))  # customer
    for s in ("ACCEPTED", "PREPARING", "READY", "COMPLETED"):
        as_role(conn, "service_role", None, upd, (oid, shop, s))
    hist = as_role(conn, "authenticated", customer,
                   "select new_status from public.order_status_history where order_id = %s order by created_at, id",
                   (oid,))
    assert {h[0] for h in hist} == {"PLACED", "ACCEPTED", "PREPARING", "READY", "COMPLETED"}
    with pytest.raises(psycopg2.Error):
        as_role(conn, "service_role", None, upd, (oid, shop, "REJECTED"))  # terminal


def test_membership_review_rules(conn):
    shop, admin = new_user(conn, "shopkeeper"), new_user(conn, "customer")
    make_admin(conn, admin)
    customer = new_user(conn, "customer")
    with pytest.raises(psycopg2.Error):
        as_role(conn, "service_role", None, "select public.request_store_membership(%s, %s)", (customer, STORE_A))
    m = as_role(conn, "service_role", None, "select public.request_store_membership(%s, %s)", (shop, STORE_B))[0][0]
    with pytest.raises(psycopg2.Error):  # non-admin cannot review
        as_role(conn, "service_role", None, "select public.review_store_membership(%s, %s, true)", (shop, m["id"]))
    r = as_role(conn, "service_role", None, "select public.review_store_membership(%s, %s, false)", (admin, m["id"]))
    assert r[0][0]["status"] == "REJECTED"
    with pytest.raises(psycopg2.Error):  # already reviewed
        as_role(conn, "service_role", None, "select public.review_store_membership(%s, %s, true)", (admin, m["id"]))
    again = as_role(conn, "service_role", None, "select public.request_store_membership(%s, %s)", (shop, STORE_B))
    assert again[0][0]["status"] == "PENDING"
