-- BizTrack Phase 1: tenant-safe database foundation.
-- Apply only to the BizTrack Supabase project after reviewing its migration history.
begin;

create schema if not exists private;
revoke all on schema private from public, anon, authenticated;
grant usage on schema private to authenticated;

create or replace function public.set_updated_at()
returns trigger language plpgsql set search_path = pg_catalog
as $$ begin new.updated_at = now(); return new; end $$;

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text,
  phone text,
  avatar_path text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.businesses (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete restrict,
  name text not null check (length(trim(name)) between 1 and 120),
  business_type text,
  currency_code text not null default 'KES' check (currency_code ~ '^[A-Z]{3}$'),
  timezone text not null default 'Africa/Nairobi',
  status text not null default 'active' check (status in ('active','suspended','archived')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, owner_id)
);
create index businesses_owner_idx on public.businesses(owner_id);

create table public.permissions (
  id uuid primary key default gen_random_uuid(),
  permission_key text not null unique,
  description text not null
);
insert into public.permissions(permission_key,description) values
 ('sales.create','Create sales'),('sales.read_own','Read own sales'),('sales.read_all','Read all sales'),('sales.correct','Correct sales'),
 ('expenses.create','Create expenses'),('expenses.read_own','Read own expenses'),('expenses.read_all','Read all expenses'),
 ('payments.create','Create payments'),('forms.submit','Submit assigned forms'),
 ('inventory.read','Read inventory'),('inventory.manage','Manage inventory'),
 ('reports.read','Read reports'),('members.manage','Manage employees and invitations'),('settings.manage','Manage workspace settings')
on conflict(permission_key) do nothing;

create table public.roles (
 id uuid primary key default gen_random_uuid(),
 business_id uuid references public.businesses(id) on delete cascade,
 name text not null,
 is_system boolean not null default false,
 created_at timestamptz not null default now(),
 unique (business_id,id),
 check ((is_system and business_id is null) or (not is_system and business_id is not null))
);
create unique index roles_system_name_uq on public.roles(name) where is_system;
create unique index roles_business_name_uq on public.roles(business_id,lower(name)) where not is_system;
insert into public.roles(name,is_system) values ('Employee',true) on conflict do nothing;

create table public.role_permissions (
 role_id uuid not null references public.roles(id) on delete cascade,
 permission_id uuid not null references public.permissions(id) on delete cascade,
 primary key(role_id,permission_id)
);

create table public.memberships (
 id uuid primary key default gen_random_uuid(),
 business_id uuid not null references public.businesses(id) on delete cascade,
 user_id uuid not null references public.profiles(id) on delete cascade,
 role_id uuid not null references public.roles(id) on delete restrict,
 status text not null default 'active' check(status in ('active','suspended','removed')),
 joined_at timestamptz not null default now(),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(business_id,user_id),
 unique(business_id,id),
 foreign key(business_id,role_id) references public.roles(business_id,id)
);
-- System roles have NULL business_id, so role assignment uses a trigger to validate either a
-- system role or a role belonging to the same business.
alter table public.memberships drop constraint memberships_business_id_role_id_fkey;
create unique index memberships_one_active_business_per_employee
 on public.memberships(user_id) where status='active';
create index memberships_business_status_idx on public.memberships(business_id,status);
create index memberships_user_status_idx on public.memberships(user_id,status);

create table public.member_permissions (
 membership_id uuid not null references public.memberships(id) on delete cascade,
 permission_id uuid not null references public.permissions(id) on delete cascade,
 granted boolean not null,
 granted_by uuid not null references public.profiles(id) on delete restrict,
 created_at timestamptz not null default now(),
 primary key(membership_id,permission_id)
);

create or replace function private.is_owner(p_business uuid)
returns boolean language sql stable security definer
set search_path = pg_catalog, public, auth
as $$ select exists(select 1 from public.businesses b where b.id=p_business and b.owner_id=(select auth.uid()) and b.status='active') $$;

