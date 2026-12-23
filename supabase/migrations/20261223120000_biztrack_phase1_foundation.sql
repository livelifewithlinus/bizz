-- BizTrack Phase 1: tenant-safe database foundation.
-- Apply only to the BizTrack Supabase project after reviewing its migration history.
begin;

create schema if not exists biztrack;
create schema if not exists biztrack_private;
revoke all on schema biztrack_private from public, anon, authenticated;
grant usage on schema biztrack to authenticated;
grant usage on schema biztrack_private to authenticated;

create or replace function biztrack.set_updated_at()
returns trigger language plpgsql set search_path = pg_catalog
as $$ begin new.updated_at = now(); return new; end $$;

create table biztrack.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text,
  phone text,
  avatar_path text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table biztrack.businesses (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references biztrack.profiles(id) on delete restrict,
  name text not null check (length(trim(name)) between 1 and 120),
  business_type text,
  currency_code text not null default 'KES' check (currency_code ~ '^[A-Z]{3}$'),
  timezone text not null default 'Africa/Nairobi',
  status text not null default 'active' check (status in ('active','suspended','archived')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, owner_id)
);
create index businesses_owner_idx on biztrack.businesses(owner_id);

create table biztrack.permissions (
  id uuid primary key default gen_random_uuid(),
  permission_key text not null unique,
  description text not null
);
insert into biztrack.permissions(permission_key,description) values
 ('sales.create','Create sales'),('sales.read_own','Read own sales'),('sales.read_all','Read all sales'),('sales.correct','Correct sales'),
 ('expenses.create','Create expenses'),('expenses.read_own','Read own expenses'),('expenses.read_all','Read all expenses'),
 ('payments.create','Create payments'),('forms.submit','Submit assigned forms'),
 ('inventory.read','Read inventory'),('inventory.manage','Manage inventory'),
 ('entries.create','Create quick entries'),('entries.read_own','Read own quick entries'),('entries.read_all','Read all quick entries'),('entries.correct','Correct quick entries'),
 ('reports.read','Read reports'),('members.manage','Manage employees and invitations'),('settings.manage','Manage workspace settings')
on conflict(permission_key) do nothing;

create table biztrack.roles (
 id uuid primary key default gen_random_uuid(),
 business_id uuid references biztrack.businesses(id) on delete cascade,
 name text not null,
 is_system boolean not null default false,
 created_at timestamptz not null default now(),
 unique (business_id,id),
 check ((is_system and business_id is null) or (not is_system and business_id is not null))
);
create unique index roles_system_name_uq on biztrack.roles(name) where is_system;
create unique index roles_business_name_uq on biztrack.roles(business_id,lower(name)) where not is_system;
insert into biztrack.roles(name,is_system) values ('Employee',true) on conflict do nothing;

create table biztrack.role_permissions (
 role_id uuid not null references biztrack.roles(id) on delete cascade,
 permission_id uuid not null references biztrack.permissions(id) on delete cascade,
 primary key(role_id,permission_id)
);

create table biztrack.memberships (
 id uuid primary key default gen_random_uuid(),
 business_id uuid not null references biztrack.businesses(id) on delete cascade,
 user_id uuid not null references biztrack.profiles(id) on delete cascade,
 role_id uuid not null references biztrack.roles(id) on delete restrict,
 status text not null default 'active' check(status in ('active','suspended','removed')),
 joined_at timestamptz not null default now(),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(business_id,user_id),
 unique(business_id,id),
 foreign key(business_id,role_id) references biztrack.roles(business_id,id)
);
-- System roles have NULL business_id, so role assignment uses a trigger to validate either a
-- system role or a role belonging to the same business.
alter table biztrack.memberships drop constraint memberships_business_id_role_id_fkey;
create unique index memberships_one_active_business_per_employee
 on biztrack.memberships(user_id) where status='active';
create index memberships_business_status_idx on biztrack.memberships(business_id,status);
create index memberships_user_status_idx on biztrack.memberships(user_id,status);

create table biztrack.member_permissions (
 membership_id uuid not null references biztrack.memberships(id) on delete cascade,
 permission_id uuid not null references biztrack.permissions(id) on delete cascade,
 granted boolean not null,
 granted_by uuid not null references biztrack.profiles(id) on delete restrict,
 created_at timestamptz not null default now(),
 primary key(membership_id,permission_id)
);

create or replace function biztrack_private.is_owner(p_business uuid)
returns boolean language sql stable security definer
set search_path = pg_catalog, biztrack, auth
as $$ select exists(select 1 from biztrack.businesses b where b.id=p_business and b.owner_id=(select auth.uid()) and b.status='active') $$;

create or replace function biztrack_private.active_member(p_business uuid)
returns boolean language sql stable security definer
set search_path = pg_catalog, biztrack, auth
as $$ select exists(select 1 from biztrack.memberships m join biztrack.businesses b on b.id=m.business_id where m.business_id=p_business and m.user_id=(select auth.uid()) and m.status='active' and b.status='active') $$;

create or replace function biztrack_private.can(p_business uuid,p_key text)
returns boolean language sql stable security definer set search_path=pg_catalog,biztrack,auth
as $$
 select biztrack_private.is_owner(p_business) or exists(
 select 1 from biztrack.memberships m
 join biztrack.businesses b on b.id=m.business_id and b.status='active'
 join biztrack.permissions p on p.permission_key=p_key
 left join biztrack.role_permissions rp on rp.role_id=m.role_id and rp.permission_id=p.id
 left join biztrack.member_permissions mp on mp.membership_id=m.id and mp.permission_id=p.id
 where m.business_id=p_business and m.user_id=auth.uid() and m.status='active'
 and coalesce(mp.granted,rp.permission_id is not null))
$$;

