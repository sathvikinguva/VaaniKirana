from __future__ import annotations

from fastapi import APIRouter, Depends

from app.core.dependencies import Container, current_user, get_container, require_role
from app.schemas.agent import (
    CustomerMatchRequest,
    CustomerParseRequest,
    CustomerParseResponse,
    ItemMatch,
    OperationResult,
    Proposal,
    ShopkeeperCommandRequest,
    StructuredOperationRequest,
)
from app.services.auth_service import CurrentUser
from app.services.store_service import ensure_uuid

router = APIRouter(prefix="/api", tags=["ai"])


@router.get("/ai/status")
async def ai_status(_: CurrentUser = Depends(current_user), c: Container = Depends(get_container)):
    """Which LLM providers are active. Deterministic parsing is always available."""
    return {"providers": c.llm.status, "deterministic_fallback": True}


@router.post("/ai/customer/parse", response_model=CustomerParseResponse)
async def customer_parse(req: CustomerParseRequest, _: CurrentUser = Depends(require_role("customer")),
                         c: Container = Depends(get_container)):
    return await c.customer_agent.parse(req.text, req.store_ids)


@router.post("/ai/customer/match", response_model=list[ItemMatch])
async def customer_match(req: CustomerMatchRequest, _: CurrentUser = Depends(require_role("customer")),
                         c: Container = Depends(get_container)):
    return await c.customer_agent.match(req.items, req.store_ids)


@router.post("/ai/shopkeeper/command", response_model=Proposal)
async def shopkeeper_command(req: ShopkeeperCommandRequest,
                             user: CurrentUser = Depends(require_role("shopkeeper")),
                             c: Container = Depends(get_container)):
    """Interpret a voice/text command into a proposal. Nothing changes until confirmed."""
    ensure_uuid(req.store_id, "store id")
    await c.auth.require_store_access(user, req.store_id)
    return await c.shopkeeper_agent.propose(user, req)


@router.post("/shopkeeper/operations", response_model=Proposal, tags=["catalog"])
async def structured_operation(req: StructuredOperationRequest,
                               user: CurrentUser = Depends(require_role("shopkeeper")),
                               c: Container = Depends(get_container)):
    """Manual catalog change; produces the same confirmable proposal as a voice command."""
    ensure_uuid(req.store_id, "store id")
    await c.auth.require_store_access(user, req.store_id)
    return await c.shopkeeper_agent.propose_structured(user, req)


@router.post("/ai/operations/{operation_id}/confirm", response_model=OperationResult)
async def confirm_operation(operation_id: str, user: CurrentUser = Depends(require_role("shopkeeper")),
                            c: Container = Depends(get_container)):
    return await c.shopkeeper_agent.confirm(user, operation_id)


@router.post("/ai/operations/{operation_id}/reject", response_model=OperationResult)
async def reject_operation(operation_id: str, user: CurrentUser = Depends(require_role("shopkeeper")),
                           c: Container = Depends(get_container)):
    return await c.shopkeeper_agent.reject(user, operation_id)