create or replace function private.active_member(p_business uuid)
returns boolean language sql stable security definer
set search_path = pg_catalog, public, auth
as $$ select exists(select 1 from public.memberships m where m.business_id=p_business and m.user_id=(select auth.uid()) and m.status='active') $$;

create or replace function private.can(p_business uuid,p_key text)
returns boolean language sql stable security definer
set search_path = pg_catalog, public, auth
as $$
 select private.is_owner(p_business) or exists(
  select 1 from public.memberships m
  join public.roles r on r.id=m.role_id
  left join public.role_permissions rp on rp.role_id=r.id
  left join public.permissions p on p.id=rp.permission_id
  left join public.member_permissions mp on mp.membership_id=m.id and mp.permission_id=p.id
  where m.business_id=p_business and m.user_id=(select auth.uid()) and m.status='active'
   and p.permission_key=p_key and coalesce(mp.granted,true)
 )
$$;

create table public.invitations (
 id uuid primary key default gen_random_uuid(),
 business_id uuid not null references public.businesses(id) on delete cascade,
 email text not null check(email=lower(trim(email))),
 role_id uuid not null references public.roles(id) on delete restrict,
 token_hash text not null unique,
 status text not null default 'pending' check(status in ('pending','accepted','revoked','expired')),
 expires_at timestamptz not null,
 invited_by uuid not null references public.profiles(id) on delete restrict,
 accepted_by uuid references public.profiles(id) on delete restrict,
 accepted_at timestamptz,
 created_at timestamptz not null default now(),
 unique(business_id,id)
);
create index invitations_business_status_expiry_idx on public.invitations(business_id,status,expires_at);

create table public.customers (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id) on delete cascade,
 name text not null, phone text, email text, notes text, created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 unique(business_id,id)
);

create table public.expense_categories (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id) on delete cascade,
 name text not null, is_active boolean not null default true, created_at timestamptz not null default now(),
 unique(business_id,id), unique(business_id,name)
);

create table public.sales (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id) on delete cascade,
 created_by uuid not null references public.profiles(id) on delete restrict,
 customer_id uuid, description text not null, currency_code text not null check(currency_code ~ '^[A-Z]{3}$'),
 subtotal numeric(19,4) not null check(subtotal>=0), discount_amount numeric(19,4) not null default 0 check(discount_amount>=0),
 tax_amount numeric(19,4) not null default 0 check(tax_amount>=0),
 total_amount numeric(19,4) generated always as (subtotal-discount_amount+tax_amount) stored,
 status text not null default 'open' check(status in ('open','partially_paid','paid','voided')),
 occurred_at timestamptz not null default now(), client_record_id uuid not null,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 unique(business_id,id), unique(business_id,client_record_id),
 foreign key(business_id,customer_id) references public.customers(business_id,id) on delete restrict,
 check(discount_amount<=subtotal)
);
create index sales_business_date_idx on public.sales(business_id,occurred_at desc);
create index sales_business_creator_date_idx on public.sales(business_id,created_by,occurred_at desc);

create table public.products (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id) on delete cascade,
 name text not null, sku text, unit text not null default 'item',
 selling_price numeric(19,4) check(selling_price is null or selling_price>=0),
 cost_price numeric(19,4) check(cost_price is null or cost_price>=0),
 is_active boolean not null default true, created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(), unique(business_id,id)
);
create unique index products_business_sku_uq on public.products(business_id,sku) where sku is not null;

create table public.sale_items (
 id uuid primary key default gen_random_uuid(), business_id uuid not null,
 sale_id uuid not null, product_id uuid, description text not null,
 quantity numeric(19,4) not null check(quantity>0), unit_price numeric(19,4) not null check(unit_price>=0),
 line_total numeric(19,4) generated always as (quantity*unit_price) stored,
 created_at timestamptz not null default now(),
 foreign key(business_id,sale_id) references public.sales(business_id,id) on delete restrict,
 foreign key(business_id,product_id) references public.products(business_id,id) on delete restrict
);
create index sale_items_sale_idx on public.sale_items(business_id,sale_id);

