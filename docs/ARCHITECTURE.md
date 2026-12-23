# BizTrack Technical Architecture

**Status:** Proposed design; implementation pending.

## System shape
Use a modular monolith, not microservices. The client is a React/TypeScript PWA with a local IndexedDB database and an outbox. Supabase provides Auth, PostgreSQL/RLS, Edge Functions and private Storage. Vercel hosts the frontend.

```text
PWA (React + TypeScript + Vite)
  ├─ feature modules
  ├─ IndexedDB (Dexie)
  ├─ local validation/cache
  └─ outbox + sync coordinator
           │ authenticated HTTPS
           ▼
Supabase Auth / PostgreSQL + RLS / Edge Functions / Storage
           │
           ▼
Vercel-hosted web application
```

## Proposed stack
- UI: React + TypeScript
- Build: Vite
- Styling: Tailwind CSS; accessible component primitives
- PWA: Web App Manifest + service worker
- Local persistence: IndexedDB via Dexie
- Client state: Zustand or equivalent
- Forms: React Hook Form + Zod
- Backend: Supabase Auth, PostgreSQL, Edge Functions, Storage
- Hosting: Vercel
- Tests: Vitest, Playwright, database and RLS integration tests

Pin dependencies and commit lockfiles.

## Feature boundaries
Authentication; workspaces; employees/invitations; sales; payments/receivables; expenses; optional inventory; customers/suppliers; form builder/submissions; reports/exports; audit; offline database/sync.

## Trust and security
The browser is untrusted. UI visibility is not authorization. Use the Supabase publishable key in the browser only with correctly configured grants and RLS. Secret/service-role keys are server-only and must never be bundled. Exposed business tables require explicit grants and RLS. Privileged operations (workspace creation, invitation acceptance, permission changes, financial corrections, sensitive exports) use server-side authorization and transactional functions. Validate all client payloads on the server. Private files require authorization or short-lived signed URLs.

Never trust client-supplied business_id, created_by, role, amount or timestamps without verification.

## Tenant isolation
- `businesses.owner_id` identifies owner.
- `memberships` stores employees and their workspace role/status.
- Every tenant-owned row has `business_id`.
- RLS derives access from auth identity, owner identity, membership and permissions.
- Enforce one active employee membership with a partial unique index.
- Use composite foreign keys to prevent cross-business references.
- Do not trust stale local permission caches or client role claims.

## Consistency
Use database transactions for multi-row financial operations; NUMERIC for money; TIMESTAMPTZ and workspace timezone; client-generated UUIDs for offline records; audited reversals/adjustments; immutable form versions; revision checks for mutable catalogue/configuration data.

## Storage
Private buckets only. Store metadata and business ownership in PostgreSQL. File paths are not authorization. Enforce size/type limits, ownership checks and signed access.

## Operations
Use privacy-conscious structured logs for auth, invitations, mutation outcomes, sync failures, permission denials, storage and exports. Never log passwords, tokens or unnecessary personal data.

Define and test database and attachment backup/restore before launch. Maintain separate development, staging and production environments where practical. Apply schema changes through reviewed migrations. Require build, unit, integration, RLS and end-to-end tests before production.