create table biztrack.invitations (
 id uuid primary key default gen_random_uuid(),
 business_id uuid not null references biztrack.businesses(id) on delete cascade,
 email text not null check(email=lower(trim(email))),
 role_id uuid not null references biztrack.roles(id) on delete restrict,
 token_hash text not null unique,
 status text not null default 'pending' check(status in ('pending','accepted','revoked','expired')),
 expires_at timestamptz not null,
 invited_by uuid not null references biztrack.profiles(id) on delete restrict,
 accepted_by uuid references biztrack.profiles(id) on delete restrict,
 accepted_at timestamptz,
 created_at timestamptz not null default now(),
 unique(business_id,id)
);
create index invitations_business_status_expiry_idx on biztrack.invitations(business_id,status,expires_at);

create table biztrack.customers (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references biztrack.businesses(id) on delete cascade,
 name text not null, phone text, email text, notes text, created_by uuid not null references biztrack.profiles(id),
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 unique(business_id,id)
);

create table biztrack.expense_categories (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references biztrack.businesses(id) on delete cascade,
 name text not null, is_active boolean not null default true, created_at timestamptz not null default now(),
 unique(business_id,id), unique(business_id,name)
);

create table biztrack.sales (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references biztrack.businesses(id) on delete cascade,
 created_by uuid not null references biztrack.profiles(id) on delete restrict,
 customer_id uuid, description text not null, currency_code text not null check(currency_code ~ '^[A-Z]{3}$'),
 subtotal numeric(19,4) not null check(subtotal>=0), discount_amount numeric(19,4) not null default 0 check(discount_amount>=0),
 tax_amount numeric(19,4) not null default 0 check(tax_amount>=0),
 total_amount numeric(19,4) generated always as (subtotal-discount_amount+tax_amount) stored,
 status text not null default 'open' check(status in ('open','partially_paid','paid','voided')),
 occurred_at timestamptz not null default now(), client_record_id uuid not null,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 unique(business_id,id), unique(business_id,client_record_id),
 foreign key(business_id,customer_id) references biztrack.customers(business_id,id) on delete restrict,
 check(discount_amount<=subtotal)
);
create index sales_business_date_idx on biztrack.sales(business_id,occurred_at desc);
create index sales_business_creator_date_idx on biztrack.sales(business_id,created_by,occurred_at desc);

create table biztrack.products (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references biztrack.businesses(id) on delete cascade,
 name text not null, sku text, unit text not null default 'item',
 selling_price numeric(19,4) check(selling_price is null or selling_price>=0),
 cost_price numeric(19,4) check(cost_price is null or cost_price>=0),
 is_active boolean not null default true, created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(), unique(business_id,id)
);
create unique index products_business_sku_uq on biztrack.products(business_id,sku) where sku is not null;

create table biztrack.sale_items (
 id uuid primary key default gen_random_uuid(), business_id uuid not null,
 sale_id uuid not null, product_id uuid, description text not null,
 quantity numeric(19,4) not null check(quantity>0), unit_price numeric(19,4) not null check(unit_price>=0),
 line_total numeric(19,4) generated always as (quantity*unit_price) stored,
 created_at timestamptz not null default now(),
 foreign key(business_id,sale_id) references biztrack.sales(business_id,id) on delete restrict,
 foreign key(business_id,product_id) references biztrack.products(business_id,id) on delete restrict
);
create index sale_items_sale_idx on biztrack.sale_items(business_id,sale_id);

create table biztrack.payments (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references biztrack.businesses(id) on delete cascade,
 sale_id uuid, created_by uuid not null references biztrack.profiles(id) on delete restrict,
 amount numeric(19,4) not null check(amount>0), currency_code text not null check(currency_code ~ '^[A-Z]{3}$'),
 method text not null check(method in ('cash','mpesa','bank','card','other')), reference text,
 status text not null default 'posted' check(status in ('posted','reversed')),
 client_record_id uuid not null, received_at timestamptz not null default now(), created_at timestamptz not null default now(),
 unique(business_id,id), unique(business_id,client_record_id),
 foreign key(business_id,sale_id) references biztrack.sales(business_id,id) on delete restrict
);
create index payments_business_date_idx on biztrack.payments(business_id,received_at desc);

create table biztrack.expenses (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references biztrack.businesses(id) on delete cascade,
 created_by uuid not null references biztrack.profiles(id) on delete restrict, category_id uuid,
 description text not null, amount numeric(19,4) not null check(amount>0), currency_code text not null check(currency_code ~ '^[A-Z]{3}$'),
 occurred_at timestamptz not null default now(), status text not null default 'posted' check(status in ('posted','voided')),
 client_record_id uuid not null, created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 unique(business_id,id), unique(business_id,client_record_id),
 foreign key(business_id,category_id) references biztrack.expense_categories(business_id,id) on delete restrict
);
create index expenses_business_date_idx on biztrack.expenses(business_id,occurred_at desc);
create index expenses_business_creator_date_idx on biztrack.expenses(business_id,created_by,occurred_at desc);

create table biztrack.financial_adjustments (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references biztrack.businesses(id) on delete cascade,
 original_payment_id uuid, original_sale_id uuid, original_expense_id uuid,
 created_by uuid not null references biztrack.profiles(id) on delete restrict,
 amount numeric(19,4) not null check(amount>0), reason text not null,
 client_record_id uuid not null, created_at timestamptz not null default now(),
 unique(business_id,client_record_id),
 foreign key(business_id,original_payment_id) references biztrack.payments(business_id,id) on delete restrict,
 foreign key(business_id,original_sale_id) references biztrack.sales(business_id,id) on delete restrict,
 foreign key(business_id,original_expense_id) references biztrack.expenses(business_id,id) on delete restrict,
 check(num_nonnulls(original_payment_id,original_sale_id,original_expense_id)=1)
);