create table public.payments (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id) on delete cascade,
 sale_id uuid, created_by uuid not null references public.profiles(id) on delete restrict,
 amount numeric(19,4) not null check(amount>0), currency_code text not null check(currency_code ~ '^[A-Z]{3}$'),
 method text not null check(method in ('cash','mpesa','bank','card','other')), reference text,
 status text not null default 'posted' check(status in ('posted','reversed')),
 client_record_id uuid not null, received_at timestamptz not null default now(), created_at timestamptz not null default now(),
 unique(business_id,id), unique(business_id,client_record_id),
 foreign key(business_id,sale_id) references public.sales(business_id,id) on delete restrict
);
create index payments_business_date_idx on public.payments(business_id,received_at desc);

create table public.expenses (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id) on delete cascade,
 created_by uuid not null references public.profiles(id) on delete restrict, category_id uuid,
 description text not null, amount numeric(19,4) not null check(amount>0), currency_code text not null check(currency_code ~ '^[A-Z]{3}$'),
 occurred_at timestamptz not null default now(), status text not null default 'posted' check(status in ('posted','voided')),
 client_record_id uuid not null, created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 unique(business_id,id), unique(business_id,client_record_id),
 foreign key(business_id,category_id) references public.expense_categories(business_id,id) on delete restrict
);
create index expenses_business_date_idx on public.expenses(business_id,occurred_at desc);
create index expenses_business_creator_date_idx on public.expenses(business_id,created_by,occurred_at desc);

create table public.financial_adjustments (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id) on delete cascade,
 original_payment_id uuid, original_sale_id uuid, original_expense_id uuid,
 created_by uuid not null references public.profiles(id) on delete restrict,
 amount numeric(19,4) not null check(amount>0), reason text not null,
 client_record_id uuid not null, created_at timestamptz not null default now(),
 unique(business_id,client_record_id),
 foreign key(business_id,original_payment_id) references public.payments(business_id,id) on delete restrict,
 foreign key(business_id,original_sale_id) references public.sales(business_id,id) on delete restrict,
 foreign key(business_id,original_expense_id) references public.expenses(business_id,id) on delete restrict,
 check(num_nonnulls(original_payment_id,original_sale_id,original_expense_id)=1)
);

create table public.module_settings (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id) on delete cascade,
 module_key text not null, enabled boolean not null default false, updated_by uuid references public.profiles(id),
 updated_at timestamptz not null default now(), unique(business_id,module_key)
);
insert into public.module_settings(business_id,module_key,enabled)
 select id,'inventory',false from public.businesses on conflict do nothing;

create table public.inventory_movements (
 id uuid primary key default gen_random_uuid(), business_id uuid not null, product_id uuid not null,
 created_by uuid not null references public.profiles(id), movement_type text not null check(movement_type in ('received','sold','adjustment','damaged','returned')),
 quantity numeric(19,4) not null check(quantity<>0), occurred_at timestamptz not null default now(),
 reference text, notes text, client_record_id uuid not null, created_at timestamptz not null default now(),
 unique(business_id,client_record_id),
 foreign key(business_id,product_id) references public.products(business_id,id) on delete restrict
);
create index inventory_movements_product_date_idx on public.inventory_movements(business_id,product_id,occurred_at desc);

