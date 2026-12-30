-- BizTrack: product pictures, catalogue editing, workspace details and the
-- developer System Studio (brand, colours and feature switches edited without
-- touching code).
--
-- Design rules:
--  * Every write goes through a SECURITY DEFINER RPC with a pinned search_path
--    and an explicit caller check. Tables stay without direct write grants.
--  * Product pictures live in the public `product-images` Storage bucket. Only
--    accounts that may edit the catalogue (Owner, products.edit,
--    inventory.manage) can upload, replace or delete files inside their
--    workspace folder.
--  * System appearance is readable by anyone (it styles the sign-in screen) but
--    only an active platform DEVELOPER can change it.
--  * Developer status alone still grants no workspace financial data. The
--    studio only lists non-financial workspace details and edits name/currency.
--  * Additive only: existing RPCs used by POS, inventory and roles stay intact.

begin;

-- ---------------------------------------------------------------------------
-- 1. Product picture column
-- ---------------------------------------------------------------------------
alter table biztrack.products
  add column if not exists image_url text;

alter table biztrack.products
  drop constraint if exists products_image_url_chk;
alter table biztrack.products
  add constraint products_image_url_chk
  check (
    image_url is null
    or (length(image_url) between 12 and 500 and image_url ~ '^https://[^\s"<>]+$')
  );

-- ---------------------------------------------------------------------------
-- 2. POS catalogue now returns the product picture
-- ---------------------------------------------------------------------------
drop function if exists biztrack.pos_list_products(uuid);

create function biztrack.pos_list_products(p_business uuid)
returns table(
  id uuid,
  name text,
  sku text,
  unit text,
  category text,
  selling_price numeric,
  stock_on_hand numeric,
  is_active boolean,
  is_available boolean,
  updated_at timestamptz,
  image_url text
)
language plpgsql stable security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
declare
  v_show_stock boolean;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not (biztrack_private.is_owner(p_business) or biztrack_private.active_member(p_business)) then
    raise exception 'Workspace access denied';
  end if;
  if not (biztrack_private.is_owner(p_business)
    or biztrack_private.can(p_business,'sales.create')
    or biztrack_private.can(p_business,'products.read')
    or biztrack_private.can(p_business,'inventory.read')
    or biztrack_private.can(p_business,'inventory.manage')) then
    raise exception 'Product read permission denied';
  end if;

  v_show_stock := biztrack_private.is_owner(p_business)
    or biztrack_private.can(p_business,'inventory.read')
    or biztrack_private.can(p_business,'inventory.manage')
    or biztrack_private.can(p_business,'reports.costs.read');

  return query
    select p.id,
           p.name,
           p.sku,
           p.unit,
           p.category,
           p.selling_price,
           case when v_show_stock
             then coalesce(stock.total, 0)::numeric(19,4)
             else null::numeric
           end as stock_on_hand,
           p.is_active,
           p.is_available,
           p.updated_at,
           p.image_url
    from biztrack.products p
    left join lateral (
      select sum(im.quantity) as total
      from biztrack.inventory_movements im
      where im.business_id = p.business_id and im.product_id = p.id
    ) stock on true
    where p.business_id = p_business
      and p.is_active
    order by (p.category is null), p.category, p.name;
end
$$;

