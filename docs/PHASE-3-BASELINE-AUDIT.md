# BizTrack Phase 3 — Baseline Audit

**Status:** Initial repository inspection; not a production security certification.  
**Branch:** `feat/biztrack-phase3-baseline-audit`  
**Baseline:** `main` at `0f30b69e3abc7a08165afc98b14be94f44f638e7`

## Purpose

Establish an evidence-based starting point for Phase 3: security, reliability, integration and production readiness. This document distinguishes observed repository facts from risks that still require runtime verification.

## Repository baseline

- The default branch is `main`.
- Phase 2 is present in `main`, including the product-sales migration, product sales UI and a database contract test.
- The repository currently has a GitHub Actions workflow with frontend build and local Supabase database jobs.
- At the time of this audit, the repository has no open pull requests.
- The package manifest defines a production build script but no unit, browser end-to-end, lint, type-check or coverage scripts.
- The architecture, database and offline-sync documents contain status statements that predate the current migrations and implementation. They must be reconciled with the actual code before being treated as authoritative.

## Initial findings

### 1. Validation coverage

**Observed**
- CI runs `npm install`, `npm run build`, local Supabase startup, `supabase db reset --local` and `supabase test db`.
- Database tests include Phase 1 RLS behaviour and Phase 2 product-sales contract scenarios.
- The Phase 2 database contract test exercises owner-side product creation, a sale, replay of the same mutation, stock deduction, cost snapshot, payload collision and an oversell attempt.

**Gaps to close**
- Add explicit employee-side product/sales scenarios for permitted, restricted, suspended and unrelated users.
- Add two-session concurrent stock depletion tests.
- Add lifecycle tests for invitations, membership removal and permission changes after a session is already active.
- Add analytics reconciliation tests for reversed transactions and workspace-local date boundaries.
- Add browser-level tests for online/offline/reload/reconnect flows.
- Add reproducible dependency installation using a committed lockfile and `npm ci`.

### 2. Offline queue and identity isolation

**Observed**
- `src/lib/offlineQueue.js` uses one IndexedDB database named `biztrack-offline`, version 1, with an outbox keyed by `mutationId`.
- Queue records contain a workspace ID and payload, but the inspected helper does not persist an authenticated user ID as an ownership boundary.
- The inspected helper filters sync work by workspace and retries failed work by returning it to `pending`.
- A cleanup helper deletes records marked `synced`.

**Risks requiring resolution**
- Define and enforce a per-user/per-workspace local data ownership policy, especially across sign-out, account switching and shared devices.
- Ensure a pending mutation cannot be sent under a different authenticated user's session.
- Preserve failed/conflicted records with actionable states and diagnostics; ensure cleanup cannot erase the only recoverable copy before the user-facing acknowledgement policy permits it.
- Verify the Phase 2 product-sales queue separately; do not assume this legacy entry queue describes every outbox path.
- Test storage quota errors, browser restart, lost server acknowledgement and retry idempotency.

### 3. Security and tenancy

**Observed**
- The application uses the `biztrack` schema and a separate `biztrack_private` schema according to the integration documentation.
- Database RLS tests exist for owner, restricted employee, permission-granted employee, suspended employee, suspended workspace and unrelated user cases for the original entries workflow.
- Phase 2 product/sales tables have RLS enabled and selected RPC grants are checked by the Phase 2 contract test.

**Gaps to close**
- Verify RLS behaviour on every Phase 2 table and every exposed read path, not only the presence of RLS flags.
- Verify function EXECUTE grants, SECURITY DEFINER search paths, ownership and privilege boundaries for every callable RPC.
- Test employee access to products, sale history, inventory movements and analytics with each relevant permission combination.
- Verify business/workspace IDs and actor IDs are always derived or validated server-side.
- Review the shared Supabase Auth/project boundary and keep unrelated Rental Property Management data and triggers untouched.

### 4. Financial and inventory integrity

