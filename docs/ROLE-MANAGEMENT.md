# BizTrack Owner Roles & Permissions

## Identity boundaries

- **Owner** is the business authority for one workspace. The workspace creator is its Owner. Owner authority is derived from `businesses.owner_id`, not an assignable role.
- **Employee** is a workspace membership. Employees can hold multiple workspace roles.
- **Developer** is a separate technical identity and is not a workspace role. Developer status does not grant business transaction, cost, profit, or employee-management access.

## Standard role templates

Every new workspace receives five employee templates:

1. Sales Attendant
2. Supervisor
3. Manager
4. Inventory Manager
5. Accountant

The Owner is the sixth protected authority. Standard templates can be customized by the Owner but cannot be renamed or archived. Custom roles start with no permissions and can be renamed or archived after employees and pending invitations are reassigned.

## Permission calculation

For an active employee in an active workspace:

1. Permissions from all assigned roles are combined.
2. An explicit member permission override takes precedence over the role result.
3. An explicit denial wins over any role grant.
4. Clearing an override restores inherited role permissions.
5. The Owner retains full workspace authority and cannot be demoted through employee role assignment.

Roles and memberships are scoped to the same business. Database functions validate the workspace, role and membership on every write.

## Owner controls

The Settings > Roles & Permissions console provides:

- Role templates and custom role creation.
- Permission editing by operational category.
- Multi-role assignment per employee.
- Individual Allow / Deny / Inherit overrides.
- Access-change audit history with actor, action, target and before/after metadata.

All writes use owner-checked database RPCs. The browser does not write directly to role, role-permission or member-role tables.

## Security and release notes

- `member_roles` stores multiple role assignments while retaining `memberships.role_id` as a compatibility/primary-role reference for existing invitation flows.
- The authorization helper combines `member_roles` and legacy primary-role data. Archived roles do not grant permissions.
- Product creation, stock receiving/adjustment, sale reversal and financial cost/profit visibility use server-side permission checks.
- Audit events are stored in `biztrack.audit_logs`.
- This work is validated only in isolated CI. Do not apply these migrations to the shared Supabase project or deploy production changes without backup, regression review and explicit approval.
