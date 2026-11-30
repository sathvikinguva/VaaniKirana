"""Provider configuration and compatibility checks for LangChain `init_chat_model`."""

from __future__ import annotations

import importlib.util
from dataclasses import dataclass

# provider id (as accepted by init_chat_model) -> (integration module, needs api key)
SUPPORTED_PROVIDERS: dict[str, tuple[str, bool]] = {
    "openai": ("langchain_openai", True),          # also OpenAI-compatible APIs via LLM_BASE_URL
    "google_genai": ("langchain_google_genai", True),
    "xai": ("langchain_xai", True),
    "groq": ("langchain_groq", True),              # hosted Llama models
    "together": ("langchain_together", True),      # hosted Llama models
    "fireworks": ("langchain_fireworks", True),    # hosted Llama models
    "anthropic": ("langchain_anthropic", True),
    "ollama": ("langchain_ollama", False),         # self-hosted Llama
}


@dataclass(frozen=True)
class ProviderConfig:
    label: str  # "primary" | "fallback"
    provider: str
    model: str
    api_key: str
    base_url: str


def validate_provider(cfg: ProviderConfig) -> str | None:
    """Return a human-readable reason when the provider cannot be used, else None."""
    if not cfg.provider or not cfg.model:
        return "provider or model not configured"
    spec = SUPPORTED_PROVIDERS.get(cfg.provider)
    if spec is None:
        return f"unsupported provider '{cfg.provider}' (supported: {', '.join(sorted(SUPPORTED_PROVIDERS))})"
    module, needs_key = spec
    if importlib.util.find_spec(module) is None:
        return f"integration package '{module}' is not installed"
    if needs_key and not cfg.api_key:
        return "API key missing"
    return None


def model_kwargs(cfg: ProviderConfig, *, max_tokens: int, temperature: float, timeout: float) -> dict:
    kwargs: dict = {
        "model": cfg.model,
        "model_provider": cfg.provider,
        "temperature": temperature,
        "max_tokens": max_tokens,
        "timeout": timeout,
    }
    if cfg.api_key:
        kwargs["api_key"] = cfg.api_key
    if cfg.base_url:
        kwargs["base_url"] = cfg.base_url
    return kwargs