create table public.form_definitions (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id) on delete cascade,
 name text not null, description text, status text not null default 'draft' check(status in ('draft','published','archived')),
 created_by uuid not null references public.profiles(id), created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(), unique(business_id,id)
);
create table public.form_versions (
 id uuid primary key default gen_random_uuid(), business_id uuid not null, form_id uuid not null,
 version_number integer not null check(version_number>0), schema_json jsonb not null check(jsonb_typeof(schema_json)='object'),
 published_at timestamptz, created_at timestamptz not null default now(), unique(form_id,version_number), unique(business_id,id),
 foreign key(business_id,form_id) references public.form_definitions(business_id,id) on delete restrict
);
create table public.form_assignments (
 id uuid primary key default gen_random_uuid(), business_id uuid not null, form_id uuid not null,
 membership_id uuid not null, can_submit boolean not null default true,
 unique(form_id,membership_id),
 foreign key(business_id,form_id) references public.form_definitions(business_id,id) on delete cascade,
 foreign key(business_id,membership_id) references public.memberships(business_id,id) on delete cascade
);
create table public.form_submissions (
 id uuid primary key default gen_random_uuid(), business_id uuid not null, form_id uuid not null,
 form_version_id uuid not null, created_by uuid not null references public.profiles(id), payload jsonb not null check(jsonb_typeof(payload)='object'),
 client_record_id uuid not null, submitted_at timestamptz not null default now(),
 unique(business_id,client_record_id),
 foreign key(business_id,form_id) references public.form_definitions(business_id,id) on delete restrict,
 foreign key(business_id,form_version_id) references public.form_versions(business_id,id) on delete restrict
);

create table public.audit_logs (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id) on delete cascade,
 actor_id uuid references public.profiles(id), action text not null, entity_type text not null,
 entity_id uuid, metadata jsonb not null default '{}'::jsonb, created_at timestamptz not null default now()
);
create index audit_logs_business_date_idx on public.audit_logs(business_id,created_at desc);
create table public.sync_receipts (
 business_id uuid not null references public.businesses(id) on delete cascade, mutation_id uuid not null,
 actor_id uuid not null references public.profiles(id), result jsonb not null,
 processed_at timestamptz not null default now(), primary key(business_id,mutation_id)
);
create table public.record_revisions (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id) on delete cascade,
 entity_type text not null, entity_id uuid not null, revision integer not null check(revision>0),
 changed_by uuid not null references public.profiles(id), snapshot jsonb not null,
 created_at timestamptz not null default now(), unique(business_id,entity_type,entity_id,revision)
);
create table public.notifications (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id) on delete cascade,
 recipient_id uuid not null references public.profiles(id), title text not null, body text not null,
 read_at timestamptz, created_at timestamptz not null default now()
);
create table public.attachments (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id) on delete cascade,
 uploaded_by uuid not null references public.profiles(id), record_type text not null, record_id uuid not null,
 storage_path text not null unique, content_type text, byte_size bigint check(byte_size is null or byte_size>=0),
 created_at timestamptz not null default now()
);
create table public.daily_summaries (
 business_id uuid not null references public.businesses(id) on delete cascade, summary_date date not null,
 currency_code text not null check(currency_code ~ '^[A-Z]{3}$'), totals_json jsonb not null default '{}'::jsonb,
 refreshed_at timestamptz, primary key(business_id,summary_date,currency_code)
);

-- Published form versions are immutable.
create or replace function private.guard_published_form_version()
returns trigger language plpgsql set search_path=pg_catalog,public
as $$ begin
 if old.published_at is not null then raise exception 'Published form versions are immutable'; end if;
 return new;
end $$;
create trigger form_versions_immutable before update or delete on public.form_versions
for each row execute function private.guard_published_form_version();

-- Inventory cannot be used unless enabled for that business.
create or replace function private.require_inventory_enabled()
returns trigger language plpgsql security definer
set search_path=pg_catalog,public
as $$ begin
 if not exists(select 1 from public.module_settings s where s.business_id=new.business_id and s.module_key='inventory' and s.enabled) then
  raise exception 'Inventory module is disabled for this business';
 end if;
 return new;
end $$;
create trigger inventory_enabled_products before insert or update on public.products
for each row execute function private.require_inventory_enabled();
create trigger inventory_enabled_movements before insert or update on public.inventory_movements
for each row execute function private.require_inventory_enabled();

-- Profile bootstrap: only creates the caller's own profile.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer
set search_path=pg_catalog,public
as $$ begin
 insert into public.profiles(id,full_name) values(new.id, nullif(new.raw_user_meta_data->>'full_name',''))
 on conflict(id) do nothing;
 return new;
