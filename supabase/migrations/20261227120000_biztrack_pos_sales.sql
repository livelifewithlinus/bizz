-- BizTrack POS: salesperson point-of-sale sale capture.
--
-- Design rules for this migration:
--  * POS sales never validate or deduct recorded stock. Stock is informational
--    and maintained manually by the Owner. Availability is a separate field.
--  * A sale keeps the product name and selling price captured at the time of the
--    sale, so offline sales are not repriced when they synchronise later.
--  * The authenticated business identity is derived from auth.uid(); the client
--    never supplies an employee id, price total or currency.
--  * Repeated delivery of the same mutation id returns the original receipt.
--
-- Additive only: existing tables and RPCs used by the Inventory screen are left
-- intact. Validate in an isolated database before applying to production.

begin;

-- ---------------------------------------------------------------------------
-- 1. Catalogue availability and category
-- ---------------------------------------------------------------------------
alter table biztrack.products
  add column if not exists category text;
alter table biztrack.products
  add column if not exists is_available boolean not null default true;

alter table biztrack.products
  drop constraint if exists products_category_length_chk;
alter table biztrack.products
  add constraint products_category_length_chk
  check (category is null or length(trim(category)) between 1 and 60);

create index if not exists products_business_available_idx
  on biztrack.products(business_id, is_available) where is_active;

-- Stock-tracked sales are the legacy Inventory sales, which deduct stock and
-- therefore restore it on reversal. POS sales are not stock tracked.
alter table biztrack.sales
  add column if not exists inventory_tracked boolean not null default true;

-- Optional M-Pesa reference supplied manually by the salesperson. Never
-- required, never verified against a payment gateway.
alter table biztrack.sale_payment_methods
  add column if not exists payment_reference text;

alter table biztrack.sale_payment_methods
  drop constraint if exists sale_payment_methods_reference_chk;
alter table biztrack.sale_payment_methods
  add constraint sale_payment_methods_reference_chk
  check (
    payment_reference is null
    or (length(trim(payment_reference)) between 1 and 64
        and payment_reference ~ '^[A-Za-z0-9][A-Za-z0-9._/-]*$')
  );

alter table biztrack.sale_payment_methods
  drop constraint if exists sale_payment_methods_cash_reference_chk;
alter table biztrack.sale_payment_methods
  add constraint sale_payment_methods_cash_reference_chk
  check (payment_method = 'mpesa' or payment_reference is null);

-- ---------------------------------------------------------------------------
-- 2. POS product catalogue (never returns cost prices)
-- ---------------------------------------------------------------------------
create or replace function biztrack.pos_list_products(p_business uuid)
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
  updated_at timestamptz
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

  -- Recorded stock is optional informational data. Only roles permitted to
  -- read inventory receive it; it is never a sale gate.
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
           p.updated_at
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

