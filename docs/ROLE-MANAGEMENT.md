# BizTrack Roles & Permissions (Phase 4)

## Core roles

BizTrack has exactly three core roles, catalogued in `biztrack.core_roles`:

1. **OWNER** — the highest authority inside one business workspace. Derived from `businesses.owner_id`, never stored as an assignable workspace role, and impossible to invite, grant or rename into.
2. **SALESPERSON** — the default employee role. Every workspace owns exactly one protected core Salesperson role (`roles.is_core`). Default permissions: `sales.create`, `sales.read_own`, `products.read`, `inventory.read`, `entries.create`, `entries.read_own`, `forms.submit`, `payments.create`. The Owner may add more permissions to it or grant them to individual employees.
3. **DEVELOPER** — a platform-level technical role, not a workspace employee role. Assignments live in `biztrack_private.platform_role_assignments` and are made only by server-side tooling using the service-role RPCs `biztrack.platform_assign_developer` / `biztrack.platform_revoke_developer`. Developer status alone grants no workspace data.

## Custom employee roles

Only the Owner can manage roles. The Owner can:

- Create custom roles with granular permissions (`create_role`).
- Rename custom roles (`rename_role`); the core Salesperson role cannot be renamed.
- Duplicate any workspace role into a new custom role (`duplicate_role`).
- Archive unassigned custom roles (`archive_role`); roles still assigned to employees or pending invitations must be reassigned first.
- Assign multiple roles to one employee (`assign_member_roles`).
- Override individual employee permissions (`set_member_permission`, `clear_member_permission`).

## Permission rules

1. Permissions from all assigned roles combine.
2. An explicit employee denial overrides every role grant.
3. An explicit employee grant adds a permission independent of roles.
4. Clearing an override restores inherited role permissions.
5. Permission changes take effect on the next request; the server evaluates the current database state, never a cached client claim.
6. Archived roles grant nothing and cannot be assigned or invited to.
7. Suspended employees lose all workspace access immediately; reactivation restores it.
8. Employees can never grant themselves roles, permissions or status changes.
9. Delegated staff managers (`staff.invite`, `staff.suspend`, `staff.manage`) cannot invite an employee into a role broader than their own effective permissions.
10. Owner authority cannot be assigned as an employee role.

## Permission catalogue

`biztrack.permissions.category` groups the granular keys exposed by the role editor:

- **Sales:** `sales.create`, `sales.read_own`, `sales.read_all`, `sales.correct`, `sales.reverse`.
- **Products:** `products.read`, `products.create`, `products.edit`, `products.archive`.
- **Inventory:** `inventory.read`, `inventory.receive`, `inventory.adjust`, `inventory.read_history` (legacy `inventory.manage` retained for compatibility).
- **Expenses:** `expenses.create`, `expenses.read_own`, `expenses.read_all`, `expenses.correct`, `expenses.delete`.
- **Revenue / Costs / Profit:** `reports.revenue.read`, `reports.costs.read`, `reports.profit.read` — kept as separate permissions.
- **Reports:** `reports.read`.
- **Staff:** `staff.invite`, `staff.suspend`, `staff.manage` (legacy `members.manage` retained).
- **Settings:** `settings.manage`.
- **Quick Entry & Forms:** `entries.create`, `entries.read_own`, `entries.read_all`, `entries.correct`, `forms.submit`.

Product cost prices and gross profit stay hidden from employees unless they hold `reports.costs.read` / `reports.profit.read`.

## Developer technical access

- `platform_assign_developer` requires an existing Supabase Auth identity with a confirmed email and a verification note; it writes `biztrack_private.platform_audit_log`.
- An Owner may authorize a verified Developer for one workspace with `grant_developer_access(business_id, developer, 'diagnostics', reason, ttl)`. Grants expire within 7 days and are audited (`developer.access_granted`, `developer.access_used`, `developer.access_revoked`).
- `developer_workspace_diagnostics` returns only non-financial counters for the authorized workspace. Developers have no access to sales, expenses, cost, profit or employee records through it.
- Revoking the platform role (`platform_revoke_developer`) closes all outstanding grants.