end $$;
create trigger on_auth_user_created after insert on auth.users
for each row execute function public.handle_new_user();

-- Validate membership role ownership; system template roles are allowed.
create or replace function private.validate_membership_role()
returns trigger language plpgsql security definer set search_path=pg_catalog,public
as $$ begin
 if not exists(select 1 from public.roles r where r.id=new.role_id and (r.business_id=new.business_id or r.is_system)) then
  raise exception 'Role does not belong to this business';
 end if;
 return new;
end $$;
create trigger memberships_role_guard before insert or update of role_id,business_id on public.memberships
for each row execute function private.validate_membership_role();

-- RLS helper functions are internal policy primitives.
revoke all on all functions in schema private from public,anon;
grant execute on all functions in schema private to authenticated;

-- Business owners can create independent workspaces; the caller is always owner.
create or replace function public.create_business(p_name text,p_business_type text default null,p_currency_code text default 'KES',p_timezone text default 'Africa/Nairobi')
returns uuid language plpgsql security definer
set search_path=pg_catalog,public,auth
as $$
declare v_id uuid;
begin
 if (select auth.uid()) is null then raise exception 'Authentication required'; end if;
 insert into public.businesses(owner_id,name,business_type,currency_code,timezone)
 values((select auth.uid()),trim(p_name),p_business_type,p_currency_code,p_timezone) returning id into v_id;
 insert into public.module_settings(business_id,module_key,enabled) values(v_id,'inventory',false);
 insert into public.audit_logs(business_id,actor_id,action,entity_type,entity_id)
 values(v_id,(select auth.uid()),'business.created','business',v_id);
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
 loop execute format('alter table public.%I enable row level security',t); end loop;
end $$;

-- Minimal grants: RLS still determines every row. No direct writes to authorization tables.
grant select,insert,update on public.profiles to authenticated;
grant select on public.businesses,public.permissions,public.roles,public.role_permissions,public.memberships,public.member_permissions,
 public.invitations,public.customers,public.expense_categories,public.sales,public.sale_items,public.payments,public.expenses,
 public.financial_adjustments,public.module_settings,public.products,public.inventory_movements,public.form_definitions,
 public.form_versions,public.form_assignments,public.form_submissions,public.audit_logs,public.record_revisions,
 public.notifications,public.attachments,public.daily_summaries to authenticated;
grant insert,update on public.customers,public.expense_categories,public.sales,public.sale_items,public.payments,public.expenses,
 public.form_submissions to authenticated;
grant insert on public.inventory_movements to authenticated;
grant update on public.notifications to authenticated;
revoke all on public.sync_receipts from anon,authenticated;
revoke all on public.audit_logs from anon,authenticated;
revoke all on public.member_permissions,public.invitations,public.memberships,public.roles,public.role_permissions from anon,authenticated;
grant select on public.sync_receipts to authenticated;

