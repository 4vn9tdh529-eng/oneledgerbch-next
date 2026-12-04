# OneLedger Phase 2B: Connect existing Supabase user accounts to new login

## What this update does
- Existing approved OneLedger users can authenticate using the credentials stored in the **existing Supabase PostgreSQL** `users` table; no account migration and no database writes.
- Backend looks up their current `role` and `entity_access`; Next.js sets an HttpOnly session cookie and requires authentication for `/dashboard`, Journal Entries, Financial Manager, and other workspace pages **when `ONELEDGER_API_URL` is configured**.
- Unapproved users are denied. Only admins can view Administration and ERP Mapping pages. Server-side permission checks must still be implemented on *every future financial API endpoint*.
- Login endpoint has best-effort per-process limits. These are **not shared across multiple servers** and are not a substitute for managed rate limiting and monitoring.
- **The website still uses demo financial records.** There is no live journal posting or financial-data API in this release.
- Financial Manager keeps Trial Balance, General Ledger, Income Statement and Balance Sheet together.

## 1 — Install locally (new Next.js repo, not the old Streamlit repo)
In your `oneledger-next` repository, first make sure your local work is committed or backed up. Create a branch if you have not yet:

```sh
git switch -c feature/phase2b-live-login
```

Copy the ZIP's `frontend/` and `backend/` **contents into those existing folders**. Do **not** copy over any local `.env` file. This ZIP contains example env files only.

## 2 — Get an existing Supabase PostgreSQL connection URL
In your existing Supabase project, open the **Connect** dialog and copy a PostgreSQL connection string. Use a connection method compatible with your network and backend host. The URI must correspond to the same project holding the legacy OneLedger `users` and `entity_access` tables. The DB password is the Supabase **database** password, not your Supabase website password.

**Do not paste the URL, password, or session secret into chat, screenshots, GitHub, frontend files, or Vercel.** If the password contains characters such as `@`, encode them in the URL. You may need to reset the database password if you've forgotten it (consider impact on the original Streamlit app).

## 3 — Run the backend on your Mac
Open a VS Code terminal at the repository root:

```sh
cd backend
python3 -m venv .venv
source .venv/bin/activate
python3 -m pip install -r requirements.txt
```

Create `backend/.env` locally from `.env.example` and substitute your real values. Generate a signing secret with:

```sh
python3 -c "import secrets; print(secrets.token_urlsafe(48))"
```

Environment values are **not** loaded automatically from `.env` in this build. From inside `backend`, export them into your shell before starting the server (or use a private env loader):

```sh
set -a
source .env
set +a
uvicorn app.main:app --reload --host 127.0.0.1 --port 8000
```

> IMPORTANT: `source .env` can misinterpret special shell characters in a database URL. A safer alternative is setting environment variables through a VS Code launch configuration or `python-dotenv`. **If you use `.env`, enclose the URL in single quotes**, and never commit it.

Open `http://127.0.0.1:8000/health` and check that `auth_configured` is `true`. A `true` value means configuration variables exist; it **does not prove** the database is reachable. A successful login tests actual connectivity.

## 4 — Run Next.js in a second terminal
Create `frontend/.env.local` (this is ignored by Git) with:

```env
ONELEDGER_API_URL=http://127.0.0.1:8000
```

This is a **server-only** value; never prefix it with `NEXT_PUBLIC_`.

```sh
cd frontend
npm install
npm run dev
```

Visit `http://localhost:3000`. You should be redirected to `/login`. Sign in with an already-approved OneLedger username/password; then test the sidebar and sign out. A viewer must be prevented from visiting `/administration` and `/erp-mapping` by typing the URL directly.

## 5 — Deploy backend to Render
1. Create a **new Web Service** from your private `oneledger-next` GitHub repository. Set **Root Directory** to `backend` and **Runtime** to Python.
2. Build command: `pip install -r requirements.txt`.
3. Start command: `uvicorn app.main:app --host 0.0.0.0 --port $PORT`.
4. Set these **secret environment variables on Render only**:
   - `ONELEDGER_DATABASE_URL` = your Supabase Postgres URL
   - `ONELEDGER_SESSION_SECRET` = random secret of at least 32 characters
5. Deploy; confirm `https://YOUR-SERVICE.onrender.com/health` returns `auth_configured:true`.
6. **Test against a designated classroom test account and confirm approval, roles, and assigned subsidiary IDs.** Do not test real passwords in a public API client or share their values.

Render's free services can sleep; the first login after inactivity may be slow or time out. For a class presentation, plan for that limitation.

## 6 — Activate login on Vercel *after* backend succeeds
1. Open your Vercel frontend project → **Settings → Environment Variables**.
2. Add `ONELEDGER_API_URL` = `https://YOUR-SERVICE.onrender.com` (no trailing slash), for **Production** and any desired Preview environments.
3. **Redeploy** the frontend from the tested GitHub branch after merging or promoting it through your process. Setting the variable without a new deployment will not update the previously built application.
4. Open the site in a private window. It must redirect you to `/login` before permitting workspace access.
5. Test valid login, incorrect login, logout, viewer admin denial, and inaccessible-backend behavior.

**Do not set the database connection URL or session secret in Vercel**. Vercel talks to the FastAPI service only through `ONELEDGER_API_URL`.

## Security and limitations
- Do not add real financial records to demo pages yet. Phase 2B only reads `users`/`entity_access` for authentication.
- No public signup, password reset, account approvals, financial-record mutations, or journals connected yet; the original Streamlit system still manages approved accounts.
- **Per-process rate limiting** is best-effort only: it resets on restart, and each replica has a separate limit. For real personal/financial information or high-risk access, implement shared/provider rate limiting, monitoring, and security review before proceeding.
- Use HTTPS for the hosted backend and frontend. Do not expose the backend PostgreSQL connection or credentials in the client or logs.
- Avoid switching production on until local and hosted testing pass. If deployed API is down, frontend intentionally refuses access instead of reverting to a public demo.
- No DB schema migration required.

## Local checks
```sh
python3 -m compileall -q backend/app
cd frontend && npm run lint && npm run build
```
