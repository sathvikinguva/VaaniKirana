"""Deterministic (rule-based) parsing used when no LLM provider is available.

Handles common Telugu/English grocery requests and the standard shopkeeper commands.
Returns None/empty when it cannot interpret input safely — callers then ask the user
to clarify rather than guessing.
"""

from __future__ import annotations

import re
import unicodedata
from decimal import Decimal

from app.schemas.agent import CustomerExtraction, ExtractedItem, ShopkeeperIntent
from app.schemas.catalog import Unit

NUMBER_WORDS: dict[str, Decimal] = {
    "half": Decimal("0.5"), "one": Decimal(1), "a": Decimal(1), "an": Decimal(1), "two": Decimal(2),
    "three": Decimal(3), "four": Decimal(4), "five": Decimal(5), "six": Decimal(6), "seven": Decimal(7),
    "eight": Decimal(8), "nine": Decimal(9), "ten": Decimal(10),
    "అర": Decimal("0.5"), "ఒక": Decimal(1), "ఒకటి": Decimal(1), "రెండు": Decimal(2), "మూడు": Decimal(3),
    "నాలుగు": Decimal(4), "ఐదు": Decimal(5), "ఆరు": Decimal(6), "ఏడు": Decimal(7), "ఎనిమిది": Decimal(8),
    "తొమ్మిది": Decimal(9), "పది": Decimal(10),
}

# Exact unit tokens; Telugu inflections are handled by prefix below.
UNIT_WORDS: dict[str, Unit] = {
    "kg": Unit.KG, "kgs": Unit.KG, "kilo": Unit.KG, "kilos": Unit.KG, "kilogram": Unit.KG, "kilograms": Unit.KG,
    "g": Unit.G, "gm": Unit.G, "gms": Unit.G, "gram": Unit.G, "grams": Unit.G,
    "l": Unit.LITRE, "litre": Unit.LITRE, "litres": Unit.LITRE, "liter": Unit.LITRE, "liters": Unit.LITRE, "ltr": Unit.LITRE,
    "ml": Unit.ML, "millilitre": Unit.ML, "milliliter": Unit.ML,
    "packet": Unit.PACKET, "packets": Unit.PACKET, "pack": Unit.PACKET, "packs": Unit.PACKET, "pkt": Unit.PACKET,
    "piece": Unit.PIECE, "pieces": Unit.PIECE, "pcs": Unit.PIECE,
    "dozen": Unit.DOZEN, "dozens": Unit.DOZEN,
}
TE_UNIT_PREFIXES: list[tuple[str, Unit]] = [
    ("కిలో", Unit.KG), ("కేజీ", Unit.KG), ("గ్రా", Unit.G), ("లీట", Unit.LITRE), ("మిల్లీ", Unit.ML),
    ("ప్యాకె", Unit.PACKET), ("పాకె", Unit.PACKET), ("డజ", Unit.DOZEN), ("ముక్క", Unit.PIECE),
]

TE_PRODUCTS: dict[str, str] = {
    "కంది పప్పు": "toor dal", "పెసర పప్పు": "moong dal", "గోధుమ పిండి": "atta", "టీ పొడి": "tea powder",
    "బియ్యం": "rice", "పాలు": "milk", "పప్పు": "dal", "ఉప్పు": "salt", "చక్కెర": "sugar", "పంచదార": "sugar",
    "నూనె": "oil", "గుడ్లు": "eggs", "గుడ్డు": "eggs", "ఉల్లిపాయలు": "onion", "ఉల్లిపాయ": "onion",
    "టమాటాలు": "tomato", "టమాటా": "tomato", "పెరుగు": "curd", "బ్రెడ్": "bread", "ఆటా": "atta",
    "సబ్బు": "soap", "బిస్కెట్లు": "biscuits",
}