create policy profiles_select_self on public.profiles for select to authenticated using(id=(select auth.uid()));
create policy profiles_update_self on public.profiles for update to authenticated using(id=(select auth.uid())) with check(id=(select auth.uid()));
create policy businesses_select on public.businesses for select to authenticated using(owner_id=(select auth.uid()) or private.active_member(id));
create policy businesses_insert_owner on public.businesses for insert to authenticated with check(owner_id=(select auth.uid()));
create policy businesses_update_owner on public.businesses for update to authenticated using(private.is_owner(id)) with check(private.is_owner(id));
create policy permissions_read on public.permissions for select to authenticated using(true);
create policy roles_read on public.roles for select to authenticated using(is_system or private.is_owner(business_id) or private.active_member(business_id));
create policy role_permissions_read on public.role_permissions for select to authenticated using(exists(select 1 from public.roles r where r.id=role_id and (r.is_system or private.is_owner(r.business_id) or private.active_member(r.business_id))));
create policy memberships_read on public.memberships for select to authenticated using(private.is_owner(business_id) or user_id=(select auth.uid()));
create policy customers_read on public.customers for select to authenticated using(private.is_owner(business_id) or (private.active_member(business_id) and private.can(business_id,'sales.read_all')) or (created_by=(select auth.uid()) and private.can(business_id,'sales.read_own')));
create policy customers_write on public.customers for all to authenticated using(private.is_owner(business_id) or private.can(business_id,'sales.create')) with check(private.is_owner(business_id) or (private.can(business_id,'sales.create') and created_by=(select auth.uid())));
create policy categories_read on public.expense_categories for select to authenticated using(private.is_owner(business_id) or private.active_member(business_id));
create policy categories_write on public.expense_categories for all to authenticated using(private.is_owner(business_id) or private.can(business_id,'settings.manage')) with check(private.is_owner(business_id) or private.can(business_id,'settings.manage'));
create policy sales_read on public.sales for select to authenticated using(private.is_owner(business_id) or (created_by=(select auth.uid()) and private.can(business_id,'sales.read_own')) or private.can(business_id,'sales.read_all'));
create policy sales_insert on public.sales for insert to authenticated with check(created_by=(select auth.uid()) and private.can(business_id,'sales.create'));
create policy sales_update on public.sales for update to authenticated using(private.is_owner(business_id) or private.can(business_id,'sales.correct')) with check(private.is_owner(business_id) or private.can(business_id,'sales.correct'));
create policy sale_items_read on public.sale_items for select to authenticated using(private.is_owner(business_id) or exists(select 1 from public.sales s where s.business_id=business_id and s.id=sale_id and (s.created_by=(select auth.uid()) or private.can(business_id,'sales.read_all'))));
create policy sale_items_insert on public.sale_items for insert to authenticated with check(private.can(business_id,'sales.create') and exists(select 1 from public.sales s where s.business_id=business_id and s.id=sale_id and s.created_by=(select auth.uid())));
create policy payments_read on public.payments for select to authenticated using(private.is_owner(business_id) or (created_by=(select auth.uid())) or private.can(business_id,'sales.read_all'));
create policy payments_insert on public.payments for insert to authenticated with check(created_by=(select auth.uid()) and private.can(business_id,'payments.create'));
create policy expenses_read on public.expenses for select to authenticated using(private.is_owner(business_id) or (created_by=(select auth.uid()) and private.can(business_id,'expenses.read_own')) or private.can(business_id,'expenses.read_all'));
create policy expenses_insert on public.expenses for insert to authenticated with check(created_by=(select auth.uid()) and private.can(business_id,'expenses.create'));
create policy expenses_update on public.expenses for update to authenticated using(private.is_owner(business_id) or private.can(business_id,'sales.correct')) with check(private.is_owner(business_id) or private.can(business_id,'sales.correct'));
create policy adjustments_read on public.financial_adjustments for select to authenticated using(private.is_owner(business_id) or created_by=(select auth.uid()) or private.can(business_id,'sales.read_all'));
create policy module_settings_read on public.module_settings for select to authenticated using(private.is_owner(business_id) or private.active_member(business_id));
create policy module_settings_owner_update on public.module_settings for update to authenticated using(private.is_owner(business_id)) with check(private.is_owner(business_id));
create policy products_read on public.products for select to authenticated using(private.is_owner(business_id) or private.can(business_id,'inventory.read') or private.can(business_id,'inventory.manage'));
create policy products_write on public.products for all to authenticated using(private.is_owner(business_id) or private.can(business_id,'inventory.manage')) with check(private.is_owner(business_id) or private.can(business_id,'inventory.manage'));
create policy inventory_read on public.inventory_movements for select to authenticated using(private.is_owner(business_id) or private.can(business_id,'inventory.read') or private.can(business_id,'inventory.manage'));
create policy inventory_insert on public.inventory_movements for insert to authenticated with check(created_by=(select auth.uid()) and (private.is_owner(business_id) or private.can(business_id,'inventory.manage')));
create policy forms_read on public.form_definitions for select to authenticated using(private.is_owner(business_id) or private.active_member(business_id));
create policy forms_write on public.form_definitions for all to authenticated using(private.is_owner(business_id) or private.can(business_id,'settings.manage')) with check(private.is_owner(business_id) or private.can(business_id,'settings.manage'));
create policy form_versions_read on public.form_versions for select to authenticated using(private.is_owner(business_id) or private.active_member(business_id));
create policy form_versions_write on public.form_versions for insert to authenticated with check(private.is_owner(business_id) or private.can(business_id,'settings.manage'));
create policy assignments_read on public.form_assignments for select to authenticated using(private.is_owner(business_id) or exists(select 1 from public.memberships m where m.id=membership_id and m.user_id=(select auth.uid()) and m.status='active'));
create policy assignments_write on public.form_assignments for all to authenticated using(private.is_owner(business_id) or private.can(business_id,'settings.manage')) with check(private.is_owner(business_id) or private.can(business_id,'settings.manage'));
create policy submissions_read on public.form_submissions for select to authenticated using(private.is_owner(business_id) or created_by=(select auth.uid()) or private.can(business_id,'reports.read'));
create policy submissions_insert on public.form_submissions for insert to authenticated with check(created_by=(select auth.uid()) and private.active_member(business_id) and private.can(business_id,'forms.submit'));
create policy audit_read on public.audit_logs for select to authenticated using(private.is_owner(business_id) or private.can(business_id,'reports.read'));
create policy revisions_read on public.record_revisions for select to authenticated using(private.is_owner(business_id) or private.can(business_id,'reports.read'));
create policy notifications_read on public.notifications for select to authenticated using(recipient_id=(select auth.uid()) or private.is_owner(business_id));
create policy notifications_update_self on public.notifications for update to authenticated using(recipient_id=(select auth.uid())) with check(recipient_id=(select auth.uid()));
create policy attachments_read on public.attachments for select to authenticated using(private.is_owner(business_id) or uploaded_by=(select auth.uid()) or private.can(business_id,'sales.read_all'));
create policy summaries_read on public.daily_summaries for select to authenticated using(private.is_owner(business_id) or private.can(business_id,'reports.read'));
create policy sync_receipts_read on public.sync_receipts for select to authenticated using(actor_id=(select auth.uid()));

