"""Supabase JWT verification (JWKS for asymmetric keys, optional HS256 legacy secret)."""

from __future__ import annotations

import logging
from dataclasses import dataclass

import jwt
from jwt import PyJWKClient

from app.core.config import Settings
from app.core.errors import AuthenticationError, ConfigurationError

logger = logging.getLogger(__name__)

_ASYMMETRIC_ALGS = ["ES256", "RS256"]


@dataclass(frozen=True)
class VerifiedToken:
    user_id: str
    email: str | None
    raw: str


class JwtVerifier:
    def __init__(self, settings: Settings, jwk_client: PyJWKClient | None = None) -> None:
        self._settings = settings
        self._jwk_client = jwk_client
        if self._jwk_client is None and settings.resolved_jwks_url:
            self._jwk_client = PyJWKClient(settings.resolved_jwks_url, cache_keys=True, lifespan=600)

    def verify(self, token: str) -> VerifiedToken:
        if not self._settings.supabase_url:
            raise ConfigurationError("Supabase is not configured on the server")
        try:
            header = jwt.get_unverified_header(token)
        except jwt.PyJWTError as exc:
            raise AuthenticationError("Malformed access token") from exc

        alg = header.get("alg")
        try:
            if alg == "HS256":
                if not self._settings.supabase_jwt_secret:
                    raise AuthenticationError("HS256 tokens are not accepted by this server")
                key: object = self._settings.supabase_jwt_secret
                algorithms = ["HS256"]
            elif alg in _ASYMMETRIC_ALGS and self._jwk_client is not None:
                key = self._jwk_client.get_signing_key_from_jwt(token).key
                algorithms = _ASYMMETRIC_ALGS
            else:
                raise AuthenticationError("Unsupported token algorithm")

            claims = jwt.decode(
                token,
                key=key,  # type: ignore[arg-type]
                algorithms=algorithms,
                audience="authenticated",
                issuer=self._settings.supabase_issuer,
                options={"require": ["exp", "sub", "iss", "aud"]},
                leeway=10,
            )
        except jwt.ExpiredSignatureError as exc:
            raise AuthenticationError("Access token expired") from exc
        except jwt.PyJWKClientError as exc:
            logger.warning("jwks lookup failed: %s", exc)
            raise AuthenticationError("Unable to verify access token") from exc
        except jwt.PyJWTError as exc:
            raise AuthenticationError("Invalid access token") from exc

        if claims.get("role") != "authenticated":
            raise AuthenticationError("Token is not an authenticated user token")
        sub = claims.get("sub")
        if not isinstance(sub, str) or not sub:
            raise AuthenticationError("Token subject missing")
        return VerifiedToken(user_id=sub, email=claims.get("email"), raw=token)
