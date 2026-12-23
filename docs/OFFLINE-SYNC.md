# BizTrack Offline and Synchronization Protocol

**Status:** Design; not implemented or verified.

## Local stores
Use IndexedDB (Dexie) for cached workspace and permitted membership metadata, published form versions, permitted customers/products, local records, pending outbox mutations, sync cursors, conflicts and failures.

## Local mutation
1. Validate input locally.
2. Generate stable UUID record ID and unique mutation ID.
3. Commit record and outbox item in one IndexedDB transaction.
4. Acknowledge local save only after durable commit.
5. Display pending status until server acknowledgement.

Mutation envelope: mutation_id, record_id, entity_type, operation, business_id, payload, client_created_at and optional base_revision. Treat every client field as untrusted.

## Server mutation
Authenticate user; resolve workspace and membership from database; verify active status and current permission; verify module enabled; validate payload and tenant-bound references; validate timestamps and money; check sync receipt keyed by (business_id, mutation_id); if present return original receipt; otherwise commit mutation and receipt in one database transaction; return canonical record and revision.

## Retry and triggers
Use bounded exponential backoff with jitter. Retry network/timeouts/transient errors. Surface permanent validation and permission errors for resolution; do not discard them. Trigger sync on app startup, foreground, online event, successful auth refresh, manual request and modest periodic checks while app is active.

Background Sync is not uniformly supported. Do not rely on it as the only trigger. Service workers cache the application shell/static assets, not privileged financial data.

## Conflict rules
- New sales, payments, expenses and submissions: append-only idempotent create.
- Financial corrections: reversal/adjustment referencing original.
- Form definitions: immutable published versions.
- Products/settings: revision-based optimistic concurrency.
- Conflicting mutable edits: preserve local and server versions and require resolution; never silently last-write-wins important data.

## Multiple devices
Disconnected devices cannot see each other's new records. Once a device syncs, server-authorized updates become available to other devices on refresh or notification. Never claim instant cross-device sharing while offline.

## Device data
Browser storage may be evicted. Request persistent storage where supported, show sync state, warn before logout with pending records, and provide recovery/export options where feasible. Shared-device logout should clear sensitive cached data according to policy. Never cache data the user is not authorized to access.

## Required tests
Offline create/restart/sync; duplicate delivery; network loss during commit/response; expired session; employee suspension/removal before sync; form version changed while offline; conflicting product edits; storage quota failure; logout with pending records.