**Additional concrete gaps identified in the current migrations**
- Phase 1 grants authenticated users direct `INSERT` on `biztrack.inventory_movements`; the RLS insert policy permits owners or members with `inventory.manage` to insert movement rows with caller-selected movement types and quantities. This bypasses a single validated inventory-movement command boundary and needs tightening.
- Phase 2 implements product-sale posting but does not add a dedicated product-sale reversal RPC. The Phase 1 `reverse_entry` function reverses legacy quick entries, not product sales. A product sale can be marked voided only through an authorised path that is not currently implemented in Phase 2, and stock restoration must be atomic and auditable.
- Phase 2 analytics excludes sales with status `voided`, but there is no product-sale reversal workflow yet to drive that status and restore inventory consistently.
- The Phase 2 contract test verifies a single-product sale and a simple oversell rejection, but does not exercise multi-product rollback or truly concurrent sessions.

**Observed**
- Phase 2 stores a unit cost snapshot on sale items.
- Product sale posting is implemented as a database RPC and tests server-derived revenue/profit, stock deduction, replay and oversell rejection.

**Gaps to close**
- Verify immutable selling-price and cost snapshots after catalogue edits.
- Test concurrent transactions attempting to consume the same remaining stock.
- Test multi-product atomicity: a failed line must not leave partial sale or inventory changes.
- Verify reversal semantics, duplicate reversal protection and correct stock restoration.
- Reconcile stock balances from the movement ledger and analytics from posted, non-reversed sale lines.
- Verify money precision and rounding rules for KES and other supported currencies.

### 5. Analytics and dates

**Gaps to close**
- Verify daily, weekly, monthly and custom-range totals against known fixtures.
- Verify workspace timezone boundaries, including midnight and daylight-saving zones where supported.
- Verify reversed sales, employee attribution and permission restrictions in aggregate queries.
- Verify empty ranges, invalid ranges and large date ranges.

### 6. Frontend and user experience

**Observed**
- The application is a Vite/React PWA with a manifest and service worker.
- The production build is the only frontend quality command currently declared in `package.json`.

**Gaps to close**
- Add unit and browser end-to-end test infrastructure.
- Exercise narrow Android viewport layouts, touch interactions, keyboard accessibility and readable validation states.
- Verify offline app-shell behaviour separately from offline transaction persistence.
- Verify that pending, synced, rejected and conflicted transactions are clearly distinguished.

### 7. Deployment and operations

**Gaps to close**
- Confirm Vercel preview and production environment variables and ensure only publishable Supabase credentials reach the browser.
- Establish a migration review and backup/restore rehearsal.
- Verify deployment and runtime logs, error reporting and privacy-conscious audit events.
- Confirm that production migration application is a separately approved operation.
- No production database changes or production deployment are part of this baseline audit.

## Phase 3 priority order

1. **P0 — Security baseline:** enumerate all tables, policies, grants and RPCs; close tenant-isolation and privilege gaps.
2. **P0 — Transaction correctness:** employee-authorized sale flows, atomic multi-line sales, concurrent stock and reversal tests.
3. **P0 — Offline identity safety:** per-user queue ownership, account-switch handling, durable conflict states and retry tests.
4. **P1 — Analytics reconciliation:** timezone and reversal-aware totals.
5. **P1 — Automated quality:** lockfile, unit tests, browser E2E, accessibility and regression pipeline.
6. **P1 — Operations:** deployment configuration, backups, restore rehearsal, monitoring and release runbook.

## Release gates

Phase 3 is not complete until:
- All critical RLS and RPC privilege tests pass for owners, authorized employees, restricted employees, suspended employees and unrelated users.
- Concurrent stock tests prove no overselling and no partial multi-line transactions.
- Reversal and historical snapshot tests pass.
- Offline tests prove durable local persistence, correct actor attribution, idempotent retry and explicit conflict handling across sign-out/account changes.
- Analytics reconcile exactly to authoritative transactions for workspace-local date ranges.
- Unit, database, browser E2E, build and security checks pass in CI.
- A backup restoration and migration recovery procedure is demonstrated.
- Production deployment and migration are separately reviewed and explicitly approved.

## Safety boundary

Do not apply migrations to the shared Supabase project, alter global Auth triggers, touch Rental Property Management tables, or deploy to production as part of this work. Use isolated local/test infrastructure until the release gates, backup/regression review and explicit production approval are complete.