-- ---------------------------------------------------------------------------
-- 3. POS sale posting
-- ---------------------------------------------------------------------------
create or replace function biztrack.pos_post_sale(
  p_business uuid,
  p_mutation_id uuid,
  p_sale_id uuid,
  p_occurred_at timestamptz,
  p_lines jsonb,
  p_payment_method text,
  p_payment_reference text default null
) returns jsonb
language plpgsql security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
declare
  v_payload jsonb;
  v_lines jsonb;
  v_receipt biztrack.sync_receipts%rowtype;
  v_currency text;
  v_total numeric(19,4) := 0;
  v_cost_total numeric(19,4) := 0;
  v_line record;
  v_product biztrack.products%rowtype;
  v_reference text;
  v_snapshot_audit jsonb := '[]'::jsonb;
  v_result jsonb;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not (biztrack_private.is_owner(p_business) or biztrack_private.active_member(p_business)) then
    raise exception 'Workspace access denied';
  end if;
  if not (biztrack_private.is_owner(p_business) or biztrack_private.can(p_business,'sales.create')) then
    raise exception 'Sales creation permission denied';
  end if;
  if coalesce(p_payment_method,'') not in ('cash','mpesa') then
    raise exception 'Choose Cash or M-Pesa to complete the sale';
  end if;
  if p_mutation_id is null or p_sale_id is null or p_occurred_at is null then
    raise exception 'Sale reference and time are required';
  end if;
  if p_occurred_at > now() + interval '24 hours'
     or p_occurred_at < now() - interval '365 days' then
    raise exception 'Sale time is outside the accepted offline window';
  end if;
  if p_lines is null or jsonb_typeof(p_lines) is distinct from 'array'
     or jsonb_array_length(p_lines) < 1 or jsonb_array_length(p_lines) > 100 then
    raise exception 'Invalid sale payload';
  end if;

  if p_payment_method = 'mpesa' then
    v_reference := nullif(trim(coalesce(p_payment_reference,'')), '');
    if v_reference is not null
       and (length(v_reference) > 64
            or v_reference !~ '^[A-Za-z0-9][A-Za-z0-9._/-]*$') then
      raise exception 'M-Pesa reference is invalid';
    end if;
  else
    v_reference := null;
  end if;

  if exists (
    select 1
    from jsonb_to_recordset(p_lines) as x(product_id uuid, name text, quantity numeric, unit_price numeric)
    where x.product_id is null
      or x.name is null or length(trim(x.name)) not between 1 and 160
      or x.quantity is null or x.quantity <= 0 or x.quantity > 100000
      or x.quantity <> trunc(x.quantity)
      or x.unit_price is null or x.unit_price <= 0 or x.unit_price > 1000000000
      or round(x.unit_price, 4) <> x.unit_price
  ) then
    raise exception 'Each sale line needs a product, name, whole quantity and valid price';
  end if;
  if (select count(*) from jsonb_to_recordset(p_lines) as x(product_id uuid))
     <> (select count(distinct x.product_id) from jsonb_to_recordset(p_lines) as x(product_id uuid)) then
    raise exception 'Duplicate product lines are not allowed';
  end if;

  select jsonb_agg(jsonb_build_object(
      'product_id', x.product_id,
      'name', trim(x.name),
      'quantity', x.quantity,
      'unit_price', x.unit_price
    ) order by x.product_id)
  into v_lines
  from jsonb_to_recordset(p_lines) as x(product_id uuid, name text, quantity numeric, unit_price numeric);

  v_payload := jsonb_build_object(
    'business_id', p_business,
    'sale_id', p_sale_id,
    'occurred_at', p_occurred_at,
    'lines', v_lines,
    'payment_method', p_payment_method,
    'payment_reference', v_reference
  );

  perform pg_advisory_xact_lock(hashtextextended(p_business::text || ':' || p_mutation_id::text, 0));
  select * into v_receipt from biztrack.sync_receipts
  where business_id = p_business and mutation_id = p_mutation_id;
  if found then
    if v_receipt.actor_id <> auth.uid() or v_receipt.request_payload is distinct from v_payload then
      raise exception 'Mutation ID reused with different payload';
    end if;
    return v_receipt.result;
  end if;

  if exists (select 1 from biztrack.sales where business_id = p_business and id = p_sale_id) then
    raise exception 'Sale reference already exists';
  end if;

  select currency_code into v_currency from biztrack.businesses
  where id = p_business and status = 'active' for share;
  if not found then raise exception 'Active workspace not found'; end if;

  -- Every product must belong to this workspace. Availability is the only
  -- sale gate: recorded stock is never checked. The captured name and price
  -- stay on the sale even if the Owner edits the product later.
  for v_line in
    select x.product_id, x.name, x.quantity, x.unit_price
    from jsonb_to_recordset(v_lines) as x(product_id uuid, name text, quantity numeric, unit_price numeric)
    order by x.product_id
  loop
    select * into v_product from biztrack.products
    where business_id = p_business and id = v_line.product_id
    for share;
    if not found then
      raise exception 'A product in this sale does not belong to this workspace';
    end if;
    if not v_product.is_active then
      raise exception 'Product "%" is no longer in the catalogue', v_product.name;
    end if;
    if not v_product.is_available then
      raise exception 'Product "%" is marked unavailable', v_product.name;
    end if;
    v_total := v_total + round(v_line.quantity * v_line.unit_price, 4);
    v_cost_total := v_cost_total + round(v_line.quantity * coalesce(v_product.cost_price, 0), 4);
    v_snapshot_audit := v_snapshot_audit || jsonb_build_array(jsonb_build_object(
      'product_id', v_product.id,
      'captured_price', v_line.unit_price,
      'list_price_at_sync', v_product.selling_price
    ));
  end loop;

  insert into biztrack.sales(
    id, business_id, created_by, description, currency_code,
    subtotal, discount_amount, tax_amount, inventory_tracked,
    status, occurred_at, client_record_id
  ) values (
    p_sale_id, p_business, auth.uid(), 'POS sale', v_currency,
    v_total, 0, 0, false,
    'paid', p_occurred_at, p_mutation_id
  );

  for v_line in
    select x.product_id, x.name, x.quantity, x.unit_price
    from jsonb_to_recordset(v_lines) as x(product_id uuid, name text, quantity numeric, unit_price numeric)
    order by x.product_id
  loop
    select * into v_product from biztrack.products
    where business_id = p_business and id = v_line.product_id;
    insert into biztrack.sale_items(
      business_id, sale_id, product_id, description, quantity, unit_price, unit_cost_snapshot
    ) values (
      p_business, p_sale_id, v_product.id, v_line.name, v_line.quantity, v_line.unit_price,
      coalesce(v_product.cost_price, 0)
    );
  end loop;

  insert into biztrack.sale_payment_methods(
    business_id, sale_id, payment_method, payment_reference, created_by
  ) values (
    p_business, p_sale_id, p_payment_method, v_reference, auth.uid()
  );

  v_result := jsonb_build_object(
    'sale_id', p_sale_id,
    'transaction_reference', upper(substr(replace(p_sale_id::text, '-', ''), 1, 8)),
    'business_id', p_business,
    'created_by', auth.uid(),
    'occurred_at', p_occurred_at,
    'currency_code', v_currency,
    'total', v_total,
    'payment_method', p_payment_method,
    'payment_reference', v_reference,
    'line_count', jsonb_array_length(v_lines),
    'status', 'paid',
    'stock_tracked', false
  );

  insert into biztrack.sync_receipts(business_id, mutation_id, actor_id, entity_id, request_payload, result)
  values (p_business, p_mutation_id, auth.uid(), p_sale_id, v_payload, v_result);
  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id, metadata)
  values (p_business, auth.uid(), 'pos_sale.posted', 'sale', p_sale_id,
    jsonb_build_object(
      'transaction_reference', v_result->>'transaction_reference',
      'payment_method', p_payment_method,
      'total', v_total,
      'gross_profit', v_total - v_cost_total,
      'price_snapshots', v_snapshot_audit
    ));
  return v_result;