## `/staff` interface

The Staff page is owner-only and routes all access management through one roles console with four tabs:

1. **Dashboard** — the roles overview described below.
2. **Roles** — role list, permission editor (grouped from the database catalogue), create, duplicate, rename and archive.
3. **Employee assignments** — the staff roster, invitations and per-employee role assignment and overrides.
4. **Audit history** — the recorded access changes.

The console is the single source of truth for the Staff page: the owner card, member list, invitations, suspend/reactivate/remove, role assignment and overrides all live in the console and share one loaded snapshot, so counts and lists never disagree between sections. All writes go through owner-checked database RPCs; direct table writes are not granted.

## Roles dashboard

The Dashboard tab (`src/RolesDashboard.jsx`, model in `src/lib/rolesDashboard.js`) summarises the workspace's access state from the same snapshot the rest of the console edits:

- **Access overview** — active staff out of total (with suspensions), workspace roles (core + custom), individual overrides (allow/deny counts) and pending invitations (including those expiring within 48 hours). Each tile opens the matching section.
- **Roles at a glance** — one card per role showing its kind (Owner, core, custom), granted permission count, assigned employees and quick actions: open the role in the permission editor, or jump to the employees holding it.
- **Needs attention** — access gaps with a direct link to fix them: suspended employees, custom roles with no permissions, custom roles nobody holds, employees with explicit denials, and invitations expiring within 48 hours.
- **Recent access changes** — the latest role and staff edits with a link to the full audit history.
- **Permission coverage** — a matrix of permission areas against roles. Each cell shows how many permissions in that area a role grants and opens the role editor when selected. The Owner column always shows every permission.

The cloud console mirrors the derived Owner role (`is_owner`, id `core-owner`) so local and cloud modes list the same role set. Duplicating the Owner role in the cloud calls `create_role` with the full permission catalogue because ownership is not a stored role row. Navigating from the dashboard carries context into the other tabs: selecting a role opens it in the Roles tab, and selecting staff actions filters the Employee assignments list (by role, status or overrides) with a clearable filter chip.

### Local-first mode

When the app runs without cloud sync (`VITE_SUPABASE_URL` / `VITE_SUPABASE_PUBLISHABLE_KEY` absent), `/staff` renders the same roles console against a local store (`src/lib/localRoles.js`, persisted in the browser under `biztrack.localRoles.v1`). It mirrors the Phase 4 contract: the Owner / Salesperson / Developer core role catalogue, the full permission catalogue with Salesperson defaults, custom role create/rename/duplicate/archive with reserved-name and in-use guards, a local staff roster with multi-role assignment, suspend/reactivate/remove, per-permission allow/deny overrides and an access audit trail. Owner authority is read-only and always includes every permission.

Local mode has no accounts, so local employees do not sign in and permissions are not server-enforced; the console states this on the page. Role and staff data created locally stays on that device and is not uploaded when a cloud workspace is later connected.

`tests/rolesDashboard.test.js` covers the dashboard model: fresh-workspace coverage counts, role and staff summaries, attention rules, expiring invitations and audit event descriptions.

## Migration and verification notes

- Migration: `supabase/migrations/20261225100000_biztrack_phase4_core_roles_and_permissions.sql`.
- Tests: `supabase/tests/database/phase4_core_roles_permissions.test.sql` (82 pgTAP assertions) plus the phase 1–3 suites.
- The migration is validated against a local PostgreSQL instance only. Do not apply it to the shared Supabase project or deploy to production without backup, review and explicit approval.

## Owner-only password sign-in and passwordless staff invitations