create table biztrack.module_settings (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references biztrack.businesses(id) on delete cascade,
 module_key text not null, enabled boolean not null default false, updated_by uuid references biztrack.profiles(id),
 updated_at timestamptz not null default now(), unique(business_id,module_key)
);
insert into biztrack.module_settings(business_id,module_key,enabled)
 select id,'inventory',false from biztrack.businesses on conflict do nothing;

create table biztrack.inventory_movements (
 id uuid primary key default gen_random_uuid(), business_id uuid not null, product_id uuid not null,
 created_by uuid not null references biztrack.profiles(id), movement_type text not null check(movement_type in ('received','sold','adjustment','damaged','returned')),
 quantity numeric(19,4) not null check(quantity<>0), occurred_at timestamptz not null default now(),
 reference text, notes text, client_record_id uuid not null, created_at timestamptz not null default now(),
 unique(business_id,client_record_id),
 foreign key(business_id,product_id) references biztrack.products(business_id,id) on delete restrict
);
create index inventory_movements_product_date_idx on biztrack.inventory_movements(business_id,product_id,occurred_at desc);

create table biztrack.form_definitions (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references biztrack.businesses(id) on delete cascade,
 name text not null, description text, status text not null default 'draft' check(status in ('draft','published','archived')),
 created_by uuid not null references biztrack.profiles(id), created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(), unique(business_id,id)
);
create table biztrack.form_versions (
 id uuid primary key default gen_random_uuid(), business_id uuid not null, form_id uuid not null,
 version_number integer not null check(version_number>0), schema_json jsonb not null check(jsonb_typeof(schema_json)='object'),
 published_at timestamptz, created_at timestamptz not null default now(), unique(form_id,version_number), unique(business_id,id),
 foreign key(business_id,form_id) references biztrack.form_definitions(business_id,id) on delete restrict
);
create table biztrack.form_assignments (
 id uuid primary key default gen_random_uuid(), business_id uuid not null, form_id uuid not null,
 membership_id uuid not null, can_submit boolean not null default true,
 unique(form_id,membership_id),
 foreign key(business_id,form_id) references biztrack.form_definitions(business_id,id) on delete cascade,
 foreign key(business_id,membership_id) references biztrack.memberships(business_id,id) on delete cascade
);
create table biztrack.form_submissions (
 id uuid primary key default gen_random_uuid(), business_id uuid not null, form_id uuid not null,
 form_version_id uuid not null, created_by uuid not null references biztrack.profiles(id), payload jsonb not null check(jsonb_typeof(payload)='object'),
 client_record_id uuid not null, submitted_at timestamptz not null default now(),
 unique(business_id,client_record_id),
 foreign key(business_id,form_id) references biztrack.form_definitions(business_id,id) on delete restrict,
 foreign key(business_id,form_version_id) references biztrack.form_versions(business_id,id) on delete restrict
);

create table biztrack.audit_logs (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references biztrack.businesses(id) on delete cascade,
 actor_id uuid references biztrack.profiles(id), action text not null, entity_type text not null,
 entity_id uuid, metadata jsonb not null default '{}'::jsonb, created_at timestamptz not null default now()
);
create index audit_logs_business_date_idx on biztrack.audit_logs(business_id,created_at desc);
create table biztrack.sync_receipts (
 business_id uuid not null references biztrack.businesses(id) on delete cascade, mutation_id uuid not null,
 actor_id uuid not null references biztrack.profiles(id), entity_id uuid not null,
 request_payload jsonb not null, result jsonb not null,
 processed_at timestamptz not null default now(), primary key(business_id,mutation_id)
);
create table biztrack.record_revisions (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references biztrack.businesses(id) on delete cascade,
 entity_type text not null, entity_id uuid not null, revision integer not null check(revision>0),
 changed_by uuid not null references biztrack.profiles(id), snapshot jsonb not null,
 created_at timestamptz not null default now(), unique(business_id,entity_type,entity_id,revision)
);
create table biztrack.notifications (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references biztrack.businesses(id) on delete cascade,
 recipient_id uuid not null references biztrack.profiles(id), title text not null, body text not null,
 read_at timestamptz, created_at timestamptz not null default now()
);
create table biztrack.attachments (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references biztrack.businesses(id) on delete cascade,
 uploaded_by uuid not null references biztrack.profiles(id), record_type text not null, record_id uuid not null,
 storage_path text not null unique, content_type text, byte_size bigint check(byte_size is null or byte_size>=0),
 created_at timestamptz not null default now()
);
create table biztrack.daily_summaries (
 business_id uuid not null references biztrack.businesses(id) on delete cascade, summary_date date not null,
 currency_code text not null check(currency_code ~ '^[A-Z]{3}$'), totals_json jsonb not null default '{}'::jsonb,
 refreshed_at timestamptz, primary key(business_id,summary_date,currency_code)
);

-- Published form versions are immutable.
create or replace function biztrack_private.guard_published_form_version()
returns trigger language plpgsql set search_path=pg_catalog,biztrack
as $$ begin
 if old.published_at is not null then raise exception 'Published form versions are immutable'; end if;
 return new;
end $$;
create trigger form_versions_immutable before update or delete on biztrack.form_versions
for each row execute function biztrack_private.guard_published_form_version();

-- Inventory cannot be used unless enabled for that business.
create or replace function biztrack_private.require_inventory_enabled()
returns trigger language plpgsql security definer
set search_path=pg_catalog,biztrack
as $$ begin
 if not exists(select 1 from biztrack.module_settings s where s.business_id=new.business_id and s.module_key='inventory' and s.enabled) then
  raise exception 'Inventory module is disabled for this business';
 end if;
 return new;
end $$;
create trigger inventory_enabled_products before insert or update on biztrack.products
for each row execute function biztrack_private.require_inventory_enabled();
create trigger inventory_enabled_movements before insert or update on biztrack.inventory_movements
for each row execute function biztrack_private.require_inventory_enabled();