KNOWN_EN_WORDS = {w for v in TE_PRODUCTS.values() for w in v.split()} | {
    "atta", "flour", "bread", "egg", "eggs", "onions", "tomatoes", "biscuit", "biscuits", "butter", "ghee",
    "paneer", "coffee", "tea", "jaggery", "rava", "sooji", "maida", "poha", "chilli", "turmeric", "potato",
    "potatoes", "detergent", "shampoo", "toothpaste", "noodles", "basmati", "masoori", "salt", "milk"}

FILLER = {
    "i", "want", "need", "please", "give", "me", "get", "buy", "order", "some", "of", "and", "also", "add",
    "send", "would", "like", "to", "the", "can", "you", "pls", "plz",
    "నాకు", "కావాలి", "ఇవ్వండి", "ఇవ్వు", "కూడా", "మరియు", "తీసుకురండి", "పంపండి", "కొనాలి",
}

_SPLIT_RE = re.compile(r"[,;\n।]+|(?<!\d)\.|\.(?!\d)|\s+and\s+|\s+మరియు\s+|\s*&\s*", re.IGNORECASE)
_WORD_RE = re.compile(r"\d+(?:\.\d+)?|[\wఀ-౿]+", re.UNICODE)


def _norm(text: str) -> str:
    return unicodedata.normalize("NFC", text).strip()


def _unit_of(token: str) -> Unit | None:
    t = token.lower()
    if t in UNIT_WORDS:
        return UNIT_WORDS[t]
    for prefix, unit in TE_UNIT_PREFIXES:
        if t.startswith(prefix):
            return unit
    return None


def _number_of(token: str) -> Decimal | None:
    if re.fullmatch(r"\d+(?:\.\d+)?", token):
        return Decimal(token)
    return NUMBER_WORDS.get(token.lower())


def parse_customer_request(text: str) -> CustomerExtraction:
    items: list[ExtractedItem] = []
    for segment in _SPLIT_RE.split(_norm(text)):
        item = _parse_segment(segment)
        if item is not None:
            items.append(item)
    return CustomerExtraction(intent="create_order" if items else "unknown", items=items)


def _parse_segment(segment: str) -> ExtractedItem | None:
    segment = segment.strip()
    if not segment:
        return None
    name: str | None = None
    for te, en in TE_PRODUCTS.items():  # multi-word Telugu names first (dict order)
        if te in segment:
            name = en
            segment = segment.replace(te, " ")
            break

    quantity: Decimal | None = None
    unit: Unit | None = None
    leftovers: list[str] = []
    for word in _WORD_RE.findall(re.sub(r"(\d)([a-zA-Z])", r"\1 \2", segment)):  # "2kg" -> "2 kg"
        lw = word.lower()
        num = _number_of(word)
        u = _unit_of(word)
        if num is not None and quantity is None:
            quantity = num
        elif u is not None and unit is None:
            unit = u
        elif lw not in FILLER and num is None:
            leftovers.append(lw)

    if name is None:
        # Only accept leftover Latin-script words as a product name; unknown Telugu is not guessed.
        latin = [w for w in leftovers if re.fullmatch(r"[a-z][a-z-]*", w)]
        if not latin or len(latin) != len(leftovers):
            return None
        name = " ".join(latin)
        # Without a quantity/unit, only accept recognised grocery words (avoids "hello there" items).
        if quantity is None and unit is None and not (set(latin) & KNOWN_EN_WORDS):
            return None
    if quantity is not None and quantity <= 0:
        quantity = None
    return ExtractedItem(name=name[:80], quantity=quantity, unit=unit)


# ---- shopkeeper -----------------------------------------------------------
_NUM = r"(\d+(?:\.\d+)?)"
_UNITS = r"(kg|kgs|kilo|kilos|g|grams?|litres?|liters?|l|ml|packets?|packs?|pieces?|pcs|dozen)"

