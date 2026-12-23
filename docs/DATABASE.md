# BizTrack PostgreSQL Database Specification

**Status:** Logical schema; executable migrations and RLS policies are not yet implemented.

## Conventions
UUID primary keys; TIMESTAMPTZ timestamps; NUMERIC(19,4) for monetary values; ISO currency codes; tenant-owned rows include non-null business_id; foreign keys, checks and indexes enforce invariants. Use composite foreign keys for tenant-bound references. Financial records are voided/reversed, not silently deleted.

## Identity and tenancy

### profiles
- id UUID PK, references auth.users(id) ON DELETE CASCADE
- full_name TEXT; phone TEXT nullable; avatar_path TEXT nullable
- created_at, updated_at TIMESTAMPTZ

### businesses
- id UUID PK
- owner_id UUID NOT NULL REFERENCES profiles(id)
- name TEXT NOT NULL; business_type TEXT nullable
- currency_code CHAR(3) NOT NULL DEFAULT 'KES'
- timezone TEXT NOT NULL DEFAULT 'Africa/Nairobi'
- status TEXT CHECK active/suspended/archived
- created_at, updated_at

### memberships
- id UUID PK
- business_id UUID NOT NULL REFERENCES businesses(id)
- user_id UUID NOT NULL REFERENCES profiles(id)
- role_id UUID nullable
- status TEXT CHECK active/suspended/removed
- joined_at, created_at, updated_at
- UNIQUE(business_id,user_id)

Enforce one active employee workspace membership:
```sql
CREATE UNIQUE INDEX memberships_one_active_business_per_employee
ON public.memberships(user_id)
WHERE status = 'active';
```
Owners are represented by businesses.owner_id, not employee membership rows. If contractors/multiple memberships are ever introduced, revisit this invariant deliberately.

### invitations
- id UUID PK; business_id UUID NOT NULL
- email CITEXT NOT NULL; role_id UUID nullable
- token_hash TEXT NOT NULL UNIQUE
- status pending/accepted/revoked/expired
- expires_at TIMESTAMPTZ NOT NULL
- invited_by UUID NOT NULL; accepted_by UUID nullable; accepted_at nullable
- created_at, updated_at

Acceptance is a server-side atomic transaction: verify token hash, pending status, expiry, verified matching email and membership eligibility; create membership; mark invitation accepted. Store only a token hash.

## Roles and permissions
- permissions: id UUID PK; permission_key TEXT UNIQUE NOT NULL; description TEXT NOT NULL.
- roles: id UUID PK; business_id UUID nullable for system templates; name TEXT NOT NULL; is_system BOOLEAN DEFAULT false.
- role_permissions: role_id FK; permission_id FK; composite primary key.
- member_permissions: membership_id FK; permission_id FK; granted BOOLEAN NOT NULL; composite primary key.

Owner authority derives from businesses.owner_id. Employees cannot modify their own grants. Permission helpers must avoid recursive RLS evaluation.

Suggested permission keys: sales.create, sales.read_own, sales.read_all, sales.correct, expenses.create, expenses.read_own, payments.create, forms.submit, inventory.read, inventory.manage, reports.read, members.manage, settings.manage.

## Sales and finance

### customers
id UUID PK; business_id UUID NOT NULL; name TEXT NOT NULL; phone/email/notes nullable; timestamps; UNIQUE(business_id,id).

### sales
id UUID PK; business_id UUID NOT NULL; created_by UUID NOT NULL; customer_id UUID nullable; description TEXT NOT NULL; currency_code CHAR(3) NOT NULL; subtotal, discount_amount, tax_amount, total_amount NUMERIC(19,4) with nonnegative checks; status open/partially_paid/paid/voided; occurred_at TIMESTAMPTZ NOT NULL; client_record_id UUID NOT NULL; timestamps; UNIQUE(business_id,client_record_id). Composite FK (business_id,customer_id) -> customers(business_id,id).

### sale_items
id UUID PK; business_id UUID NOT NULL; sale_id UUID NOT NULL; product_id UUID nullable; description TEXT NOT NULL; quantity NUMERIC(19,4) > 0; unit_price and line_total NUMERIC(19,4) >= 0. Composite FK (business_id,sale_id) -> sales(business_id,id).

### payments
id UUID PK; business_id UUID NOT NULL; sale_id UUID nullable; created_by UUID NOT NULL; amount NUMERIC(19,4) > 0; currency_code CHAR(3) NOT NULL; method TEXT NOT NULL; reference nullable; received_at TIMESTAMPTZ NOT NULL; status posted/reversed; client_record_id UUID NOT NULL; timestamps; UNIQUE(business_id,client_record_id). Composite FK to sales when linked.

### expenses
id UUID PK; business_id UUID NOT NULL; created_by UUID NOT NULL; category_id UUID nullable; description TEXT NOT NULL; amount NUMERIC(19,4) > 0; currency_code CHAR(3) NOT NULL; occurred_at TIMESTAMPTZ NOT NULL; status posted/voided; client_record_id UUID NOT NULL; timestamps; UNIQUE(business_id,client_record_id).