-- Shared Auth: no global auth.users trigger is installed by BizTrack.

-- Validate membership role ownership; system template roles are allowed.
create or replace function biztrack_private.validate_membership_role()
returns trigger language plpgsql security definer set search_path=pg_catalog,biztrack
as $$ begin
 if not exists(select 1 from biztrack.roles r where r.id=new.role_id and (r.business_id=new.business_id or r.is_system)) then
  raise exception 'Role does not belong to this business';
 end if;
 return new;
end $$;
create trigger memberships_role_guard before insert or update of role_id,business_id on biztrack.memberships
for each row execute function biztrack_private.validate_membership_role();

-- RLS helper functions are internal policy primitives.
revoke all on all functions in schema biztrack_private from public,anon;
grant execute on all functions in schema biztrack_private to authenticated;

-- Business owners can create independent workspaces; the caller is always owner.
create or replace function biztrack.create_business(p_name text,p_business_type text default null,p_currency_code text default 'KES',p_timezone text default 'Africa/Nairobi')
returns uuid language plpgsql security definer set search_path=pg_catalog,biztrack,auth
as $$
declare v_id uuid; v_role uuid; v_user uuid:=auth.uid();
begin
 if v_user is null then raise exception 'Authentication required'; end if;
 if length(trim(coalesce(p_name,''))) not between 1 and 120 then raise exception 'Invalid business name'; end if;
 insert into biztrack.profiles(id,full_name) values(v_user,nullif(auth.jwt()->'user_metadata'->>'full_name','')) on conflict(id) do nothing;
 insert into biztrack.businesses(owner_id,name,business_type,currency_code,timezone)
 values(v_user,trim(p_name),p_business_type,upper(p_currency_code),p_timezone) returning id into v_id;
 insert into biztrack.module_settings(business_id,module_key,enabled) values(v_id,'inventory',false);
 insert into biztrack.roles(business_id,name) values(v_id,'Employee') returning id into v_role;
 insert into biztrack.role_permissions(role_id,permission_id) select v_role,id from biztrack.permissions
 where permission_key in ('sales.create','sales.read_own','expenses.create','expenses.read_own','payments.create','forms.submit','entries.create','entries.read_own');
 insert into biztrack.audit_logs(business_id,actor_id,action,entity_type,entity_id)
 values(v_id,v_user,'business.created','business',v_id);
 return v_id;
end $$;

-- RLS on every public table.
do $$
declare t text;
begin
 foreach t in array array['profiles','businesses','permissions','roles','role_permissions','memberships','member_permissions','invitations',
 'customers','expense_categories','sales','products','sale_items','payments','expenses','financial_adjustments','module_settings',
 'inventory_movements','form_definitions','form_versions','form_assignments','form_submissions','audit_logs','sync_receipts',
 'record_revisions','notifications','attachments','daily_summaries']
 loop execute format('alter table biztrack.%I enable row level security',t); end loop;
end $$;

-- Minimal grants: RLS still determines every row. No direct writes to authorization tables.
grant select,insert,update on biztrack.profiles to authenticated;
grant select on biztrack.businesses,biztrack.permissions,biztrack.roles,biztrack.role_permissions,biztrack.memberships,biztrack.member_permissions,
 biztrack.invitations,biztrack.customers,biztrack.expense_categories,biztrack.sales,biztrack.sale_items,biztrack.payments,biztrack.expenses,
 biztrack.financial_adjustments,biztrack.module_settings,biztrack.products,biztrack.inventory_movements,biztrack.form_definitions,
 biztrack.form_versions,biztrack.form_assignments,biztrack.form_submissions,biztrack.audit_logs,biztrack.record_revisions,
 biztrack.notifications,biztrack.attachments,biztrack.daily_summaries to authenticated;
grant insert,update on biztrack.customers,biztrack.expense_categories,biztrack.sales,biztrack.sale_items,biztrack.payments,biztrack.expenses,
 biztrack.form_submissions to authenticated;
grant insert on biztrack.inventory_movements to authenticated;
grant update on biztrack.notifications to authenticated;
revoke all on biztrack.sync_receipts from anon,authenticated;
revoke all on biztrack.audit_logs from anon,authenticated;
revoke all on biztrack.member_permissions,biztrack.invitations,biztrack.memberships,biztrack.roles,biztrack.role_permissions from anon,authenticated;
-- Role catalogue is readable only through the tenant-scoped roles_read RLS policy.
grant select on biztrack.roles,biztrack.memberships,biztrack.member_permissions to authenticated;
grant select on biztrack.sync_receipts to authenticated;

create policy profiles_select_self on biztrack.profiles for select to authenticated using(id=(select auth.uid()));
create policy profiles_update_self on biztrack.profiles for update to authenticated using(id=(select auth.uid())) with check(id=(select auth.uid()));
create policy profiles_read_workspace_members on biztrack.profiles for select to authenticated using(
 exists(select 1 from biztrack.memberships m where m.user_id=biztrack.profiles.id and biztrack_private.is_owner(m.business_id)));
create policy businesses_select on biztrack.businesses for select to authenticated using(owner_id=(select auth.uid()) or biztrack_private.active_member(id));
create policy businesses_insert_owner on biztrack.businesses for insert to authenticated with check(owner_id=(select auth.uid()));
create policy businesses_update_owner on biztrack.businesses for update to authenticated using(biztrack_private.is_owner(id)) with check(biztrack_private.is_owner(id));
create policy permissions_read on biztrack.permissions for select to authenticated using(true);
create policy roles_read on biztrack.roles for select to authenticated using(is_system or biztrack_private.is_owner(business_id) or biztrack_private.active_member(business_id));
create policy role_permissions_read on biztrack.role_permissions for select to authenticated using(exists(select 1 from biztrack.roles r where r.id=role_id and (r.is_system or biztrack_private.is_owner(r.business_id) or biztrack_private.active_member(r.business_id))));
create policy memberships_read on biztrack.memberships for select to authenticated using(biztrack_private.is_owner(business_id) or user_id=(select auth.uid()));
create policy member_permissions_read_owner on biztrack.member_permissions for select to authenticated using(
 exists(select 1 from biztrack.memberships m where m.id=membership_id and biztrack_private.is_owner(m.business_id)));
