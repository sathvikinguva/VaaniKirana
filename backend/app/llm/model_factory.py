"""LangChain model factory with primary -> fallback provider failover.

Business logic depends only on `StructuredLLM.invoke(schema, system, user)`; the concrete
provider is chosen entirely through environment configuration.
"""

from __future__ import annotations

import asyncio
import logging
from dataclasses import dataclass, field
from typing import Any, Callable, TypeVar

from pydantic import BaseModel, ValidationError

from app.core.config import Settings
from app.llm.provider_config import ProviderConfig, model_kwargs, validate_provider
from app.schemas.agent import ParseSource, TokenUsage

logger = logging.getLogger(__name__)

T = TypeVar("T", bound=BaseModel)

_TRANSIENT_NAMES = ("timeout", "ratelimit", "rate_limit", "resourceexhausted", "serviceunavailable",
                    "apiconnection", "connecterror", "connection", "internalserver", "overloaded",
                    "deadlineexceeded", "unavailable")


class LLMUnavailable(Exception):
    """All configured providers failed or none is configured."""


class InvalidModelOutput(Exception):
    """The model answered but its output failed schema validation."""


def is_transient(exc: BaseException) -> bool:
    if isinstance(exc, (asyncio.TimeoutError, TimeoutError, ConnectionError, InvalidModelOutput)):
        return True
    status = getattr(exc, "status_code", None) or getattr(getattr(exc, "response", None), "status_code", None)
    if isinstance(status, int) and (status == 429 or status >= 500):
        return True
    name = type(exc).__name__.lower()
    return any(token in name for token in _TRANSIENT_NAMES)


@dataclass
class _Slot:
    config: ProviderConfig
    source: ParseSource
    disabled_reason: str | None = None
    model: Any = None


@dataclass
class LLMResult:
    value: BaseModel
    source: ParseSource
    usage: TokenUsage | None = None
    attempts: list[str] = field(default_factory=list)


def _default_builder(**kwargs: Any) -> Any:
    from langchain.chat_models import init_chat_model

    return init_chat_model(**kwargs)


class StructuredLLM:
    def __init__(self, settings: Settings, builder: Callable[..., Any] | None = None) -> None:
        self._settings = settings
        self._builder = builder or _default_builder
        self._slots: list[_Slot] = []
        configs = [
            (ProviderConfig("primary", settings.llm_provider, settings.llm_model,
                            settings.llm_api_key, settings.llm_base_url), ParseSource.PRIMARY),
            (ProviderConfig("fallback", settings.llm_fallback_provider, settings.llm_fallback_model,
                            settings.llm_fallback_api_key, settings.llm_fallback_base_url), ParseSource.FALLBACK),
        ]
        for cfg, source in configs:
            if not cfg.provider and not cfg.model:
                continue
            slot = _Slot(cfg, source)
            slot.disabled_reason = validate_provider(cfg)
            if slot.disabled_reason is None:
                try:
                    slot.model = self._builder(**model_kwargs(
                        cfg, max_tokens=settings.llm_max_output_tokens,
                        temperature=settings.llm_temperature, timeout=settings.llm_timeout_seconds))
                except Exception as exc:  # incompatible provider/model combination
                    slot.disabled_reason = f"initialisation failed: {type(exc).__name__}"
            if slot.disabled_reason:
                logger.warning("LLM %s provider disabled: %s", cfg.label, slot.disabled_reason)
            self._slots.append(slot)

    @property
    def status(self) -> list[dict[str, str | bool | None]]:
        return [{"slot": s.config.label, "provider": s.config.provider, "model": s.config.model,
                 "enabled": s.disabled_reason is None, "reason": s.disabled_reason} for s in self._slots]

    @property
    def available(self) -> bool:
        return any(s.disabled_reason is None for s in self._slots)

    async def invoke(self, schema: type[T], system: str, user: str) -> LLMResult:
        attempts: list[str] = []
        for slot in self._slots:
            if slot.disabled_reason:
                continue
            try:
                value, usage = await asyncio.wait_for(
                    self._call(slot, schema, system, user), timeout=self._settings.llm_timeout_seconds)
                return LLMResult(value=value, source=slot.source, usage=usage, attempts=attempts)
            except Exception as exc:
                attempts.append(f"{slot.config.label}:{type(exc).__name__}")
                if is_transient(exc):
                    logger.warning("LLM %s failed transiently (%s); trying next", slot.config.label,
                                   type(exc).__name__)
                    continue
                logger.error("LLM %s failed with non-transient error %s", slot.config.label, type(exc).__name__)
                break
        raise LLMUnavailable(";".join(attempts) or "no LLM provider configured")

    async def _call(self, slot: _Slot, schema: type[T], system: str, user: str) -> tuple[T, TokenUsage | None]:
        runnable = slot.model.with_structured_output(schema, include_raw=True)
        out = await runnable.ainvoke([("system", system), ("human", user)])
        raw = out.get("raw") if isinstance(out, dict) else None
        parsed = out.get("parsed") if isinstance(out, dict) else out
        if parsed is None or (isinstance(out, dict) and out.get("parsing_error")):
            raise InvalidModelOutput("model returned unparseable output")
        try:
            value = schema.model_validate(parsed.model_dump() if isinstance(parsed, BaseModel) else parsed)
        except ValidationError as exc:
            raise InvalidModelOutput("model output failed schema validation") from exc
        return value, _usage(raw)


def _usage(raw: Any) -> TokenUsage | None:
    meta = getattr(raw, "usage_metadata", None)
    if not meta:
        return None
    return TokenUsage(input_tokens=int(meta.get("input_tokens", 0)),
                      output_tokens=int(meta.get("output_tokens", 0)),
                      total_tokens=int(meta.get("total_tokens", 0)))
