"""Provider abstraction and failover. All LLM calls are mocked — no paid API calls."""

import asyncio
from decimal import Decimal
from types import SimpleNamespace

import pytest

from app.core.config import Settings
from app.graphs.customer_graph import build_customer_graph
from app.llm.model_factory import LLMUnavailable, StructuredLLM, is_transient
from app.llm.provider_config import ProviderConfig, validate_provider
from app.schemas.agent import CustomerExtraction, ParseSource
from app.services.catalog_service import CatalogService
from tests.conftest import STORE_B


class RateLimitError(Exception):
    pass


class AuthenticationError(Exception):
    pass


class FakeModel:
    def __init__(self, behaviour):
        self.behaviour = behaviour
        self.calls = 0

    def with_structured_output(self, schema, include_raw=False):
        model = self

        class Runnable:
            async def ainvoke(self, messages):
                model.calls += 1
                result = model.behaviour
                if isinstance(result, BaseException):
                    raise result
                if result == "hang":
                    await asyncio.sleep(5)
                return result
        return Runnable()


GOOD = {
    "raw": SimpleNamespace(usage_metadata={"input_tokens": 50, "output_tokens": 20, "total_tokens": 70}),
    "parsed": {"intent": "create_order", "items": [{"name": "milk", "quantity": 2, "unit": "litre"}]},
    "parsing_error": None,
}
INVALID = {"raw": None, "parsed": {"intent": "create_order", "items": [{"name": "milk", "quantity": -3}]},
           "parsing_error": None}
UNPARSEABLE = {"raw": None, "parsed": None, "parsing_error": ValueError("bad json")}


def make_llm(primary, fallback=None, timeout=1.0):
    models = {"primary-model": FakeModel(primary), "fallback-model": FakeModel(fallback)}
    settings = Settings(_env_file=None, llm_provider="openai", llm_model="primary-model", llm_api_key="k",
                        llm_fallback_provider="google_genai" if fallback is not None else "",
                        llm_fallback_model="fallback-model" if fallback is not None else "",
                        llm_fallback_api_key="k2", llm_timeout_seconds=timeout)
    llm = StructuredLLM(settings, builder=lambda **kw: models[kw["model"]])
    return llm, models


@pytest.fixture(autouse=True)
def _pretend_integrations_installed(monkeypatch):
    monkeypatch.setattr("app.llm.provider_config.importlib.util.find_spec", lambda name: object())


async def test_primary_success_with_usage():
    llm, models = make_llm(GOOD, GOOD)
    res = await llm.invoke(CustomerExtraction, "sys", "2 litres milk")
    assert res.source is ParseSource.PRIMARY
    assert res.value.items[0].quantity == Decimal(2)
    assert res.usage.total_tokens == 70
    assert models["fallback-model"].calls == 0


async def test_primary_rate_limited_falls_back():
    llm, _ = make_llm(RateLimitError("429"), GOOD)
    res = await llm.invoke(CustomerExtraction, "sys", "milk")
    assert res.source is ParseSource.FALLBACK and res.attempts == ["primary:RateLimitError"]


async def test_primary_timeout_falls_back():
    llm, _ = make_llm("hang", GOOD, timeout=0.2)
    res = await llm.invoke(CustomerExtraction, "sys", "milk")
    assert res.source is ParseSource.FALLBACK


async def test_invalid_structured_output_is_rejected_then_fallback():
    llm, _ = make_llm(INVALID, GOOD)
    assert (await llm.invoke(CustomerExtraction, "sys", "milk")).source is ParseSource.FALLBACK
    llm, _ = make_llm(UNPARSEABLE, GOOD)
    assert (await llm.invoke(CustomerExtraction, "sys", "milk")).source is ParseSource.FALLBACK


async def test_both_providers_unavailable():
    llm, _ = make_llm(RateLimitError(), TimeoutError())
    with pytest.raises(LLMUnavailable):
        await llm.invoke(CustomerExtraction, "sys", "milk")


async def test_non_transient_error_does_not_fail_over():
    llm, models = make_llm(AuthenticationError("bad key"), GOOD)
    with pytest.raises(LLMUnavailable):
        await llm.invoke(CustomerExtraction, "sys", "milk")
    assert models["fallback-model"].calls == 0


def test_transient_classification():
    assert is_transient(TimeoutError())
    assert is_transient(type("APIStatusError", (Exception,), {"status_code": 503})())
    assert not is_transient(ValueError("bad input"))


def test_unsupported_provider_configuration(monkeypatch):
    assert "unsupported provider" in validate_provider(ProviderConfig("primary", "madeup", "m", "k", ""))
    assert validate_provider(ProviderConfig("primary", "openai", "m", "", "")) == "API key missing"
    monkeypatch.setattr("app.llm.provider_config.importlib.util.find_spec", lambda name: None)
    assert "not installed" in validate_provider(ProviderConfig("primary", "xai", "grok", "k", ""))
    llm = StructuredLLM(Settings(_env_file=None, llm_provider="madeup", llm_model="m", llm_api_key="k"))
    assert not llm.available and llm.status[0]["enabled"] is False


async def test_graph_uses_deterministic_parser_when_providers_fail(catalog_repo):
    llm, _ = make_llm(RateLimitError(), RateLimitError())
    graph = build_customer_graph(llm, CatalogService(catalog_repo))
    state = await graph.ainvoke({"text": "రెండు లీటర్ల పాలు", "store_names": {STORE_B: "Sai General Store"}})
    assert state["source"] is ParseSource.DETERMINISTIC
    assert state["extraction"].items[0].name == "milk"
    assert state["matches"][0].status == "ambiguous"  # two milk brands at Sai


async def test_graph_without_any_llm_configured(catalog_repo):
    llm = StructuredLLM(Settings(_env_file=None))
    graph = build_customer_graph(llm, CatalogService(catalog_repo))
    state = await graph.ainvoke({"text": "hello there", "store_names": {}})
    assert state["extraction"].intent == "unknown" and "couldn't find" in state["message"]