create policy customers_read on biztrack.customers for select to authenticated using(biztrack_private.is_owner(business_id) or (biztrack_private.active_member(business_id) and biztrack_private.can(business_id,'sales.read_all')) or (created_by=(select auth.uid()) and biztrack_private.can(business_id,'sales.read_own')));
create policy customers_write on biztrack.customers for all to authenticated using(biztrack_private.is_owner(business_id) or biztrack_private.can(business_id,'sales.create')) with check(biztrack_private.is_owner(business_id) or (biztrack_private.can(business_id,'sales.create') and created_by=(select auth.uid())));
create policy categories_read on biztrack.expense_categories for select to authenticated using(biztrack_private.is_owner(business_id) or biztrack_private.active_member(business_id));
create policy categories_write on biztrack.expense_categories for all to authenticated using(biztrack_private.is_owner(business_id) or biztrack_private.can(business_id,'settings.manage')) with check(biztrack_private.is_owner(business_id) or biztrack_private.can(business_id,'settings.manage'));
create policy sales_read on biztrack.sales for select to authenticated using(biztrack_private.is_owner(business_id) or (created_by=(select auth.uid()) and biztrack_private.can(business_id,'sales.read_own')) or biztrack_private.can(business_id,'sales.read_all'));
create policy sales_insert on biztrack.sales for insert to authenticated with check(created_by=(select auth.uid()) and biztrack_private.can(business_id,'sales.create'));
create policy sales_update on biztrack.sales for update to authenticated using(biztrack_private.is_owner(business_id) or biztrack_private.can(business_id,'sales.correct')) with check(biztrack_private.is_owner(business_id) or biztrack_private.can(business_id,'sales.correct'));
create policy sale_items_read on biztrack.sale_items for select to authenticated using(biztrack_private.is_owner(business_id) or exists(select 1 from biztrack.sales s where s.business_id=biztrack.sale_items.business_id and s.id=biztrack.sale_items.sale_id and (s.created_by=(select auth.uid()) or biztrack_private.can(business_id,'sales.read_all'))));
create policy sale_items_insert on biztrack.sale_items for insert to authenticated with check(biztrack_private.can(business_id,'sales.create') and exists(select 1 from biztrack.sales s where s.business_id=business_id and s.id=sale_id and s.created_by=(select auth.uid())));
create policy payments_read on biztrack.payments for select to authenticated using(biztrack_private.is_owner(business_id) or (created_by=(select auth.uid())) or biztrack_private.can(business_id,'sales.read_all'));
create policy payments_insert on biztrack.payments for insert to authenticated with check(created_by=(select auth.uid()) and biztrack_private.can(business_id,'payments.create'));
create policy expenses_read on biztrack.expenses for select to authenticated using(biztrack_private.is_owner(business_id) or (created_by=(select auth.uid()) and biztrack_private.can(business_id,'expenses.read_own')) or biztrack_private.can(business_id,'expenses.read_all'));
create policy expenses_insert on biztrack.expenses for insert to authenticated with check(created_by=(select auth.uid()) and biztrack_private.can(business_id,'expenses.create'));
create policy expenses_update on biztrack.expenses for update to authenticated using(biztrack_private.is_owner(business_id) or biztrack_private.can(business_id,'sales.correct')) with check(biztrack_private.is_owner(business_id) or biztrack_private.can(business_id,'sales.correct'));
create policy adjustments_read on biztrack.financial_adjustments for select to authenticated using(biztrack_private.is_owner(business_id) or created_by=(select auth.uid()) or biztrack_private.can(business_id,'sales.read_all'));
create policy module_settings_read on biztrack.module_settings for select to authenticated using(biztrack_private.is_owner(business_id) or biztrack_private.active_member(business_id));
create policy module_settings_owner_update on biztrack.module_settings for update to authenticated using(biztrack_private.is_owner(business_id)) with check(biztrack_private.is_owner(business_id));
create policy products_read on biztrack.products for select to authenticated using(biztrack_private.is_owner(business_id) or biztrack_private.can(business_id,'inventory.read') or biztrack_private.can(business_id,'inventory.manage'));
create policy products_write on biztrack.products for all to authenticated using(biztrack_private.is_owner(business_id) or biztrack_private.can(business_id,'inventory.manage')) with check(biztrack_private.is_owner(business_id) or biztrack_private.can(business_id,'inventory.manage'));
create policy inventory_read on biztrack.inventory_movements for select to authenticated using(biztrack_private.is_owner(business_id) or biztrack_private.can(business_id,'inventory.read') or biztrack_private.can(business_id,'inventory.manage'));
create policy inventory_insert on biztrack.inventory_movements for insert to authenticated with check(created_by=(select auth.uid()) and (biztrack_private.is_owner(business_id) or biztrack_private.can(business_id,'inventory.manage')));
create policy forms_read on biztrack.form_definitions for select to authenticated using(biztrack_private.is_owner(business_id) or biztrack_private.active_member(business_id));
create policy forms_write on biztrack.form_definitions for all to authenticated using(biztrack_private.is_owner(business_id) or biztrack_private.can(business_id,'settings.manage')) with check(biztrack_private.is_owner(business_id) or biztrack_private.can(business_id,'settings.manage'));
create policy form_versions_read on biztrack.form_versions for select to authenticated using(biztrack_private.is_owner(business_id) or biztrack_private.active_member(business_id));
create policy form_versions_write on biztrack.form_versions for insert to authenticated with check(biztrack_private.is_owner(business_id) or biztrack_private.can(business_id,'settings.manage'));
create policy assignments_read on biztrack.form_assignments for select to authenticated using(biztrack_private.is_owner(business_id) or exists(select 1 from biztrack.memberships m where m.id=membership_id and m.user_id=(select auth.uid()) and m.status='active'));
create policy assignments_write on biztrack.form_assignments for all to authenticated using(biztrack_private.is_owner(business_id) or biztrack_private.can(business_id,'settings.manage')) with check(biztrack_private.is_owner(business_id) or biztrack_private.can(business_id,'settings.manage'));
create policy submissions_read on biztrack.form_submissions for select to authenticated using(biztrack_private.is_owner(business_id) or created_by=(select auth.uid()) or biztrack_private.can(business_id,'reports.read'));
create policy submissions_insert on biztrack.form_submissions for insert to authenticated with check(created_by=(select auth.uid()) and biztrack_private.active_member(business_id) and biztrack_private.can(business_id,'forms.submit'));
create policy audit_read on biztrack.audit_logs for select to authenticated using(biztrack_private.is_owner(business_id) or biztrack_private.can(business_id,'reports.read'));
create policy revisions_read on biztrack.record_revisions for select to authenticated using(biztrack_private.is_owner(business_id) or biztrack_private.can(business_id,'reports.read'));
create policy notifications_read on biztrack.notifications for select to authenticated using(recipient_id=(select auth.uid()) or biztrack_private.is_owner(business_id));
create policy notifications_update_self on biztrack.notifications for update to authenticated using(recipient_id=(select auth.uid())) with check(recipient_id=(select auth.uid()));
create policy attachments_read on biztrack.attachments for select to authenticated using(biztrack_private.is_owner(business_id) or uploaded_by=(select auth.uid()) or biztrack_private.can(business_id,'sales.read_all'));
create policy summaries_read on biztrack.daily_summaries for select to authenticated using(biztrack_private.is_owner(business_id) or biztrack_private.can(business_id,'reports.read'));
create policy sync_receipts_read on biztrack.sync_receipts for select to authenticated using(actor_id=(select auth.uid()));