- The Owner signs in with the existing Supabase email-and-password identity. The application no longer offers public account creation.
- Staff use the **Staff login link** screen. It sends a passwordless Supabase email link only to an existing invited account (`shouldCreateUser: false`).
- The login screen exposes **Resend login link** after the first request.
- When the Owner invites a new employee, the invitation record is created first with the selected workspace role and a SHA-256 token hash. Supabase sends the employee a passwordless email link whose redirect carries the one-time BizTrack invitation token.
- The database invitation binds the token to the invited email, workspace and selected role. Acceptance activates the membership and assigns that role; the employee cannot choose or alter it.
- If email delivery fails, the pending invitation is revoked. The invitation remains subject to the existing seven-day expiry and single-use checks.
- Staff who have no active workspace must ask the Owner for a fresh invitation; they cannot create a workspace from the staff login flow.
- Owner identity is shown as **Owner** in `/staff`; employee role names are displayed on each staff record. The **Developer** remains a platform-level core role and is not assignable as a workspace employee role.
- Supabase Auth email delivery and redirect allowlists must be configured for the deployed BizTrack origin. The application does not contain SMTP credentials or service-role keys.

## Tap-to-sell counter and payment recording

- Employees are directed to the **Sales Counter** as their only workspace screen.
- Products are presented as large touch targets. Tapping a product opens a quantity prompt; multiple products can be added to one customer transaction.
- The salesperson selects **M-Pesa** or **Cash** before submitting.
- Payment method is saved with the sale through the `post_product_sale_with_payment` RPC. The RPC wraps the existing stock-locked and idempotent sale-posting function in the same database transaction.
- Replaying a sale mutation with a different payment method is rejected.
- Payment methods are held in `biztrack.sale_payment_methods` so legacy sales remain intact. Older sales without a recorded method appear as unclassified in Owner payment reports.
- Owner payment analytics separates M-Pesa and cash collections. Selecting M-Pesa records the salesperson's declaration only; it does not verify a Safaricom payment or replace Daraja integration/reconciliation.
- Offline sales retain their payment method in the local outbox and use the same server RPC when synchronized.


- The Owner's payment accountability view is not a percentage dashboard. Selecting **M-Pesa** or **Cash** opens the individual sales recorded under that method for the selected date range, including timestamp, sale reference, product quantities and amount. The displayed total is the sum of those recorded sales, for manual comparison against the real M-Pesa account or cash on hand.
- No M-Pesa API, Daraja integration, STK push, automated payment collection, transaction verification or bank reconciliation is part of this workflow. The salesperson manually selects the method after receiving payment; BizTrack records that declaration only.

## Role-aware sign-in and workspace screens

- Each signed-in account resolves its own workspace access through `biztrack.my_workspace_access(p_business)` (migration `20261226100000_biztrack_my_workspace_access.sql`). The function returns the Owner flag, membership status, assigned role names and the combined effective permission keys (role grants plus individual allow/deny overrides). It only ever describes the calling account; it is executable by `authenticated` only.
- Invited members sign in with the passwordless email link sent by the Owner's invitation. The invitation binds their email, workspace and role; on first sign-in the membership is activated with that role and the workspace opens with the screens that role allows.
- The sidebar, mobile navigation and landing screen are derived from those effective permissions instead of a fixed employee layout:
  - **Inventory / Sales Counter** — sales, product and inventory permissions. Employees with any sales permission see it labelled **Sales Counter**.
  - **Entries** — entry and expense read/create permissions.
  - **Forms** — `forms.submit`.
  - **Reports** — `reports.read` or any of `reports.revenue.read`, `reports.costs.read`, `reports.profit.read`. Each revenue, cost and profit figure is shown only when its own permission is held.
  - **Overview** — `entries.read_all`.
  - **Staff** — `staff.invite`, `staff.suspend`, `staff.manage` or `members.manage`.
