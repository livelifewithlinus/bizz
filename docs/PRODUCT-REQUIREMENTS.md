# BizTrack Product Requirements

**Status:** Approved baseline; implementation pending.

## Product goal
A simple tracker for any business to record sales and other activity, operate offline, and understand performance through reports.

## Users and tenancy
- Anyone may register an account.
- Only an owner creates a business workspace.
- An existing workspace can be joined only through a valid invitation.
- An owner may own multiple workspaces.
- An employee has one active business membership only.
- Owner identity is stored on the business; employees are represented by memberships.
- Every business-owned record belongs to exactly one workspace.

## Owner capabilities
Create workspaces; configure business name/type/currency/timezone; invite and remove employees; control employee permissions; create/publish custom forms; enable/disable inventory; view all workspace records and reports; export data; manage settings.

## Employee capabilities
Accept an invitation; access their assigned workspace; submit authorized quick entries and assigned forms; view their own records and sync status. Employees cannot grant themselves permissions or administer workspace membership.

## Entry workflows
Quick entry is the only sales-entry workflow. A sale supports products, services, labour, consultations and one-off items without requiring a product catalogue.

Built-in entries:
- Sale: description and amount required; customer, payment method, notes and event time supported.
- Expense: description, amount and category.
- Payment received: amount, source/reference and optional related sale.
- General activity: description and date.
- Inventory receipt/adjustment: only when the module is enabled.

## Custom forms
Owners create forms, add fields, set required/optional rules, assign submitters, publish/deactivate forms and review submissions. Support text, long text, number, currency, date/time, dropdown, choice, multi-choice, checkbox, attachment, signature, location and calculated fields. Published versions are immutable. Every submission references its exact form version. Server validates payloads against that version.

## Financial rules
- Separate sale value, collections and outstanding balances.
- Allow multiple/partial payments.
- Support cash, M-Pesa, bank and configurable methods.
- Support refunds, voids and reversals with audit history.
- Use NUMERIC/DECIMAL, never floating point, for money.
- Record ISO currency code and never aggregate currencies without explicit conversion.
- Distinguish sales, cash collected, receivables, expenses, cost of goods sold, gross profit and estimated net profit.
- Clearly label profit estimates when cost data is incomplete.
- Correct financial records through audited adjustments/reversals, not silent deletion.

## Inventory
Optional workspace module, enabled by owner. When disabled, inventory operations and navigation are unavailable in that workspace. Inventory movements must be traceable and tenant-scoped.

## Visibility and permissions
Default: owner sees all workspace records; employee sees own entries. Owner controls granular permissions. All authorization is enforced server-side and by database RLS. Employees cannot elevate their own access.

Suggested permission keys: `sales.create`, `sales.read_own`, `sales.read_all`, `sales.correct`, `expenses.create`, `expenses.read_own`, `payments.create`, `forms.submit`, `inventory.read`, `inventory.manage`, `reports.read`, `members.manage`, `settings.manage`.

## Reports
Automatic reports and custom date ranges for sales, collections/payment methods, outstanding balances, expenses, employee activity, optional inventory and custom form submissions. Reports use workspace timezone, respect permissions, show refunds/reversals and exclude voided records from ordinary sales totals. Export CSV, Excel and PDF.

## Offline behavior
- Cache the app shell and permitted reference data.
- Create supported records offline.
- Acknowledge a record only after durable local IndexedDB commit.
- Preserve pending records across app restarts, subject to browser storage availability.
- Sync automatically on connectivity restoration where supported; also retry on app launch, foreground and manual request.
- Show pending/syncing/synced/failed/conflict states.
- Use idempotency to prevent duplicate writes.
- Recheck identity and permissions on server when pending changes arrive.
- Never silently discard unsynchronized records.

## Platform and pricing
Mobile-first responsive installable PWA with desktop support. Always free: no subscriptions, paid seats, paywalled core features or paid offline mode. Infrastructure providers may impose costs/limits; hosting sustainability must be planned without changing the free product commitment.

## Acceptance criteria
1. Public registration does not grant access to any existing workspace.
2. Workspace creation is owner-authorized.
3. Joining requires a valid, single-use invitation.
4. Employee cannot hold two active business memberships.
5. Cross-workspace access is denied even when IDs are tampered with.
6. Employee sees own records; owner sees all workspace records.
7. Sale works without product catalogue.
8. Partial payments calculate outstanding balance correctly.
9. Form submission preserves original form version.
10. Offline records survive restart and sync without duplicates.
11. Suspended/unauthorized users cannot upload pending mutations.
12. Reports respect date range, timezone, currency and permissions.