-- Owner-only inventory toggle and secure invitation creation/revocation.
create or replace function biztrack.set_inventory_enabled(p_business_id uuid,p_enabled boolean)
returns void language plpgsql security definer set search_path=pg_catalog,biztrack,auth
as $$ begin
 if not biztrack_private.is_owner(p_business_id) then raise exception 'Owner permission required'; end if;
 insert into biztrack.module_settings(business_id,module_key,enabled,updated_by,updated_at)
 values(p_business_id,'inventory',p_enabled,(select auth.uid()),now())
 on conflict(business_id,module_key) do update set enabled=excluded.enabled,updated_by=excluded.updated_by,updated_at=now();
 insert into biztrack.audit_logs(business_id,actor_id,action,entity_type,entity_id,metadata)
 values(p_business_id,(select auth.uid()),'inventory.toggled','module_settings',p_business_id,jsonb_build_object('enabled',p_enabled));
end $$;

revoke all on function biztrack.create_business(text,text,text,text) from public,anon;
revoke all on function biztrack.set_inventory_enabled(uuid,boolean) from public,anon;
grant execute on function biztrack.create_business(text,text,text,text) to authenticated;
grant execute on function biztrack.set_inventory_enabled(uuid,boolean) to authenticated;

-- Timestamp maintenance.
do $$
declare t text;
begin
 foreach t in array array['profiles','businesses','memberships','customers','sales','products','expenses','form_definitions']
 loop execute format('create trigger %I before update on biztrack.%I for each row execute function biztrack.set_updated_at()',t||'_set_updated_at',t); end loop;
end $$;


insert into biztrack.permissions(permission_key,description) values
('entries.create','Create quick entries'),('entries.read_own','Read own entries'),
('entries.read_all','Read all entries'),('entries.correct','Reverse posted financial entries')
on conflict(permission_key) do nothing;

create table biztrack.entries(
 id uuid primary key default gen_random_uuid(), business_id uuid not null references biztrack.businesses(id) on delete cascade,
 created_by uuid not null references biztrack.profiles(id), client_record_id uuid not null,
 entry_type text not null check(entry_type in ('sale','expense','activity')),
 title text not null check(length(trim(title)) between 1 and 200), category text not null default 'General',
 amount numeric(19,4), currency_code text not null check(currency_code ~ '^[A-Z]{3}$'),
 note text, occurred_at timestamptz not null default now(),
 status text not null default 'posted' check(status in ('posted','reversed')), created_at timestamptz not null default now(),
 unique(business_id,id), unique(business_id,client_record_id),
 check((entry_type='activity' and amount is null) or (entry_type in ('sale','expense') and amount>0))
);
create index entries_business_date_idx on biztrack.entries(business_id,occurred_at desc);
create table biztrack.financial_reversals(
 id uuid primary key default gen_random_uuid(), business_id uuid not null references biztrack.businesses(id) on delete cascade,
 original_entry_id uuid not null, created_by uuid not null references biztrack.profiles(id),
 amount numeric(19,4) not null check(amount>0), reason text not null check(length(trim(reason)) between 3 and 500),
 client_record_id uuid not null, created_at timestamptz not null default now(),
 unique(business_id,client_record_id), unique(original_entry_id),
 foreign key(business_id,original_entry_id) references biztrack.entries(business_id,id)
);
alter table biztrack.entries enable row level security;
alter table biztrack.financial_reversals enable row level security;
grant select on biztrack.entries,biztrack.financial_reversals to authenticated;
revoke insert,update,delete on biztrack.entries,biztrack.financial_reversals from anon,authenticated;
create policy entries_read on biztrack.entries for select to authenticated using(
 biztrack_private.is_owner(business_id) or (created_by=auth.uid() and biztrack_private.can(business_id,'entries.read_own'))
 or biztrack_private.can(business_id,'entries.read_all'));
