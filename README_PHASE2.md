# OneLedger 1.0 — Phase 2A: Navigation + authentication foundation

## What this version changes
- Trial Balance, General Ledger, Income Statement, and Balance Sheet are grouped under **Financial Manager** in the sidebar.
- Clicking Trial Balance amounts navigates to `/financial-manager/general-ledger/[account]` (dedicated page). Legacy `/general-ledger/[account]` links redirect.
- Adds `/login`, Next.js HTTP-only session-cookie handlers, and FastAPI authentication endpoints that validate **existing** approved users and entity assignments in the **existing** Postgres database.
- **Does not connect live financial data, enable posting, or alter any existing tables.** Demo figures remain clearly marked.

## Install without losing existing work
Use a new development branch in your **oneledger-next** repo; do not overwrite your Streamlit repository.
The ZIP contains a complete project under `oneledger-1.0/`, rather than a patch. Copy `frontend/` and `backend/` into the new repo as applicable; preserve your own `.env` files and any changes made since Phase 1.

Recommended steps from the repo root:
```sh
git checkout -b feature/phase2-auth-foundation
# Copy source files into the repo, keeping any real .env files local.
cd frontend
npm install
npm run dev
```

**Safe staging:** Do NOT set `ONELEDGER_API_URL` yet. The currently hosted site continues to display demo data, not real financial information. The reorganized Financial Manager sidebar can be deployed safely with demo mode.

## Connect authentication later (requires a hosted backend)
1. Deploy `backend/` to a private backend hosting service and install `backend/requirements.txt`. Start with `uvicorn app.main:app --host 0.0.0.0 --port $PORT` from the backend folder.
2. Set `ONELEDGER_DATABASE_URL` on the **backend host only**, using the existing Supabase **PostgreSQL** connection URI. Do not commit it or place it in Next.js.
3. Generate a random secret (`python3 -c "import secrets; print(secrets.token_urlsafe(48))"`) and set `ONELEDGER_SESSION_SECRET` on backend host. Never commit it.
4. Confirm `GET /health` reports `auth_configured: true`. Do not log into the API via client-side JavaScript; Next.js server routes manage the session cookie.
5. On Vercel, add server-only `ONELEDGER_API_URL=https://your-host`, redeploy. **This activates the login requirement for the entire workspace.**
6. Log in using an already-approved legacy OneLedger username/password. `GET /me` reloads their current role and entity assignments each time.

## Critical safety considerations before real-account rollout
- Backend authenticates with legacy PBKDF2-HMAC-SHA256 (600,000 iterations); it queries `users` and `entity_access` as read-only and preserves approvals.
- No signup, reset, admin edits, or financial API endpoints yet. Those require separate access-control work.
- Authentication relies on the backend session-signing secret and HTTPS. Deploy with HTTPS only. HTTP-only, SameSite=Lax cookies are set by Next.js, not readable by client code.
- **Login rate limiting is not implemented yet.** Before enabling logins publicly, add managed IP/account-based throttling and monitoring. This authentication foundation is not a production security audit.
- This is still a CLASS PROTOTYPE; do not connect actual confidential financial records until the full authorization and audit controls are reviewed.
- Keep GitHub private and verify `.env`, `*.db`, credentials, and database exports are excluded before push.

## Tests
- `python3 -m compileall -q backend/app`
- `cd frontend && npm install && npm run lint && npm run build`
- Run the frontend and verify Financial Manager submenu and account→GL→batch routing while in demo mode.