### expense_categories
id UUID PK; business_id UUID NOT NULL; name TEXT NOT NULL; is_active BOOLEAN DEFAULT true; UNIQUE(business_id,name).

### refunds / adjustments
Dedicated immutable records reference original sale/payment/expense and include business_id, amount, reason, actor, occurred_at and unique client mutation ID. Validate cumulative reversals transactionally; never reverse more than the original amount.

### receivables
Prefer a derived balance from posted sales, payments and adjustments. If cached, maintain atomically and reconcile periodically. Never accept client-side balance writes.

## Optional inventory
- module_settings: id UUID PK; business_id UUID NOT NULL; module_key TEXT NOT NULL; enabled BOOLEAN NOT NULL DEFAULT false; UNIQUE(business_id,module_key).
- products: id UUID PK; business_id UUID NOT NULL; name TEXT NOT NULL; sku nullable; unit TEXT NOT NULL; selling_price/cost_price NUMERIC(19,4) nullable; is_active BOOLEAN DEFAULT true; UNIQUE(business_id,id); partial UNIQUE(business_id,sku) WHERE sku IS NOT NULL.
- inventory_movements: id UUID PK; business_id UUID NOT NULL; product_id UUID NOT NULL; created_by UUID NOT NULL; movement_type received/sold/adjustment/damaged/returned; quantity NUMERIC(19,4) NOT NULL; occurred_at TIMESTAMPTZ; reference and notes nullable; client_record_id UUID unique within business. Use append-only movements; derive or transactionally maintain stock balance. Check module enabled on server.

## Custom forms
- form_definitions: id UUID PK; business_id UUID NOT NULL; name TEXT NOT NULL; description nullable; status draft/published/archived; created_by UUID NOT NULL; timestamps.
- form_versions: id UUID PK; form_id UUID NOT NULL; version_number INTEGER NOT NULL; schema_json JSONB NOT NULL; published_at nullable; UNIQUE(form_id,version_number). Published versions immutable.
- form_submissions: id UUID PK; business_id UUID NOT NULL; form_id UUID NOT NULL; form_version_id UUID NOT NULL; created_by UUID NOT NULL; payload JSONB NOT NULL; client_record_id UUID NOT NULL; submitted_at TIMESTAMPTZ; UNIQUE(business_id,client_record_id). Server validates payload against referenced published version.
- form_assignments: id UUID PK; form_id UUID NOT NULL; membership_id UUID NOT NULL; can_submit BOOLEAN NOT NULL DEFAULT true; UNIQUE(form_id,membership_id).

## Audit, sync and support
- audit_logs: id UUID PK; business_id UUID NOT NULL; actor_id UUID nullable; action TEXT NOT NULL; entity_type TEXT NOT NULL; entity_id UUID nullable; metadata JSONB; created_at TIMESTAMPTZ. No client update/delete.
- sync_receipts: business_id UUID NOT NULL; mutation_id UUID NOT NULL; actor_id UUID NOT NULL; result JSONB; processed_at TIMESTAMPTZ; PRIMARY KEY(business_id,mutation_id). Server writes receipt in same transaction as mutation.
- record_revisions: id UUID PK; business_id UUID NOT NULL; entity_type TEXT NOT NULL; entity_id UUID NOT NULL; revision INTEGER NOT NULL; changed_by UUID NOT NULL; snapshot/metadata JSONB; created_at; unique entity/revision.
- notifications: id UUID PK; business_id UUID NOT NULL; recipient_id UUID NOT NULL; title/body TEXT NOT NULL; read_at nullable; created_at.
- attachments: id UUID PK; business_id UUID NOT NULL; uploaded_by UUID NOT NULL; record_type TEXT NOT NULL; record_id UUID NOT NULL; storage_path TEXT NOT NULL UNIQUE; content_type TEXT; byte_size BIGINT; created_at.
- daily_summaries: business_id UUID NOT NULL; summary_date DATE NOT NULL; currency_code CHAR(3) NOT NULL; totals_json JSONB NOT NULL; refreshed_at TIMESTAMPTZ; composite primary key (business_id,summary_date,currency_code). Derived cache, never source of truth.

## Indexes
At minimum: memberships(user_id,status), memberships(business_id,status), businesses(owner_id), invitations(business_id,status,expires_at), sales(business_id,occurred_at DESC), sales(business_id,created_by,occurred_at DESC), payments(business_id,received_at DESC), expenses(business_id,occurred_at DESC,created_by), form_submissions(business_id,form_id,submitted_at DESC), inventory_movements(business_id,product_id,occurred_at DESC), audit_logs(business_id,created_at DESC), and sync_receipts primary key (business_id,mutation_id).

## RLS and grants
Enable RLS on every exposed tenant table. Create explicit table grants and policies. Owner can read all rows for their business; employees read own records by default; writes require specific permission. Membership/invitation/role changes are privileged server operations. Use safe SECURITY DEFINER helpers with fixed search_path and minimal grants only where necessary. Never rely on client-supplied business_id or role. Storage policies must verify workspace membership and record access. Test allowed and denied paths using owner, employee and unrelated-user identities.