revoke all on function biztrack.pos_list_products(uuid) from public, anon;
grant execute on function biztrack.pos_list_products(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 3. Owner / catalogue manager: edit full product details + picture
-- ---------------------------------------------------------------------------
create or replace function biztrack.pos_save_product(
  p_business uuid,
  p_product uuid,
  p_name text,
  p_sku text,
  p_unit text,
  p_category text,
  p_selling_price numeric,
  p_image_url text,
  p_available boolean
) returns jsonb
language plpgsql security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
declare
  v_before biztrack.products%rowtype;
  v_name text;
  v_sku text;
  v_unit text;
  v_category text;
  v_image text;
  v_price numeric(19,4);
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not (biztrack_private.is_owner(p_business)
    or biztrack_private.can(p_business,'products.edit')
    or biztrack_private.can(p_business,'inventory.manage')) then
    raise exception 'Product edit permission denied';
  end if;
  if p_product is null or p_available is null then
    raise exception 'Product and availability are required';
  end if;

  v_name := trim(coalesce(p_name,''));
  if length(v_name) not between 1 and 160 then
    raise exception 'A product name between 1 and 160 characters is required';
  end if;

  v_sku := nullif(trim(coalesce(p_sku,'')), '');
  if v_sku is not null and length(v_sku) > 80 then
    raise exception 'SKU is too long';
  end if;

  v_unit := coalesce(nullif(trim(coalesce(p_unit,'')), ''), 'item');
  if length(v_unit) > 32 then
    raise exception 'Unit is too long';
  end if;

  v_category := nullif(trim(coalesce(p_category,'')), '');
  if v_category is not null and length(v_category) > 60 then
    raise exception 'Category is too long';
  end if;

  if p_selling_price is null or p_selling_price <= 0 or p_selling_price > 1000000000 then
    raise exception 'A selling price above zero is required';
  end if;
  v_price := round(p_selling_price, 4);

  v_image := nullif(trim(coalesce(p_image_url,'')), '');
  if v_image is not null and (
    length(v_image) > 500
    or v_image !~ '^https://[^\s"<>]+$'
  ) then
    raise exception 'The picture link must be a valid https address';
  end if;

  select * into v_before from biztrack.products
  where business_id = p_business and id = p_product for update;
  if not found then raise exception 'Product not found'; end if;

  update biztrack.products
  set name = v_name,
      sku = v_sku,
      unit = v_unit,
      category = v_category,
      selling_price = v_price,
      image_url = v_image,
      is_available = p_available,
      updated_at = now()
  where business_id = p_business and id = p_product;

  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id, metadata)
  values (p_business, auth.uid(), 'product.details_updated', 'product', p_product,
    jsonb_build_object(
      'name_before', v_before.name,
      'name_after', v_name,
      'price_before', v_before.selling_price,
      'price_after', v_price,
      'category_before', v_before.category,
      'category_after', v_category,
      'available_before', v_before.is_available,
      'available_after', p_available,
      'picture_changed', v_before.image_url is distinct from v_image
    ));

  return jsonb_build_object(
    'product_id', p_product,
    'name', v_name,
    'sku', v_sku,
    'unit', v_unit,
    'category', v_category,
    'selling_price', v_price,
    'image_url', v_image,
    'is_available', p_available,
    'updated_at', now()
  );
end
$$;

revoke all on function biztrack.pos_save_product(uuid, uuid, text, text, text, text, numeric, text, boolean) from public, anon;
grant execute on function biztrack.pos_save_product(uuid, uuid, text, text, text, text, numeric, text, boolean) to authenticated;

-- ---------------------------------------------------------------------------
-- 4. Product picture Storage bucket + workspace-folder policies
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('product-images', 'product-images', true, 2097152, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update
  set public = true,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- Files are stored as <business_id>/<product_id>-<timestamp>.<ext>. The helper
-- safely parses the first folder and checks catalogue edit rights for it.
create or replace function biztrack_private.can_manage_catalogue_path(p_business text)
returns boolean
language plpgsql stable security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
declare
  v_business uuid;
begin
  if auth.uid() is null or p_business is null then return false; end if;
  begin
    v_business := p_business::uuid;
  exception when others then
    return false;
  end;
  return biztrack_private.is_owner(v_business)
    or biztrack_private.can(v_business, 'products.edit')
    or biztrack_private.can(v_business, 'inventory.manage');
end
$$;

revoke all on function biztrack_private.can_manage_catalogue_path(text) from public, anon;
grant execute on function biztrack_private.can_manage_catalogue_path(text) to authenticated;

drop policy if exists "catalogue pictures insert" on storage.objects;
create policy "catalogue pictures insert" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'product-images'
    and biztrack_private.can_manage_catalogue_path((storage.foldername(name))[1])
  );

drop policy if exists "catalogue pictures update" on storage.objects;
create policy "catalogue pictures update" on storage.objects
  for update to authenticated
  using (
    bucket_id = 'product-images'
    and biztrack_private.can_manage_catalogue_path((storage.foldername(name))[1])
  )
  with check (
    bucket_id = 'product-images'
    and biztrack_private.can_manage_catalogue_path((storage.foldername(name))[1])
  );

drop policy if exists "catalogue pictures delete" on storage.objects;
create policy "catalogue pictures delete" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'product-images'
    and biztrack_private.can_manage_catalogue_path((storage.foldername(name))[1])
  );

-- ---------------------------------------------------------------------------
-- 5. System appearance settings (read publicly, written by Developer only)
-- ---------------------------------------------------------------------------
create table if not exists biztrack.system_settings (
  key text primary key check (key in ('appearance')),
  value jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id) on delete set null
);

alter table biztrack.system_settings enable row level security;
revoke all on biztrack.system_settings from public, anon, authenticated;

