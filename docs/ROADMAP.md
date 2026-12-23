# BizTrack Implementation Roadmap

**Current status:** Product and engineering specification committed; implementation has not started.

## Phase 0 — Foundation
Create React/TypeScript/Vite project, lockfile, lint/typecheck/test scripts, CI and environment configuration.
**Exit:** reproducible clean build and CI.

## Phase 1 — Database and tenant security — PARTIALLY IMPLEMENTED
A first migration and smoke-test scaffold are committed. Do not mark complete until migration validation, missing privileged workflows, and positive/negative RLS tests pass against an isolated BizTrack database.
Create ordered SQL migrations; implement profiles, businesses, memberships, invitations, roles, permissions, financial, forms, inventory and audit schemas; add tenant-safe constraints/indexes; enable RLS and explicit grants; test owner, employee, unrelated and suspended identities.
**Exit:** cross-tenant and privilege-escalation tests pass.

## Phase 2 — Authentication and workspaces
Public registration, login/recovery/session handling, owner workspace creation, secure invitation lifecycle, one-active-employee-membership enforcement and owner workspace switching.
**Exit:** invitation and membership invariants verified server-side.

## Phase 3 — Quick entry and finance
Sales, payments, expenses, partial payments, balances, reversals, audit history and role-aware views.
**Exit:** calculations and authorization tests pass.

## Phase 4 — Offline engine
PWA shell, IndexedDB, atomic local save/outbox, idempotent mutation endpoint, retry/conflict/recovery UX and multi-device refresh.
**Exit:** offline/restart/retry/duplicate/permission-change tests pass.

## Phase 5 — Custom forms
Builder, field types, draft/publish/version lifecycle, assignments and version-validated offline submissions.
**Exit:** historical submissions remain valid after form changes.

## Phase 6 — Business modules
Customers, suppliers, optional inventory, movements and private attachments.
**Exit:** module isolation and tenant references tested.

## Phase 7 — Reporting
Automatic dashboards, custom date filters, timezone-safe reports and CSV/Excel/PDF exports.
**Exit:** reports reconcile to source records and respect RLS.

## Phase 8 — Production readiness
Accessibility/mobile UX, security and dependency audit, performance/load tests, backup/restore drill, privacy/retention review, monitoring and deployment checklist.
**Exit:** no critical security findings and recovery verified.

Do not mark a phase complete until acceptance tests pass. Do not use fake production data, expose secret keys, or claim offline/sync/security features work before verification.