- The Sales Counter adapts to the role: recording sales requires `sales.create`, the product catalogue form requires `products.create`, product costs and pending profit estimates require `reports.costs.read`, reversing a sale requires `sales.reverse`, and sales history/analytics respect `sales.read_own`, `sales.read_all` and the report permissions. The database RPCs remain the enforcement point; the UI only reflects them.
- The profile card shows the member's assigned role names (for example `Cashier` or `Accountant + Stock Clerk`) rather than a generic employee label.
- A suspended member sees an access-suspended screen and cannot enter the workspace. Reactivating the membership restores their role-based screens.
- Delegated staff managers (roles holding `staff.invite` or `staff.suspend`/`staff.manage`) can open Staff to invite eligible roles and suspend/reactivate members. Role creation, permission editing, role assignment and individual permission overrides remain Owner-only, and the SQL/RPC rules still cap invitations to roles no broader than the manager's own access.
- Access is resolved from the database on each page load and workspace switch, so role and permission changes made by the Owner apply the next time the member's app loads. The database continues to evaluate every request against the current membership state.

## Product pictures, workspace details and the Developer System Studio

Migration: `supabase/migrations/20261228120000_biztrack_product_images_and_system_studio.sql`.

### Product pictures and catalogue editing (Owner / catalogue managers)

- `biztrack.products.image_url` stores an optional https picture link. `pos_list_products` returns it and the POS card prefers the uploaded picture over the category artwork.
- Pictures are uploaded to the public `product-images` Storage bucket under `<business_id>/<product_id>-<timestamp>.<ext>` (JPG, PNG or WebP, 2 MB maximum).
- Storage policies call `biztrack_private.can_manage_catalogue_path()`: only the workspace Owner or an account holding `products.edit` / `inventory.manage` can create, replace or delete files inside that workspace's folder. Salespeople and Developers are rejected by row-level security.
- `biztrack.pos_save_product` updates name, SKU, unit, category, selling price, picture and availability in one audited RPC. It re-checks the same permissions on the server. When a picture is replaced, the app removes the previous upload.
- The POS Catalogue drawer exposes the picture uploader and the product fields to anyone who can manage the catalogue.

### Owner workspace settings

- Owners (or roles holding `settings.manage`) can edit the workspace name and display currency from Settings via `biztrack.update_workspace_details`. The RPC validates the name length and a currency allowlist and records `workspace.details_updated` in the audit log.

### Developer System Studio

- A signed-in account with an active platform DEVELOPER assignment (`my_platform_role`) lands in **System Studio** when it has no workspace membership.
- **Appearance**: app name, POS tagline, POS footer note and the nine palette colours (`primary`, `primary_strong`, `sidebar`, `accent`, `canvas`, `surface`, `ink`, `muted`, `line`). Colours are previewed live as CSS custom properties (`--bt-*`) used by the app shell and the POS palette.
- **Features**: Point of Sale and M-Pesa payment switches. Turning POS off blocks the till and hides its entry points; turning M-Pesa off leaves Cash only at checkout.
- **Workspaces**: lists non-financial workspace details (name, currency, status, active member count) and lets the Developer correct the name or currency.
- Appearance is stored in `biztrack.system_settings` (key `appearance`) and read through `get_system_settings()`, which is safe for signed-out screens so the sign-in page can use the configured brand. Writing requires `biztrack.developer_save_system_settings(jsonb)`, which enforces the DEVELOPER role, validates every field (strict `#RRGGBB`, length limits, boolean switches) and writes `biztrack_private.platform_audit_log`.
- `developer_list_workspaces()` and `developer_update_workspace()` are DEVELOPER-only and never return financial data. Developer status still grants no workspace sales, expense, cost or employee access.

### Sign-in

- The password sign-in form serves Owner, Developer and Salesperson accounts. Staff login links remain available as a secondary option.
- Platform accounts are created through the Supabase Admin API with confirmed email addresses; workspace roles are assigned by database rows (`memberships` + `member_roles`) and developer status by `biztrack.platform_assign_developer`.
