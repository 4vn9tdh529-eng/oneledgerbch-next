# OneLedger project instructions

OneLedger is the accounting and consolidation application for the fictional Bulldog Consolidated Holdings. DISE belongs to the classroom case. Read PROJECT_STATUS.md for the current implementation, verification, and next approved work.

## Architecture and development

- The app root contains frontend/ and backend/. Work in this directory. Preserve the existing Next.js App Router, TypeScript, AG Grid journal worksheet, FastAPI, and Supabase PostgreSQL architecture. Streamlit is retired. Preserve its source, repository, and existing data.
- Next.js owns the interface and server-side API forwarding. FastAPI owns identity, authorization, accounting validations, audit, and database access through psycopg. Keep database credentials and session secrets server-side.
- Preserve existing workflows and the enterprise interface. Make focused changes, reuse the existing utilities, and test the affected entry points. Keep legacy records readable. Use a reviewed backup and rollback plan before any live schema change. Obtain explicit approval for live migrations, destructive changes, pushes, and deployments.
- Derive identity and permissions from the server-validated session. Preserve strict same-origin mutation checks, HttpOnly host-only cookies, and Secure cookies over HTTPS and in production. Use local HTTPS to verify Safari. Protect auth and financial responses from caching.
- FastAPI uses a restricted database login. Keep the Supabase Data API closed to OneLedger's public-schema objects for anon, authenticated, and service_role. Add only the database capabilities each feature needs. Financial access checks belong in FastAPI even when the frontend hides the corresponding navigation.

## Entities and permissions

| Identifier | Purpose |
| --- | --- |
| 509001 through 509050 | Operating subsidiaries. Read the assigned ERP tier from the Subsidiary Registry. |
| 992580 | Corporate HQ and the corporate access grant. Authorized corporate users may see all operating subsidiaries under their role. |
| 509000 | Consolidated reporting only. Exclude it from assignment and posting. |

- Administrators manage employee access and shared accounting configuration. The Subsidiary Registry and ERP Mapping workspace are currently administrator-only.
- Accountants can work on journal entries for authorized entities once live journal capabilities exist. Viewers have read access within their entity scope. Neither role can manage employees or approve shared mappings.
- The Corporate Chart of Accounts is available to administrators and authorized HQ users. Subsidiary users see authorized local ERP account codes. Corporate users see standardized corporate account codes. Keep account codes as strings and resolve ERP tiers from registry data rather than inferring them from IDs.
- Test anonymous, wrong-entity, and wrong-role access through the API. Restrict direct database access and exercise both corporate and subsidiary sessions.

## Accounting requirements

- ERP mapping has four independent tiers. Preserve the original source account code alongside the corporate account assigned at posting. Historical reports use the saved corporate account and must remain stable after a remap. Approval changes need a durable, atomic before-and-after audit record.
- Keep drafts editable and posted transactions immutable. Validate entity scope, active accounts, posting periods, balanced debit and credit amounts, source references, and batch lineage. Use fixed-precision amounts and atomic, retry-safe posting. Correct posted entries through auditable reversals.
- Keep General Ledger and Trial Balance under Financial Manager. Reports must respect authorized entity scope. Consolidation uses the dedicated reporting entity and requires explicit treatment of intercompany activity and eliminations.
- Keep demo figures clearly identified. Report verified counts and test results with their scope.