create policy reversals_read on biztrack.financial_reversals for select to authenticated using(
 biztrack_private.is_owner(business_id) or created_by=auth.uid() or biztrack_private.can(business_id,'entries.read_all'));

create or replace function biztrack.create_invitation(p_business uuid,p_email text,p_role uuid,p_token_hash text,p_ttl interval default interval '7 days')
returns uuid language plpgsql security definer set search_path=pg_catalog,biztrack,auth as $$
declare v_id uuid; v_email text:=lower(trim(p_email));
begin
 if not biztrack_private.is_owner(p_business) then raise exception 'Owner permission required'; end if;
 if v_email is null or length(v_email)>254 or position('@' in v_email)<=1 or position('@' in substring(v_email from position('@' in v_email)+1))>0 or position('.' in split_part(v_email,'@',2))<2 or right(v_email,1)='.' then raise exception 'Invalid email'; end if;
 if p_ttl<=interval '0' or p_ttl>interval '30 days' or length(p_token_hash)<>64 or p_token_hash ~ '[^0-9a-f]' then raise exception 'Invalid token or expiry'; end if;
 if not exists(select 1 from biztrack.roles where id=p_role and business_id=p_business) then raise exception 'Role mismatch'; end if;
 update biztrack.invitations set status='expired' where business_id=p_business and status='pending' and expires_at<=now();
 insert into biztrack.invitations(business_id,email,role_id,token_hash,expires_at,invited_by)
 values(p_business,v_email,p_role,p_token_hash,now()+p_ttl,auth.uid()) returning id into v_id;
 insert into biztrack.audit_logs(business_id,actor_id,action,entity_type,entity_id) values(p_business,auth.uid(),'invitation.created','invitation',v_id);
 return v_id;
end $$;

create or replace function biztrack.accept_invitation(p_token_hash text)
returns uuid language plpgsql security definer set search_path=pg_catalog,biztrack,auth as $$
declare v_inv biztrack.invitations%rowtype; v_user uuid:=auth.uid(); v_email text:=lower(coalesce(auth.jwt()->>'email',''));
begin
 if v_user is null then raise exception 'Authentication required'; end if;
 select * into v_inv from biztrack.invitations where token_hash=p_token_hash for update;
 if not found or v_inv.status<>'pending' or v_inv.expires_at<=now() then raise exception 'Invitation unavailable or expired'; end if;
 if v_inv.email<>v_email then raise exception 'Email mismatch'; end if;
 if exists(select 1 from biztrack.memberships where user_id=v_user and status in ('active','suspended')) then raise exception 'Existing membership must be resolved first'; end if;
 insert into biztrack.profiles(id,full_name) values(v_user,nullif(auth.jwt()->'user_metadata'->>'full_name','')) on conflict(id) do nothing;
 insert into biztrack.memberships(business_id,user_id,role_id) values(v_inv.business_id,v_user,v_inv.role_id)
 on conflict(business_id,user_id) do update set role_id=excluded.role_id,status='active',joined_at=now();
 update biztrack.invitations set status='accepted',accepted_by=v_user,accepted_at=now() where id=v_inv.id;
 insert into biztrack.audit_logs(business_id,actor_id,action,entity_type,entity_id) values(v_inv.business_id,v_user,'invitation.accepted','invitation',v_inv.id);
 return v_inv.business_id;
end $$;

create or replace function biztrack.revoke_invitation(p_invitation uuid)
returns void language plpgsql security definer set search_path=pg_catalog,biztrack,auth as $$
declare v_business uuid;
begin
 select business_id into v_business from biztrack.invitations where id=p_invitation;
 if v_business is null or not biztrack_private.is_owner(v_business) then raise exception 'Owner permission required'; end if;
 update biztrack.invitations set status='revoked' where id=p_invitation and status='pending';
 if not found then raise exception 'Pending invitation not found'; end if;
 insert into biztrack.audit_logs(business_id,actor_id,action,entity_type,entity_id) values(v_business,auth.uid(),'invitation.revoked','invitation',p_invitation);
end $$;

create or replace function biztrack.set_member_permission(p_business uuid,p_membership uuid,p_permission text,p_granted boolean)
returns void language plpgsql security definer set search_path=pg_catalog,biztrack,auth as $$
begin
 if not biztrack_private.is_owner(p_business) then raise exception 'Owner permission required'; end if;
 if not exists(select 1 from biztrack.memberships where id=p_membership and business_id=p_business and status<>'removed') then raise exception 'Membership not found'; end if;
 insert into biztrack.member_permissions(membership_id,permission_id,granted,granted_by)
 select p_membership,id,p_granted,auth.uid() from biztrack.permissions where permission_key=p_permission
 on conflict(membership_id,permission_id) do update set granted=excluded.granted,granted_by=excluded.granted_by,created_at=now();
 if not found then raise exception 'Unknown permission'; end if;
 insert into biztrack.audit_logs(business_id,actor_id,action,entity_type,entity_id,metadata)
 values(p_business,auth.uid(),'member.permission_changed','membership',p_membership,jsonb_build_object('permission',p_permission,'granted',p_granted));
end $$;

create or replace function biztrack.set_member_status(p_business uuid,p_membership uuid,p_status text)
returns void language plpgsql security definer set search_path=pg_catalog,biztrack,auth as $$
declare v_user uuid;
begin
 if not biztrack_private.is_owner(p_business) then raise exception 'Owner permission required'; end if;
 if p_status not in ('active','suspended','removed') then raise exception 'Invalid membership status'; end if;
 select user_id into v_user from biztrack.memberships where id=p_membership and business_id=p_business for update;
 if not found then raise exception 'Membership not found'; end if;
 update biztrack.memberships set status=p_status,updated_at=now() where id=p_membership;
 insert into biztrack.audit_logs(business_id,actor_id,action,entity_type,entity_id,metadata)
 values(p_business,auth.uid(),'member.status_changed','membership',p_membership,jsonb_build_object('status',p_status,'member_user_id',v_user));