end
$$;

-- ---------------------------------------------------------------------------
-- 4. Owner catalogue controls: category and availability only
-- ---------------------------------------------------------------------------
create or replace function biztrack.pos_update_product_settings(
  p_business uuid,
  p_product uuid,
  p_category text,
  p_available boolean
) returns jsonb
language plpgsql security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
declare
  v_before biztrack.products%rowtype;
  v_category text;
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
  v_category := nullif(trim(coalesce(p_category,'')), '');
  if v_category is not null and length(v_category) > 60 then
    raise exception 'Category is too long';
  end if;

  select * into v_before from biztrack.products
  where business_id = p_business and id = p_product for update;
  if not found then raise exception 'Product not found'; end if;

  update biztrack.products
  set category = v_category, is_available = p_available, updated_at = now()
  where business_id = p_business and id = p_product;

  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id, metadata)
  values (p_business, auth.uid(), 'product.availability_updated', 'product', p_product,
    jsonb_build_object(
      'category_before', v_before.category,
      'category_after', v_category,
      'available_before', v_before.is_available,
      'available_after', p_available
    ));

  return jsonb_build_object(
    'product_id', p_product,
    'category', v_category,
    'is_available', p_available
  );
end
$$;

-- ---------------------------------------------------------------------------
-- 5. Reversal: POS sales did not deduct stock, so never restore phantom stock
-- ---------------------------------------------------------------------------
create or replace function biztrack.reverse_product_sale(
  p_business uuid, p_sale uuid, p_mutation_id uuid, p_reason text
) returns jsonb
language plpgsql security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
declare
  v_sale biztrack.sales%rowtype;
  v_receipt biztrack.sync_receipts%rowtype;
  v_payload jsonb;
  v_result jsonb;
  v_reversal_id uuid;
  v_line record;
  v_stock_tracked boolean;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not (biztrack_private.is_owner(p_business)
    or biztrack_private.can(p_business,'sales.correct')
    or biztrack_private.can(p_business,'sales.reverse')) then
    raise exception 'Sales correction permission denied';
  end if;
  if p_mutation_id is null or p_sale is null or length(trim(coalesce(p_reason,''))) not between 1 and 500 then
    raise exception 'A sale and reversal reason are required';
  end if;
  if not exists (select 1 from biztrack.module_settings
    where business_id = p_business and module_key = 'inventory' and enabled) then
    raise exception 'Inventory module is disabled for this business';
  end if;

  v_payload := jsonb_build_object('business_id', p_business, 'sale_id', p_sale, 'reason', trim(p_reason));
  perform pg_advisory_xact_lock(hashtextextended(p_business::text || ':' || p_mutation_id::text,0));
  select * into v_receipt from biztrack.sync_receipts
  where business_id = p_business and mutation_id = p_mutation_id;
  if found then
    if v_receipt.actor_id <> auth.uid() or v_receipt.request_payload is distinct from v_payload then
      raise exception 'Mutation ID reused with different payload';
    end if;
    return v_receipt.result;
  end if;

  select * into v_sale from biztrack.sales
  where business_id = p_business and id = p_sale for update;
  if not found or v_sale.status = 'voided' then raise exception 'Posted product sale not found'; end if;
  if v_sale.status not in ('paid','partially_paid','open') then raise exception 'Sale cannot be reversed'; end if;
  if not exists (select 1 from biztrack.sale_items
    where business_id = p_business and sale_id = p_sale and product_id is not null) then
    raise exception 'Sale has no product lines to reverse';
  end if;

  v_stock_tracked := v_sale.inventory_tracked;

  insert into biztrack.financial_adjustments(
    business_id, original_sale_id, created_by, amount, reason, client_record_id
  ) values (
    p_business, p_sale, auth.uid(), greatest(v_sale.total_amount,0), trim(p_reason), p_mutation_id
  ) returning id into v_reversal_id;

  if v_stock_tracked then
    for v_line in
      select product_id, sum(quantity)::numeric(19,4) as quantity
      from biztrack.sale_items
      where business_id = p_business and sale_id = p_sale and product_id is not null
      group by product_id order by product_id
    loop
      perform 1 from biztrack.products
      where business_id = p_business and id = v_line.product_id for update;
      if not found then raise exception 'Sale product no longer exists'; end if;
      insert into biztrack.inventory_movements(
        business_id, product_id, created_by, movement_type, quantity, reference, notes, client_record_id, occurred_at
      ) values (
        p_business, v_line.product_id, auth.uid(), 'returned', v_line.quantity,
        'Reversal ' || v_reversal_id::text, trim(p_reason), gen_random_uuid(), now()
      );
    end loop;
  end if;

  update biztrack.sales set status = 'voided', updated_at = now()
  where business_id = p_business and id = p_sale;

  v_result := jsonb_build_object('reversal_id', v_reversal_id, 'sale_id', p_sale,
    'business_id', p_business, 'status', 'voided',
    'stock_restored', v_stock_tracked,
    'restored_lines', case when v_stock_tracked then
      (select count(*) from biztrack.sale_items where business_id = p_business and sale_id = p_sale and product_id is not null)
      else 0 end,
    'restored_quantity', case when v_stock_tracked then
      (select coalesce(sum(quantity),0) from biztrack.sale_items
        where business_id = p_business and sale_id = p_sale and product_id is not null)
      else 0 end);
  insert into biztrack.sync_receipts(business_id, mutation_id, actor_id, entity_id, request_payload, result)
  values (p_business, p_mutation_id, auth.uid(), v_reversal_id, v_payload, v_result);
  insert into biztrack.audit_logs(business_id, actor_id, action, entity_type, entity_id, metadata)
  values (p_business, auth.uid(), 'product_sale.reversed', 'sale', p_sale,
    v_result || jsonb_build_object('reason', trim(p_reason)));
  return v_result;
end
$$;

-- ---------------------------------------------------------------------------
-- 6. Function grants
-- ---------------------------------------------------------------------------
revoke all on function biztrack.pos_list_products(uuid),
  biztrack.pos_post_sale(uuid,uuid,uuid,timestamptz,jsonb,text,text),
  biztrack.pos_update_product_settings(uuid,uuid,text,boolean) from public, anon;
grant execute on function biztrack.pos_list_products(uuid),
  biztrack.pos_post_sale(uuid,uuid,uuid,timestamptz,jsonb,text,text),
  biztrack.pos_update_product_settings(uuid,uuid,text,boolean) to authenticated;

commit;
