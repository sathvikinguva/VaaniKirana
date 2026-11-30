# Vaani Kirana

**Vaani Kirana** is a voice-first grocery ordering and kirana store management platform for local Indian kirana stores. It supports Telugu and English.

- **Customers** speak or type what they need, for example *"నాకు ఒక కిలో బియ్యం, రెండు లీటర్ల పాలు కావాలి"*. They review the matched products from one or more stores and place a single checkout. That checkout becomes one independent order per store.
- **Shopkeepers** manage their catalog by voice, for example *"Change atta price from 80 to 100 rupees"*. Every change is proposed, validated and confirmed before it runs. They also process incoming orders (accept → prepare → ready → complete, or reject).

> **Data boundaries.** The **product catalog is mock/sample data**: JSON seed data in a shared backend repository, which resets on restart. **Authentication, profiles, stores, memberships, checkouts, orders, order history, pending AI operations and audit logs are real**, stored in hosted Supabase PostgreSQL.

---

## Architecture

```
Flutter (Android + Web, Riverpod, go_router)
   │  Supabase Auth (login/register/reset)   ── supabase_flutter, publishable key only
   │  REST + user JWT                         ── /api/*
   ▼
FastAPI (modular monolith)
   ├─ core/        config, JWT (JWKS) verification, rate limit, body limit, errors
   ├─ api/         routes (thin)
   ├─ services/    auth, stores, catalog/matching, checkout, orders, confirmations
   ├─ agents/ + graphs/   LangGraph customer & shopkeeper workflows
   ├─ llm/         LangChain init_chat_model factory, primary→fallback→deterministic
   └─ repositories/
        ├─ mock_catalog_repository.py   (shared MOCK catalog, JSON seed)
        └─ supabase_repository.py       (PostgREST: user JWT for reads, service role for trusted RPCs)
   ▼
Hosted Supabase PostgreSQL  ── RLS on every table, trusted RPCs for writes
```

Key guarantees:

| Concern | How |
|---|---|
| Roles can't be self-granted | Signup trigger accepts only `customer`/`shopkeeper`. `role` is not client-writable (column grants). Admin is assigned by SQL. |
| Store access | Shopkeeper needs an **APPROVED** membership. Only an admin can approve, and never their own request. |
| Data isolation | RLS: customers see only their own checkouts and orders. Shopkeepers see only their approved stores' orders. |
| Atomic multi-store checkout | `create_checkout` PL/pgSQL RPC: one transaction, all store orders or none. Idempotency key is unique per customer. |
| Server-side prices | Backend recomputes totals from the catalog and rejects stale reviews (`409 review_stale`). Uncertain prices are stored as `NULL` and flagged. |
| Order lifecycle | Transitions are validated in Python **and** in SQL (`update_order_status`). History and audit rows are written. |
| AI safety | The LLM only *proposes*. Pydantic validates output, the backend validates the operation, and the user confirms. Pending ops expire, can't be confirmed twice, and are revalidated before execution. |
| Secrets | Flutter holds only the Supabase URL and publishable key. Service-role and LLM keys stay on the server. |

---

## Quick start (Docker)

Prerequisites: Docker Desktop, plus a Supabase project for real auth and orders.

```powershell
copy .env.example .env      # then fill in the values (see below)
docker compose up --build
```

- App: **http://localhost:3000**
- API docs (OpenAPI): **http://localhost:3000/api/docs** (also http://localhost:8000/api/docs)

Without `.env`, both containers still start. The web app shows a **configuration screen** listing the missing settings. It never offers a fake login. LLM keys are optional: without them the app uses the deterministic Telugu/English parser.

### 1. Set up Supabase (one time)

1. Create a project at supabase.com.
2. In **SQL Editor**, run the files in `supabase/migrations/` **in filename order**:
   - `…01_schema.sql`: tables, constraints, signup trigger
   - `…02_rls.sql`: RLS policies, grants, Realtime publication for `orders`
   - `…03_rpc.sql`: trusted RPCs (checkout, order status, memberships), executable by `service_role` only
   - `…04_seed_stores.sql`: the three demo stores (IDs match the catalog seed)
3. **Project Settings → API**: copy the Project URL, the publishable/anon key and the service-role key into `.env`.
4. Optional, for faster demos: under **Authentication → Providers → Email**, disable "Confirm email".
5. **Create an admin** to approve shopkeepers. Register a normal account in the app, then run:
   ```sql
   update public.profiles set role = 'admin' where email = 'admin@example.com';
   ```

### 2. Choose LLM providers (optional)

All provider wiring goes through `langchain.chat_models.init_chat_model`. Change providers with env vars only.

| Provider | `LLM_PROVIDER` | Needs | Example `LLM_MODEL` |
|---|---|---|---|
| OpenAI | `openai` | `LLM_API_KEY` | `gpt-4o-mini` |
| Google Gemini | `google_genai` | `LLM_API_KEY` | `gemini-2.5-flash` |
| xAI Grok | `xai` | `LLM_API_KEY` | `grok-3-mini` |
| Llama on Groq | `groq` | `LLM_API_KEY` | `llama-3.3-70b-versatile` |
| Llama via OpenAI-compatible API (vLLM, etc.) | `openai` | `LLM_API_KEY`, `LLM_BASE_URL` | your model id |
| Together / Fireworks / Anthropic / Ollama | `together` / `fireworks` / `anthropic` / `ollama` | install the matching `langchain-*` package | — |