create or replace function biztrack.get_system_settings()
returns jsonb
language sql stable security definer
set search_path = pg_catalog, biztrack
as $$
  select coalesce(
    (select value from biztrack.system_settings where key = 'appearance'),
    '{}'::jsonb
  )
$$;

revoke all on function biztrack.get_system_settings() from public;
grant execute on function biztrack.get_system_settings() to anon, authenticated;

create or replace function biztrack.developer_save_system_settings(p_settings jsonb)
returns jsonb
language plpgsql security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
declare
  v_clean jsonb := '{}'::jsonb;
  v_brand_in jsonb;
  v_theme_in jsonb;
  v_features_in jsonb;
  v_brand jsonb := '{}'::jsonb;
  v_theme jsonb := '{}'::jsonb;
  v_features jsonb := '{}'::jsonb;
  v_text text;
  v_value text;
  v_key text;
  v_colors text[] := array['primary','primary_strong','sidebar','accent','canvas','surface','ink','muted','line'];
  v_features_whitelist text[] := array['pos','mpesa','inventory'];
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not biztrack_private.is_developer() then
    raise exception 'Developer role required';
  end if;
  if p_settings is null or jsonb_typeof(p_settings) is distinct from 'object' then
    raise exception 'Settings payload must be an object';
  end if;

  -- Build each nested object first: jsonb_set never creates intermediate keys.
  -- Brand copy
  v_brand_in := coalesce(p_settings->'brand', '{}'::jsonb);
  if jsonb_typeof(v_brand_in) is distinct from 'object' then
    raise exception 'Brand settings must be an object';
  end if;

  v_text := nullif(trim(coalesce(v_brand_in->>'app_name','')), '');
  if v_text is not null then
    if length(v_text) > 40 then raise exception 'App name is too long'; end if;
    v_brand := v_brand || jsonb_build_object('app_name', v_text);
  end if;

  v_text := nullif(trim(coalesce(v_brand_in->>'tagline','')), '');
  if v_text is not null then
    if length(v_text) > 90 then raise exception 'Tagline is too long'; end if;
    v_brand := v_brand || jsonb_build_object('tagline', v_text);
  end if;

  v_text := nullif(trim(coalesce(v_brand_in->>'pos_footer','')), '');
  if v_text is not null then
    if length(v_text) > 160 then raise exception 'POS footer is too long'; end if;
    v_brand := v_brand || jsonb_build_object('pos_footer', v_text);
  end if;

  -- Theme colours (strict #RRGGBB only)
  v_theme_in := coalesce(p_settings->'theme', '{}'::jsonb);
  if jsonb_typeof(v_theme_in) is distinct from 'object' then
    raise exception 'Theme settings must be an object';
  end if;
  foreach v_key in array v_colors loop
    v_value := nullif(trim(coalesce(v_theme_in->>v_key,'')), '');
    if v_value is not null then
      if v_value !~ '^#[0-9a-fA-F]{6}$' then
        raise exception 'Colour "%" must be a #RRGGBB hex value', v_key;
      end if;
      v_theme := v_theme || jsonb_build_object(v_key, lower(v_value));
    end if;
  end loop;

  -- Feature switches
  v_features_in := coalesce(p_settings->'features', '{}'::jsonb);
  if jsonb_typeof(v_features_in) is distinct from 'object' then
    raise exception 'Feature settings must be an object';
  end if;
  foreach v_key in array v_features_whitelist loop
    if v_features_in ? v_key then
      if jsonb_typeof(v_features_in->v_key) is distinct from 'boolean' then
        raise exception 'Feature "%" must be true or false', v_key;
      end if;
      v_features := v_features || jsonb_build_object(v_key, v_features_in->v_key);
    end if;
  end loop;

  if v_brand <> '{}'::jsonb then v_clean := v_clean || jsonb_build_object('brand', v_brand); end if;
  if v_theme <> '{}'::jsonb then v_clean := v_clean || jsonb_build_object('theme', v_theme); end if;
  if v_features <> '{}'::jsonb then v_clean := v_clean || jsonb_build_object('features', v_features); end if;

  insert into biztrack.system_settings(key, value, updated_at, updated_by)
  values ('appearance', v_clean, now(), auth.uid())
  on conflict (key) do update
    set value = excluded.value,
        updated_at = now(),
        updated_by = excluded.updated_by;

  insert into biztrack_private.platform_audit_log(actor_id, action, metadata)
  values (auth.uid(), 'system.settings_updated', jsonb_build_object('settings', v_clean));

  return v_clean;
end
$$;

revoke all on function biztrack.developer_save_system_settings(jsonb) from public, anon;
grant execute on function biztrack.developer_save_system_settings(jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 6. Owner: edit workspace details (name, currency)
-- ---------------------------------------------------------------------------
create or replace function biztrack.update_workspace_details(
  p_business uuid, p_name text, p_currency text
) returns jsonb
language plpgsql security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
declare
  v_name text := trim(coalesce(p_name,''));
  v_currency text := upper(trim(coalesce(p_currency,'')));
  v_allowed text[] := array['KES','USD','GBP','EUR','NGN','ZAR','TZS','UGX','RWF','EGP','INR','AED','CAD','AUD'];
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not (biztrack_private.is_owner(p_business) or biztrack_private.can(p_business,'settings.manage')) then
    raise exception 'Workspace settings permission denied';
  end if;
  if length(v_name) not between 1 and 120 then
    raise exception 'A workspace name between 1 and 120 characters is required';
  end if;
  if not (v_currency = any(v_allowed)) then
    raise exception 'Choose a supported currency';
  end if;

  update biztrack.businesses
  set name = v_name, currency_code = v_currency, updated_at = now()
  where id = p_business and status <> 'archived';
  if not found then raise exception 'Workspace not found'; end if;

  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id, metadata)
  values (p_business, auth.uid(), 'workspace.details_updated', 'business', p_business,
    jsonb_build_object('name', v_name, 'currency_code', v_currency));

  return jsonb_build_object('id', p_business, 'name', v_name, 'currency_code', v_currency);
end
$$;

revoke all on function biztrack.update_workspace_details(uuid, text, text) from public, anon;
grant execute on function biztrack.update_workspace_details(uuid, text, text) to authenticated;

-- ---------------------------------------------------------------------------
-- 7. Developer: list and update workspace details (no financial data)
-- ---------------------------------------------------------------------------
create or replace function biztrack.developer_list_workspaces()
returns table(
  id uuid, name text, currency_code text, status text,
  member_count integer, created_at timestamptz, updated_at timestamptz
)
language plpgsql stable security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
begin
  if auth.uid() is null or not biztrack_private.is_developer() then
    raise exception 'Developer role required';
  end if;
  return query
    select b.id, b.name, b.currency_code, b.status,
      (select count(*)::integer from biztrack.memberships m
        where m.business_id = b.id and m.status = 'active'),
      b.created_at, b.updated_at
    from biztrack.businesses b
    order by b.created_at;
end
$$;

revoke all on function biztrack.developer_list_workspaces() from public, anon;
grant execute on function biztrack.developer_list_workspaces() to authenticated;

create or replace function biztrack.developer_update_workspace(
  p_business uuid, p_name text, p_currency text
) returns jsonb
language plpgsql security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
declare
  v_name text := trim(coalesce(p_name,''));
  v_currency text := upper(trim(coalesce(p_currency,'')));
  v_allowed text[] := array['KES','USD','GBP','EUR','NGN','ZAR','TZS','UGX','RWF','EGP','INR','AED','CAD','AUD'];
  v_before biztrack.businesses%rowtype;
begin
  if auth.uid() is null or not biztrack_private.is_developer() then
    raise exception 'Developer role required';
  end if;
  if length(v_name) not between 1 and 120 then
    raise exception 'A workspace name between 1 and 120 characters is required';
  end if;
  if not (v_currency = any(v_allowed)) then
    raise exception 'Choose a supported currency';
  end if;

  select * into v_before from biztrack.businesses where id = p_business for update;
  if not found then raise exception 'Workspace not found'; end if;

  update biztrack.businesses
  set name = v_name, currency_code = v_currency, updated_at = now()
  where id = p_business;

  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id, metadata)
  values (p_business, auth.uid(), 'developer.workspace_updated', 'business', p_business,
    jsonb_build_object('name_before', v_before.name, 'name_after', v_name,
      'currency_before', v_before.currency_code, 'currency_after', v_currency));
  insert into biztrack_private.platform_audit_log(actor_id, action, metadata)
  values (auth.uid(), 'system.workspace_updated',
    jsonb_build_object('business_id', p_business, 'name', v_name, 'currency_code', v_currency));

  return jsonb_build_object('id', p_business, 'name', v_name, 'currency_code', v_currency);
end
$$;

revoke all on function biztrack.developer_update_workspace(uuid, text, text) from public, anon;
grant execute on function biztrack.developer_update_workspace(uuid, text, text) to authenticated;

commit;
