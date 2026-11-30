"""Dependency wiring. One `Container` per app; tests build it with fakes."""

from __future__ import annotations

from dataclasses import dataclass

from fastapi import Depends, Request
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from app.agents.customer_agent import CustomerAgent
from app.agents.shopkeeper_agent import ShopkeeperAgent
from app.core.config import Settings
from app.core.errors import AuthenticationError, AuthorizationError
from app.core.security import JwtVerifier
from app.llm.model_factory import StructuredLLM
from app.repositories.mock_catalog_repository import MockCatalogRepository
from app.repositories.supabase_repository import SupabaseRepository
from app.services.auth_service import AuthService, CurrentUser
from app.services.catalog_service import CatalogService
from app.services.checkout_service import CheckoutService
from app.services.confirmation_service import ConfirmationService
from app.services.order_service import OrderService
from app.services.store_service import StoreService


@dataclass
class Container:
    settings: Settings
    db: SupabaseRepository
    catalog_repo: MockCatalogRepository
    llm: StructuredLLM
    auth: AuthService
    stores: StoreService
    catalog: CatalogService
    checkout: CheckoutService
    orders: OrderService
    confirmations: ConfirmationService
    customer_agent: CustomerAgent
    shopkeeper_agent: ShopkeeperAgent


def build_container(settings: Settings, *, db: SupabaseRepository | None = None,
                    verifier: JwtVerifier | None = None, llm: StructuredLLM | None = None,
                    catalog_repo: MockCatalogRepository | None = None) -> Container:
    db = db or SupabaseRepository(settings)
    catalog_repo = catalog_repo or MockCatalogRepository(settings.catalog_seed_path)
    llm = llm or StructuredLLM(settings)
    auth = AuthService(verifier or JwtVerifier(settings), db)
    stores = StoreService(db)
    catalog = CatalogService(catalog_repo)
    confirmations = ConfirmationService(db, settings.pending_operation_ttl_seconds)
    return Container(
        settings=settings, db=db, catalog_repo=catalog_repo, llm=llm, auth=auth, stores=stores,
        catalog=catalog, checkout=CheckoutService(catalog_repo, stores, db), orders=OrderService(db),
        confirmations=confirmations, customer_agent=CustomerAgent(llm, catalog, stores),
        shopkeeper_agent=ShopkeeperAgent(llm, catalog_repo, confirmations, auth, db))


def get_container(request: Request) -> Container:
    return request.app.state.container


_bearer = HTTPBearer(auto_error=False)


async def current_user(creds: HTTPAuthorizationCredentials | None = Depends(_bearer),
                       c: Container = Depends(get_container)) -> CurrentUser:
    if creds is None or creds.scheme.lower() != "bearer" or not creds.credentials:
        raise AuthenticationError("Missing bearer token")
    return await c.auth.authenticate(creds.credentials)


def require_role(*roles: str):
    async def _dep(user: CurrentUser = Depends(current_user)) -> CurrentUser:
        if user.role not in roles:
            raise AuthorizationError(f"This action requires role: {', '.join(roles)}")
        return user
    return _dep