Set `LLM_FALLBACK_*` the same way for the secondary provider. The fallback is used for timeouts, rate limits, outages, connection errors and invalid structured output. Non-transient errors such as a bad API key don't fail over. If both providers fail, the **deterministic parser** handles common requests. If it can't safely interpret the input, the user is asked to edit it. `GET /api/ai/status` shows which providers are active.

Model names in the table are examples only. Nothing in code depends on a specific provider or model.

---

## Voice input

| Platform | How |
|---|---|
| **Android** | Use **Wispr Flow** as your dictation tool. Tap the "Speak or type" box, start Wispr Flow from its own keyboard or shortcut, and dictate. The text lands in the field, where you can edit it before submitting. The app does *not* launch or control Wispr Flow. |
| **Web** | When the browser exposes `SpeechRecognition`/`webkitSpeechRecognition` (e.g. Chrome), a **Speak** button appears with a తెలుగు/English toggle. Permission denial, unsupported browsers and recognition errors are reported, and you can always type instead. |
| **Everywhere** | Manual typing always works. |

Mixed Telugu-English speech works when the speech provider supports it. It is not guaranteed.

---

## Running locally without Docker

Backend (Python 3.12+):

```powershell
cd backend
pip install -r requirements-dev.txt
uvicorn app.main:app --reload --port 8000     # reads ../.env
```

Frontend (Flutter 3.44+):

```powershell
cd frontend
flutter pub get
flutter run -d chrome --dart-define=SUPABASE_URL=https://xxx.supabase.co --dart-define=SUPABASE_ANON_KEY=... --dart-define=API_BASE_URL=http://localhost:8000
```

If you call the API directly from a dev server origin, set `CORS_ORIGINS=http://localhost:<port>`.

Android (emulator reaching the host backend):

```powershell
flutter build apk --release --dart-define=SUPABASE_URL=https://xxx.supabase.co --dart-define=SUPABASE_ANON_KEY=... --dart-define=API_BASE_URL=http://10.0.2.2:8000
```

Cleartext HTTP is allowed only for `10.0.2.2` and `localhost`. Use HTTPS for a deployed API.

---

## Tests

```powershell
cd backend
python -m pytest -q                       # unit + API tests (LLMs are mocked, Supabase is faked)
```

Database integration tests run the **real migrations, RLS and RPCs** on PostgreSQL:

```powershell
docker run -d --name vk-test-pg -e POSTGRES_PASSWORD=postgres -p 54329:5432 postgres:16-alpine
$env:VK_TEST_DATABASE_URL="postgresql://postgres:postgres@localhost:54329/postgres"
python -m pytest -q tests/test_db_integration.py
docker rm -f vk-test-pg
```

```powershell
cd frontend
flutter analyze
flutter test
```

---

## API

Every route except `/api/health` requires `Authorization: Bearer <Supabase access token>`. The full schema is at `/api/docs`.

| Method | Path | Role | Purpose |
|---|---|---|---|
| GET | `/api/health` | — | Liveness + config status |
| GET | `/api/me` | any | Profile (role from DB) |
| GET | `/api/stores`, `/api/stores/{id}` | any | Demo stores |
| POST | `/api/stores/{id}/membership-request` | shopkeeper | Request store access |
| GET | `/api/shopkeeper/membership` | shopkeeper | My memberships |
| GET | `/api/admin/memberships/pending` | admin | Pending requests |
| POST | `/api/admin/memberships/{id}/review` | admin | Approve/reject `{approve: bool}` |
| GET | `/api/catalog/{store_id}?q=&include_inactive=` | any (inactive: store members) | Mock catalog |
| POST | `/api/ai/customer/parse` | customer | Text → extraction + matches (LangGraph) |
| POST | `/api/ai/customer/match` | customer | Re-match edited items |
| POST | `/api/checkout/review` | customer | Server-computed review (creates nothing) |
| POST | `/api/checkout/confirm` | customer | Atomic, idempotent multi-store order creation |
| GET | `/api/orders` | customer | Checkout sessions with per-store orders |
| GET | `/api/orders/{id}` | owner / store member | One order (RLS) |
| GET | `/api/shopkeeper/orders?store_id=&status=` | shopkeeper | Orders of approved stores |
| PATCH | `/api/orders/{id}/status` | shopkeeper | Lifecycle transition |
| POST | `/api/ai/shopkeeper/command` | shopkeeper | Voice/text command → proposal |
| POST | `/api/shopkeeper/operations` | shopkeeper | Manual change → proposal |
| POST | `/api/ai/operations/{id}/confirm` | shopkeeper | Revalidate + execute + audit |
| POST | `/api/ai/operations/{id}/reject` | shopkeeper | Discard proposal |
| GET | `/api/ai/status` | any | Active LLM providers |

Errors use the shape `{"error": {"code": "...", "message": "..."}}`.

---

## Known limitations

- The catalog is **mock data in backend memory**. Changes persist until the backend restarts and are per-process, so run a single backend replica. Checkout does not decrement mock stock.
- The rate limiter is in-memory and per-process.
- Payments and delivery tracking are out of scope.
- Realtime only signals the app to refetch. Data still flows through the backend.
- Browser speech recognition depends on the browser. Wispr Flow works through text input only.
- Integration with a live Supabase project, live LLM providers and real devices must be verified with your own credentials. See `docs/PROGRESS.md` for what has been tested.
