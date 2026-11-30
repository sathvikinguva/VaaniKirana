"""Concise prompts (token-conscious). The catalog is never sent to the model."""

CUSTOMER_EXTRACTION_SYSTEM = (
    "Extract grocery items from a Telugu, English or mixed request. "
    "Translate product names to short English (e.g. బియ్యం->rice, పాలు->milk). "
    "quantity: number or null if not said. unit: one of kg,g,litre,ml,packet,piece,dozen or null. "
    "brand only if stated. Never invent items, prices or stock. "
    "intent=unknown if it is not a grocery order."
)

SHOPKEEPER_COMMAND_SYSTEM = (
    "Classify a kirana shopkeeper catalog command. operation: ADD_PRODUCT, SEARCH_PRODUCT, "
    "UPDATE_PRICE (price=new price in rupees), UPDATE_STOCK (stock=new quantity), "
    "DEACTIVATE_PRODUCT, or UNKNOWN. product_name in English without quantities. "
    "For ADD_PRODUCT a stated quantity is initial stock. refers_to_context=true for 'this product'. "
    "Use null for anything not stated. Never guess values."
)
