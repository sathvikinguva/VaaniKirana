from __future__ import annotations

from app.graphs.shopkeeper_graph import build_execution_graph, build_shopkeeper_graph
from app.llm.model_factory import StructuredLLM
from app.repositories.mock_catalog_repository import CatalogRepository
from app.repositories.supabase_repository import SupabaseRepository
from app.schemas.agent import (
    OperationResult,
    Proposal,
    ShopkeeperCommandRequest,
    StructuredOperationRequest,
)
from app.schemas.catalog import ProductOut
from app.services.auth_service import AuthService, CurrentUser
from app.services.confirmation_service import ConfirmationService


class ShopkeeperAgent:
    def __init__(self, llm: StructuredLLM, catalog: CatalogRepository, confirmations: ConfirmationService,
                 auth: AuthService, db: SupabaseRepository) -> None:
        self._confirmations = confirmations

        async def authorize(user_id: str, store_id: str) -> None:
            # Re-read membership from the database; never trust LLM or client state.
            profile = await db.get_profile(user_id)
            await auth.require_store_access(
                CurrentUser(id=user_id, role=(profile or {}).get("role", "customer"), email=None, token=""),
                store_id)

        self._proposals = build_shopkeeper_graph(llm, catalog, confirmations, authorize)
        self._execution = build_execution_graph(catalog, confirmations, authorize)

    async def propose(self, user: CurrentUser, req: ShopkeeperCommandRequest) -> Proposal:
        state = await self._proposals.ainvoke({
            "user_id": user.id, "store_id": req.store_id, "text": req.text.strip(),
            "context_product_id": req.context_product_id, "explicit": None})
        return state["proposal"]

    async def propose_structured(self, user: CurrentUser, req: StructuredOperationRequest) -> Proposal:
        state = await self._proposals.ainvoke({
            "user_id": user.id, "store_id": req.store_id, "text": "",
            "explicit": req.model_dump(mode="json")})
        return state["proposal"]

    async def confirm(self, user: CurrentUser, operation_id: str) -> OperationResult:
        op = await self._confirmations.claim(operation_id, user.id)
        state = await self._execution.ainvoke({"user_id": user.id, "operation": op})
        product = state.get("product")
        if state.get("error"):
            return OperationResult(operation_id=operation_id, status="FAILED", message=state["error"],
                                   product=ProductOut.of(product) if product else None)
        return OperationResult(operation_id=operation_id, status="EXECUTED",
                               message=op["payload"].get("summary", "Done"),
                               product=ProductOut.of(product) if product else None)

    async def reject(self, user: CurrentUser, operation_id: str) -> OperationResult:
        op = await self._confirmations.reject(operation_id, user.id)
        await self._confirmations.audit(user.id, op["store_id"], op["operation_type"], operation_id, True,
                                        {"decision": "REJECTED_BY_USER"})
        return OperationResult(operation_id=operation_id, status="REJECTED", message="Proposal discarded")
