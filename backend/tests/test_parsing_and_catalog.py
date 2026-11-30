from decimal import Decimal

import pytest

from app.core.errors import NotFoundError, ValidationFailed
from app.llm.deterministic import parse_customer_request, parse_shopkeeper_command
from app.schemas.agent import CustomerExtraction, ExtractedItem
from app.schemas.catalog import NewProduct, Unit, convert_quantity
from app.services.catalog_service import CatalogService
from tests.conftest import STORE_A, STORE_B, STORE_C

NAMES = {STORE_A: "Sri Lakshmi Kirana", STORE_B: "Sai General Store", STORE_C: "Venkateswara Provisions"}


# ---- deterministic customer parsing ---------------------------------------
def test_telugu_request_spec_example():
    ex = parse_customer_request("నాకు ఒక కిలో బియ్యం, రెండు లీటర్ల పాలు కావాలి.")
    assert ex.intent == "create_order"
    assert [(i.name, i.quantity, i.unit) for i in ex.items] == [
        ("rice", Decimal(1), Unit.KG), ("milk", Decimal(2), Unit.LITRE)]


def test_english_request_with_compact_units_and_decimals():
    ex = parse_customer_request("I want 2kg sugar and 1.5 litres oil, a packet of bread")
    assert [(i.name, i.quantity, i.unit) for i in ex.items] == [
        ("sugar", Decimal(2), Unit.KG), ("oil", Decimal("1.5"), Unit.LITRE), ("bread", Decimal(1), Unit.PACKET)]


def test_missing_quantity_and_unit_are_left_empty():
    ex = parse_customer_request("rice")
    assert ex.items[0].quantity is None and ex.items[0].unit is None


def test_unknown_telugu_is_not_guessed():
    ex = parse_customer_request("ఏదో తెలియని వస్తువు")
    assert ex.intent == "unknown" and ex.items == []


def test_empty_text():
    assert parse_customer_request("   ").items == []


# ---- deterministic shopkeeper parsing --------------------------------------
@pytest.mark.parametrize("text,op,name,price,stock,unit", [
    ("Add Aashirvaad atta, 5 kg.", "ADD_PRODUCT", "Aashirvaad atta", None, Decimal(5), Unit.KG),
    ("Find Tata Salt.", "SEARCH_PRODUCT", "Tata Salt", None, None, None),
    ("Change atta price from 80 to 100 rupees.", "UPDATE_PRICE", "atta", Decimal(100), None, None),
    ("Set rice stock to 25 kg.", "UPDATE_STOCK", "rice", None, Decimal(25), Unit.KG),
    ("Deactivate Tata Salt", "DEACTIVATE_PRODUCT", "Tata Salt", None, None, None),
])
def test_shopkeeper_commands(text, op, name, price, stock, unit):
    intent = parse_shopkeeper_command(text)
    assert intent.operation == op
    assert intent.product_name == name
    assert intent.price == price and intent.stock == stock and intent.unit == unit


def test_deactivate_this_product_refers_to_context():
    intent = parse_shopkeeper_command("Deactivate this product.")
    assert intent.operation == "DEACTIVATE_PRODUCT" and intent.refers_to_context


def test_unrecognised_command():
    assert parse_shopkeeper_command("what's the weather").operation == "UNKNOWN"


# ---- schema validation ------------------------------------------------------
def test_extraction_schema_rejects_invalid_values():
    with pytest.raises(ValueError):
        ExtractedItem(name="rice", quantity=Decimal(-1))
    with pytest.raises(ValueError):
        ExtractedItem(name="rice", unit="bucket")
    with pytest.raises(ValueError):
        CustomerExtraction(intent="delete_everything", items=[])


def test_unit_conversion():
    assert convert_quantity(Decimal(500), "g", "kg") == Decimal("0.500")
    assert convert_quantity(Decimal(1), "kg", "litre") is None


# ---- mock catalog repository ------------------------------------------------
def test_catalog_lists_only_active_by_default(catalog_repo):
    active = catalog_repo.list_for_store(STORE_C)
    assert all(p.is_active for p in active)
    assert len(catalog_repo.list_for_store(STORE_C, include_inactive=True)) == len(active) + 1