end $$;

create or replace function biztrack.reverse_entry(p_business uuid,p_entry uuid,p_reason text,p_client_record_id uuid)
returns uuid language plpgsql security definer set search_path=pg_catalog,biztrack,auth as $$
declare v_entry biztrack.entries%rowtype; v_id uuid;
begin
 if not (biztrack_private.is_owner(p_business) or biztrack_private.can(p_business,'entries.correct')) then raise exception 'Correction permission required'; end if;
 select id into v_id from biztrack.financial_reversals where business_id=p_business and client_record_id=p_client_record_id;
 if found then
  if not exists(select 1 from biztrack.financial_reversals where id=v_id and original_entry_id=p_entry and reason=trim(p_reason) and created_by=auth.uid()) then
   raise exception 'Reversal mutation ID reused with different payload';
  end if;
  return v_id;
 end if;
 select * into v_entry from biztrack.entries where business_id=p_business and id=p_entry for update;
 if not found or v_entry.entry_type='activity' or v_entry.status<>'posted' then raise exception 'Posted financial entry not found'; end if;
 insert into biztrack.financial_reversals(business_id,original_entry_id,created_by,amount,reason,client_record_id)
 values(p_business,p_entry,auth.uid(),v_entry.amount,trim(p_reason),p_client_record_id) returning id into v_id;
 update biztrack.entries set status='reversed' where business_id=p_business and id=p_entry;
 insert into biztrack.audit_logs(business_id,actor_id,action,entity_type,entity_id,metadata)
 values(p_business,auth.uid(),'entry.reversed','entry',p_entry,jsonb_build_object('reversal_id',v_id,'reason',trim(p_reason)));
 return v_id;
end $$;

create or replace function biztrack.sync_entry(p_mutation_id uuid,p_payload jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,biztrack,auth as $$
declare
 v_business uuid:=(p_payload->>'business_id')::uuid; v_id uuid:=coalesce((p_payload->>'id')::uuid,gen_random_uuid());
 v_type text:=p_payload->>'entry_type'; v_amount numeric(19,4); v_entry biztrack.entries%rowtype;
 v_receipt biztrack.sync_receipts%rowtype; v_result jsonb;
begin
 if auth.uid() is null then raise exception 'Authentication required'; end if;
 if not (biztrack_private.is_owner(v_business) or biztrack_private.active_member(v_business)) then raise exception 'Workspace denied'; end if;
 if not (biztrack_private.is_owner(v_business) or biztrack_private.can(v_business,'entries.create')) then raise exception 'Create permission denied'; end if;
 perform pg_advisory_xact_lock(hashtextextended(v_business::text || ':' || p_mutation_id::text,0));
 select * into v_receipt from biztrack.sync_receipts where business_id=v_business and mutation_id=p_mutation_id and actor_id=auth.uid();
 if found then
  if v_receipt.request_payload is distinct from p_payload then raise exception 'Mutation ID reused with different payload'; end if;
  return v_receipt.result;
 end if;
 if v_type not in ('sale','expense','activity') or length(trim(coalesce(p_payload->>'title',''))) not between 1 and 200 then raise exception 'Invalid entry'; end if;
 if v_type='activity' then v_amount:=null; else v_amount:=(p_payload->>'amount')::numeric; if v_amount is null or v_amount<=0 then raise exception 'Invalid amount'; end if; end if;
 insert into biztrack.entries(id,business_id,created_by,client_record_id,entry_type,title,category,amount,currency_code,note,occurred_at)
 values(v_id,v_business,auth.uid(),v_id,v_type,trim(p_payload->>'title'),coalesce(nullif(trim(p_payload->>'category'),''),'General'),
 v_amount,coalesce(upper(p_payload->>'currency_code'),'KES'),nullif(p_payload->>'note',''),coalesce((p_payload->>'occurred_at')::timestamptz,now()))
 on conflict(business_id,client_record_id) do nothing;
 select * into v_entry from biztrack.entries where business_id=v_business and client_record_id=v_id;
 if v_entry.created_by<>auth.uid() or v_entry.entry_type<>v_type or v_entry.title<>trim(p_payload->>'title') or v_entry.amount is distinct from v_amount then raise exception 'Record ID collision'; end if;
 v_result:=to_jsonb(v_entry);
 insert into biztrack.sync_receipts(business_id,mutation_id,actor_id,entity_id,request_payload,result) values(v_business,p_mutation_id,auth.uid(),v_entry.id,p_payload,v_result);
 insert into biztrack.audit_logs(business_id,actor_id,action,entity_type,entity_id) values(v_business,auth.uid(),'entry.created','entry',v_entry.id);
 return v_result;
end $$;

revoke all on function biztrack.create_invitation(uuid,text,uuid,text,interval),biztrack.accept_invitation(text),biztrack.revoke_invitation(uuid),
 biztrack.set_member_permission(uuid,uuid,text,boolean),biztrack.set_member_status(uuid,uuid,text),biztrack.reverse_entry(uuid,uuid,text,uuid),biztrack.sync_entry(uuid,jsonb) from public,anon;
grant execute on function biztrack.create_invitation(uuid,text,uuid,text,interval),biztrack.accept_invitation(text),biztrack.revoke_invitation(uuid),
 biztrack.set_member_permission(uuid,uuid,text,boolean),biztrack.set_member_status(uuid,uuid,text),biztrack.reverse_entry(uuid,uuid,text,uuid),biztrack.sync_entry(uuid,jsonb) to authenticated;

commit;
