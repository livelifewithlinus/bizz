# BizTrack

**Your business. Every record. One system.**

BizTrack is an always-free, mobile-first, offline-first business tracker for businesses of any kind.

## Approved product requirements
- Public account registration; invitations are required to join an existing business.
- Owners can create and manage multiple independent workspaces.
- An employee belongs to one business only.
- Owners invite employees and control their permissions.
- Quick-entry sales and activity forms; owners can also create custom forms.
- Employees see their own entries; owners see every record in their workspace.
- Inventory is optional and enabled per workspace.
- Automatic reports and custom date ranges.
- Offline records are saved locally and automatically synchronized when connectivity returns.
- The product is always free.

## Current implementation status
The existing MVP provides a responsive dashboard, quick entry, search/filter, CSV export, configurable currency/workspace label, optional inventory switch, PWA shell and browser-local persistence.

**Important:** The current MVP is single-device and local-only. It does not yet provide authentication, cloud workspaces, employee invitations/permissions, shared records, or automatic offline-to-cloud synchronization. Browser storage is not a secure backup. Do not rely on this version as the sole source of important financial records.

## Documentation
- [Product requirements](docs/PRODUCT-REQUIREMENTS.md)
- [Technical architecture](docs/ARCHITECTURE.md)
- [Database specification](docs/DATABASE.md)
- [Offline synchronization](docs/OFFLINE-SYNC.md)
- [Secure Supabase integration and release gates](docs/SECURE-SUPABASE-INTEGRATION.md)
- [Implementation roadmap](docs/ROADMAP.md)

## Proposed production stack
React, TypeScript, Vite, Tailwind CSS, PWA service worker, IndexedDB/Dexie, Supabase Auth, PostgreSQL with RLS, Supabase Edge Functions and Storage, and Vercel.

## Engineering invariants
1. Enforce tenant isolation in PostgreSQL RLS and server-side authorization, not only in the UI.
2. Use fixed-precision decimals for money.
3. Preserve financial history; use audited reversals/adjustments instead of silent deletion.
4. Make offline mutations durable and idempotently synchronized.
5. Version published custom forms and preserve the version used by each submission.
6. Never expose Supabase secret/service-role keys in browser code.
7. Verify security, backups and offline behavior with tests before claiming production readiness.


## Phase 1 implementation status
A first version-controlled Supabase migration, local Supabase configuration, environment template, database smoke test and setup guide have been added. This is **partial implementation**, not a verified production database foundation. Invitation lifecycle, employee permission administration, complete financial reversal/sync workflows, and comprehensive identity-switched RLS tests remain outstanding. The migration has not been applied to a live project or validated against a local PostgreSQL instance. See [Phase 1 setup and limitations](docs/PHASE-1-SETUP.md).