_PRICE_PATTERNS = [
    re.compile(rf"^(?:change|update|set|make)\s+(?:the\s+)?(?P<name>.+?)\s+price\s+(?:from\s+(?:rs\.?\s*|₹\s*)?{_NUM}\s+)?to\s+(?:rs\.?\s*|₹\s*)?(?P<new>\d+(?:\.\d+)?)", re.I),
    re.compile(rf"^(?:change|update|set)\s+(?:the\s+)?price\s+of\s+(?P<name>.+?)\s+(?:from\s+(?:rs\.?\s*|₹\s*)?{_NUM}\s+)?to\s+(?:rs\.?\s*|₹\s*)?(?P<new>\d+(?:\.\d+)?)", re.I),
]
_STOCK_PATTERNS = [
    re.compile(rf"^(?:set|update|change|make)\s+(?:the\s+)?(?P<name>.+?)\s+stock\s+to\s+(?P<qty>\d+(?:\.\d+)?)\s*(?P<unit>{_UNITS})?\b", re.I),
    re.compile(rf"^(?:set|update|change)\s+(?:the\s+)?stock\s+of\s+(?P<name>.+?)\s+to\s+(?P<qty>\d+(?:\.\d+)?)\s*(?P<unit>{_UNITS})?\b", re.I),
]
_ADD_RE = re.compile(
    rf"^add\s+(?:new\s+product\s+)?(?P<name>.+?)(?:\s*,\s*|\s+)(?P<qty>\d+(?:\.\d+)?)\s*(?P<unit>{_UNITS})\b"
    rf"(?:.*?(?:at|for|price)\s+(?:rs\.?\s*|₹\s*)?(?P<price>\d+(?:\.\d+)?))?", re.I)
_ADD_SIMPLE_RE = re.compile(r"^add\s+(?:new\s+product\s+)?(?P<name>[^\d,]+?)\s*$", re.I)
_FIND_RE = re.compile(r"^(?:find|search(?:\s+for)?|look\s*up|show|check)\s+(?P<name>.+)$", re.I)
_DEACTIVATE_RE = re.compile(r"^(?:deactivate|disable|remove|delist)\s+(?P<name>.+)$", re.I)
_THIS_RE = re.compile(r"^(?:this|that|the)\s+(?:product|item)$", re.I)


def _clean_name(name: str) -> str:
    return re.sub(r"\s+", " ", name.strip(" .,!?'\"")).strip()


def parse_shopkeeper_command(text: str) -> ShopkeeperIntent:
    t = _clean_name(_norm(text))
    for pat in _PRICE_PATTERNS:
        if m := pat.match(t):
            return ShopkeeperIntent(operation="UPDATE_PRICE", product_name=_clean_name(m.group("name")),
                                    price=Decimal(m.group("new")))
    for pat in _STOCK_PATTERNS:
        if m := pat.match(t):
            return ShopkeeperIntent(operation="UPDATE_STOCK", product_name=_clean_name(m.group("name")),
                                    stock=Decimal(m.group("qty")),
                                    unit=_unit_of(m.group("unit")) if m.group("unit") else None)
    if m := _ADD_RE.match(t):
        return ShopkeeperIntent(operation="ADD_PRODUCT", product_name=_clean_name(m.group("name")),
                                stock=Decimal(m.group("qty")), unit=_unit_of(m.group("unit")),
                                price=Decimal(m.group("price")) if m.group("price") else None)
    if m := _ADD_SIMPLE_RE.match(t):
        return ShopkeeperIntent(operation="ADD_PRODUCT", product_name=_clean_name(m.group("name")))
    if m := _DEACTIVATE_RE.match(t):
        name = _clean_name(m.group("name"))
        if _THIS_RE.match(name):
            return ShopkeeperIntent(operation="DEACTIVATE_PRODUCT", refers_to_context=True)
        return ShopkeeperIntent(operation="DEACTIVATE_PRODUCT", product_name=name)
    if m := _FIND_RE.match(t):
        return ShopkeeperIntent(operation="SEARCH_PRODUCT", product_name=_clean_name(m.group("name")))
    return ShopkeeperIntent(operation="UNKNOWN")