def test_catalog_search_by_telugu_alias_and_store_scope(catalog_repo):
    hits = catalog_repo.search([STORE_B], "పాలు")
    assert hits and all(p.store_id == STORE_B for p, _ in hits)
    assert {p.id for p, _ in hits} == {"sai-milk-heritage", "sai-milk-amul"}


def test_catalog_brand_preference_ranks_higher(catalog_repo):
    hits = catalog_repo.search([STORE_B], "milk", brand="amul")
    assert hits[0][0].id == "sai-milk-amul"


def test_catalog_mutations_and_validation(catalog_repo):
    p = catalog_repo.update_price("slk-atta", Decimal("100"))
    assert p.price == Decimal("100") and catalog_repo.get("slk-atta").price == Decimal("100")
    assert catalog_repo.update_stock("slk-atta", Decimal("7")).stock == Decimal("7")
    with pytest.raises(ValidationFailed):
        catalog_repo.update_stock("slk-atta", Decimal("-1"))
    assert catalog_repo.deactivate("slk-atta").is_active is False
    with pytest.raises(NotFoundError):
        catalog_repo.get("nope")
    added = catalog_repo.add(STORE_A, NewProduct(name="Ragi Flour", unit=Unit.KG, price=Decimal("55")))
    assert catalog_repo.get(added.id).store_id == STORE_A
    with pytest.raises(ValidationFailed):
        catalog_repo.add(STORE_A, NewProduct(name="Ragi Flour", unit=Unit.KG))
    catalog_repo.reset()
    assert catalog_repo.get("slk-atta").is_active


# ---- product matching ------------------------------------------------------
def test_match_ambiguous_across_stores(catalog_repo):
    svc = CatalogService(catalog_repo)
    [m] = svc.match_items([ExtractedItem(name="rice", quantity=Decimal(1), unit=Unit.KG)], NAMES)
    assert m.status == "ambiguous" and len(m.candidates) >= 3


def test_match_clear_winner_and_unit_conversion(catalog_repo):
    svc = CatalogService(catalog_repo)
    [m] = svc.match_items([ExtractedItem(name="curd", quantity=Decimal(2), unit=Unit.PACKET)],
                          {STORE_B: NAMES[STORE_B]})
    assert m.status == "matched" and m.candidates[0].product.id == "sai-curd"
    [m] = svc.match_items([ExtractedItem(name="sugar", quantity=Decimal(500), unit=Unit.G)],
                          {STORE_A: NAMES[STORE_A]})
    assert m.candidates[0].quantity_in_product_unit == Decimal("0.500")


def test_match_not_found_never_substitutes(catalog_repo):
    svc = CatalogService(catalog_repo)
    [m] = svc.match_items([ExtractedItem(name="saffron", quantity=Decimal(1))], NAMES)
    assert m.status == "not_found" and m.candidates == []


def test_match_needs_quantity_and_flags_uncertain_price(catalog_repo):
    svc = CatalogService(catalog_repo)
    [m] = svc.match_items([ExtractedItem(name="tomato")], {STORE_B: NAMES[STORE_B]})
    assert m.status == "needs_input"
    assert "Price needs shopkeeper confirmation" in m.candidates[0].warnings
    assert "Availability needs shopkeeper confirmation" in m.candidates[0].warnings


def test_match_flags_out_of_stock_and_low_stock(catalog_repo):
    svc = CatalogService(catalog_repo)
    [m] = svc.match_items([ExtractedItem(name="milk", quantity=Decimal(1), unit=Unit.LITRE)],
                          {STORE_C: NAMES[STORE_C]})
    assert "Out of stock" in m.candidates[0].warnings
    [m] = svc.match_items([ExtractedItem(name="rice", quantity=Decimal(10), unit=Unit.KG)],
                          {STORE_B: NAMES[STORE_B]})
    assert any(w.startswith("Only 3") for w in m.candidates[0].warnings)


def test_inactive_products_never_match(catalog_repo):
    svc = CatalogService(catalog_repo)
    [m] = svc.match_items([ExtractedItem(name="taj mahal tea", quantity=Decimal(1))], {STORE_C: NAMES[STORE_C]})
    assert m.status == "not_found"