-- Owner-only inventory toggle and secure invitation creation/revocation.
create or replace function public.set_inventory_enabled(p_business_id uuid,p_enabled boolean)
returns void language plpgsql security definer set search_path=pg_catalog,public,auth
as $$ begin
 if not private.is_owner(p_business_id) then raise exception 'Owner permission required'; end if;
 insert into public.module_settings(business_id,module_key,enabled,updated_by,updated_at)
 values(p_business_id,'inventory',p_enabled,(select auth.uid()),now())
 on conflict(business_id,module_key) do update set enabled=excluded.enabled,updated_by=excluded.updated_by,updated_at=now();
 insert into public.audit_logs(business_id,actor_id,action,entity_type,entity_id,metadata)
 values(p_business_id,(select auth.uid()),'inventory.toggled','module_settings',p_business_id,jsonb_build_object('enabled',p_enabled));
end $$;

revoke all on function public.create_business(text,text,text,text) from public,anon;
revoke all on function public.set_inventory_enabled(uuid,boolean) from public,anon;
grant execute on function public.create_business(text,text,text,text) to authenticated;
grant execute on function public.set_inventory_enabled(uuid,boolean) to authenticated;
revoke all on function public.handle_new_user() from public,anon,authenticated;

-- Timestamp maintenance.
do $$
declare t text;
begin
 foreach t in array array['profiles','businesses','memberships','customers','sales','products','expenses','form_definitions']
 loop execute format('create trigger %I before update on public.%I for each row execute function public.set_updated_at()',t||'_set_updated_at',t); end loop;
end $$;

commit;
