-- BizTrack Phase 2: tenant-safe product catalogue, transactional sales, stock ledger and analytics.
-- This migration is for isolated validation first. Do not apply to the shared production project.
begin;

alter table biztrack.sale_items
  add column if not exists unit_cost_snapshot numeric(19,4) not null default 0
  check (unit_cost_snapshot >= 0);

create index if not exists inventory_movements_business_product_idx
  on biztrack.inventory_movements(business_id, product_id, occurred_at desc);

create or replace function biztrack.create_product(
  p_business uuid,
  p_mutation_id uuid,
  p_product_id uuid,
  p_name text,
  p_sku text default null,
  p_unit text default 'item',
  p_selling_price numeric default null,
  p_cost_price numeric default null,
  p_opening_stock numeric default 0
) returns uuid
language plpgsql security definer
set search_path=pg_catalog,biztrack,biztrack_private,auth
as $$
declare v_payload jsonb; v_receipt biztrack.sync_receipts%rowtype; v_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not (biztrack_private.is_owner(p_business) or biztrack_private.can(p_business,'inventory.manage')) then
    raise exception 'Product management permission denied';
  end if;
  if not exists(select 1 from biztrack.module_settings where business_id=p_business and module_key='inventory' and enabled) then
    raise exception 'Inventory module is disabled for this business';
  end if;
  if p_mutation_id is null or p_product_id is null
     or length(trim(coalesce(p_name,''))) not between 1 and 160
     or length(trim(coalesce(p_unit,''))) not between 1 and 32
     or p_selling_price is null or p_selling_price <= 0
     or p_cost_price is null or p_cost_price < 0
     or p_opening_stock is null or p_opening_stock < 0 then
    raise exception 'Invalid product details';
  end if;
  v_payload:=jsonb_build_object('business_id',p_business,'product_id',p_product_id,
    'name',trim(p_name),'sku',nullif(trim(p_sku),''),'unit',trim(p_unit),
    'selling_price',p_selling_price,'cost_price',p_cost_price,'opening_stock',p_opening_stock);
  perform pg_advisory_xact_lock(hashtextextended(p_business::text||':'||p_mutation_id::text,0));
  select * into v_receipt from biztrack.sync_receipts where business_id=p_business and mutation_id=p_mutation_id;
  if found then
    if v_receipt.actor_id<>auth.uid() or v_receipt.request_payload is distinct from v_payload then
      raise exception 'Mutation ID reused with different payload';
    end if;
    return (v_receipt.result->>'product_id')::uuid;
  end if;
  insert into biztrack.products(id,business_id,name,sku,unit,selling_price,cost_price)
  values(p_product_id,p_business,trim(p_name),nullif(trim(p_sku),''),trim(p_unit),p_selling_price,p_cost_price)
  returning id into v_id;
  if p_opening_stock > 0 then
    insert into biztrack.inventory_movements(business_id,product_id,created_by,movement_type,quantity,reference,client_record_id)
    values(p_business,v_id,auth.uid(),'received',p_opening_stock,'Opening stock',p_mutation_id);
  end if;
  insert into biztrack.sync_receipts(business_id,mutation_id,actor_id,entity_id,request_payload,result)
  values(p_business,p_mutation_id,auth.uid(),v_id,v_payload,jsonb_build_object('product_id',v_id));
  insert into biztrack.audit_logs(business_id,actor_id,action,entity_type,entity_id,metadata)
  values(p_business,auth.uid(),'product.created','product',v_id,jsonb_build_object('opening_stock',p_opening_stock));
  return v_id;
end $$;

create or replace function biztrack.list_sales_products(p_business uuid)
returns table(
  id uuid, name text, sku text, unit text, selling_price numeric,
  cost_price numeric, stock_on_hand numeric, is_active boolean
)
language plpgsql stable security definer
set search_path=pg_catalog,biztrack,biztrack_private,auth
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not (biztrack_private.is_owner(p_business) or biztrack_private.active_member(p_business)) then
    raise exception 'Workspace access denied';
  end if;
  if not (biztrack_private.is_owner(p_business) or biztrack_private.can(p_business,'sales.create')
          or biztrack_private.can(p_business,'inventory.read')
          or biztrack_private.can(p_business,'inventory.manage')) then
    raise exception 'Product read permission denied';
  end if;
  return query
    select p.id,p.name,p.sku,p.unit,p.selling_price,
      case when biztrack_private.is_owner(p_business) or biztrack_private.can(p_business,'inventory.manage') then p.cost_price else null end,
      coalesce(sum(im.quantity),0)::numeric(19,4),p.is_active
    from biztrack.products p
    left join biztrack.inventory_movements im
      on im.business_id=p.business_id and im.product_id=p.id
    where p.business_id=p_business
    group by p.id
    order by p.name;
end $$;

create or replace function biztrack.post_product_sale(
  p_business uuid,
  p_mutation_id uuid,
  p_occurred_at timestamptz,
  p_lines jsonb,
  p_description text default 'Product sale'
) returns jsonb
language plpgsql security definer
set search_path=pg_catalog,biztrack,biztrack_private,auth
as $$
declare
  v_payload jsonb;
  v_receipt biztrack.sync_receipts%rowtype;
  v_sale uuid;
  v_currency text;
  v_total numeric(19,4):=0;
  v_profit numeric(19,4):=0;
  v_line record;
  v_product biztrack.products%rowtype;
  v_qty numeric(19,4);
  v_line_total numeric(19,4);
  v_stock numeric(19,4);
  v_result jsonb;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not (biztrack_private.is_owner(p_business) or biztrack_private.active_member(p_business)) then
    raise exception 'Workspace access denied';
  end if;
  if not (biztrack_private.is_owner(p_business) or biztrack_private.can(p_business,'sales.create')) then
    raise exception 'Sales creation permission denied';
  end if;
  if not exists(select 1 from biztrack.module_settings where business_id=p_business and module_key='inventory' and enabled) then
    raise exception 'Inventory module is disabled for this business';
  end if;
  if p_mutation_id is null or p_occurred_at is null or p_lines is null or jsonb_typeof(p_lines) is distinct from 'array'
     or jsonb_array_length(p_lines)=0 or jsonb_array_length(p_lines)>100 then
    raise exception 'Invalid sale payload';
  end if;
  if exists(
    select 1 from jsonb_to_recordset(p_lines) as x(product_id uuid,quantity numeric)
    where x.product_id is null or x.quantity is null or x.quantity<=0
  ) then raise exception 'Each sale line needs a product and positive quantity'; end if;
  if (select count(*) from jsonb_to_recordset(p_lines) as x(product_id uuid,quantity numeric))
     <> (select count(distinct x.product_id) from jsonb_to_recordset(p_lines) as x(product_id uuid,quantity numeric)) then
    raise exception 'Duplicate product lines are not allowed';
  end if;

  v_payload:=jsonb_build_object('business_id',p_business,'occurred_at',p_occurred_at,
    'lines',p_lines,'description',coalesce(p_description,'Product sale'));
  perform pg_advisory_xact_lock(hashtextextended(p_business::text||':'||p_mutation_id::text,0));
  select * into v_receipt from biztrack.sync_receipts
    where business_id=p_business and mutation_id=p_mutation_id;
  if found then
    if v_receipt.actor_id<>auth.uid() or v_receipt.request_payload is distinct from v_payload then
      raise exception 'Mutation ID reused with different payload';
    end if;
    return v_receipt.result;
  end if;

  select currency_code into v_currency from biztrack.businesses
    where id=p_business and status='active' for share;
  if not found then raise exception 'Active workspace not found'; end if;

  -- Lock products in deterministic UUID order to prevent overselling under concurrent requests.
  for v_line in
    select x.product_id,x.quantity
    from jsonb_to_recordset(p_lines) as x(product_id uuid,quantity numeric)
    order by x.product_id
  loop
    select * into v_product from biztrack.products
      where business_id=p_business and id=v_line.product_id and is_active
      for update;
    if not found then raise exception 'Product unavailable'; end if;
    if v_product.selling_price is null or v_product.cost_price is null then
      raise exception 'Product pricing is incomplete';
    end if;
    v_qty:=v_line.quantity;
    select coalesce(sum(quantity),0) into v_stock from biztrack.inventory_movements
      where business_id=p_business and product_id=v_product.id;
    if v_stock < v_qty then raise exception 'Insufficient stock for %',v_product.name; end if;
    v_line_total:=round(v_qty*v_product.selling_price,4);
    v_total:=v_total+v_line_total;
    v_profit:=v_profit+round(v_qty*(v_product.selling_price-v_product.cost_price),4);
  end loop;

  insert into biztrack.sales(business_id,created_by,description,currency_code,subtotal,discount_amount,tax_amount,status,occurred_at,client_record_id)
  values(p_business,auth.uid(),left(coalesce(nullif(trim(p_description),''),'Product sale'),200),
    v_currency,v_total,0,0,'paid',p_occurred_at,p_mutation_id)
  returning id into v_sale;

  for v_line in
    select x.product_id,x.quantity
    from jsonb_to_recordset(p_lines) as x(product_id uuid,quantity numeric)
    order by x.product_id
  loop
    select * into v_product from biztrack.products
      where business_id=p_business and id=v_line.product_id and is_active;
    v_qty:=v_line.quantity;
    insert into biztrack.sale_items(business_id,sale_id,product_id,description,quantity,unit_price,unit_cost_snapshot)
    values(p_business,v_sale,v_product.id,v_product.name,v_qty,v_product.selling_price,v_product.cost_price);
    insert into biztrack.inventory_movements(business_id,product_id,created_by,movement_type,quantity,reference,client_record_id,occurred_at)
    values(p_business,v_product.id,auth.uid(),'sold',-v_qty,'Sale '||v_sale::text,
      gen_random_uuid(),p_occurred_at);
  end loop;

  v_result:=jsonb_build_object('sale_id',v_sale,'business_id',p_business,'created_by',auth.uid(),
    'occurred_at',p_occurred_at,'currency_code',v_currency,'revenue',v_total,'gross_profit',v_profit,
    'line_count',jsonb_array_length(p_lines),'status','paid');
  insert into biztrack.sync_receipts(business_id,mutation_id,actor_id,entity_id,request_payload,result)
  values(p_business,p_mutation_id,auth.uid(),v_sale,v_payload,v_result);
  insert into biztrack.audit_logs(business_id,actor_id,action,entity_type,entity_id,metadata)
  values(p_business,auth.uid(),'product_sale.posted','sale',v_sale,v_result);
  return v_result;
end $$;

create or replace function biztrack.product_sales_analytics(
  p_business uuid,p_from date,p_to date
) returns jsonb
language plpgsql stable security definer
set search_path=pg_catalog,biztrack,biztrack_private,auth
as $$
declare
  v_timezone text;
  v_all boolean;
  v_result jsonb;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_from is null or p_to is null or p_to<p_from or p_to-p_from>366 then
    raise exception 'Invalid analytics date range (maximum 367 days)';
  end if;
  if not (biztrack_private.is_owner(p_business) or biztrack_private.active_member(p_business)) then
    raise exception 'Workspace access denied';
  end if;
  if not (biztrack_private.is_owner(p_business) or biztrack_private.can(p_business,'reports.read')
          or biztrack_private.can(p_business,'sales.read_own') or biztrack_private.can(p_business,'sales.read_all')) then
    raise exception 'Sales report permission denied';
  end if;
  select timezone into v_timezone from biztrack.businesses where id=p_business and status='active';
  if not found then raise exception 'Active workspace not found'; end if;
  v_all:=biztrack_private.is_owner(p_business) or biztrack_private.can(p_business,'sales.read_all')
    or biztrack_private.can(p_business,'reports.read');
  with line_data as (
    select (s.occurred_at at time zone v_timezone)::date as sale_date,
      s.id as sale_id,s.created_by,si.quantity,si.unit_price,si.unit_cost_snapshot,
      si.line_total
    from biztrack.sales s join biztrack.sale_items si
      on si.business_id=s.business_id and si.sale_id=s.id
    where s.business_id=p_business and s.status<>'voided'
      and s.occurred_at >= (p_from::timestamp at time zone v_timezone)
      and s.occurred_at < ((p_to+1)::timestamp at time zone v_timezone)
      and (v_all or s.created_by=auth.uid())
  ), daily as (
    select sale_date,sum(line_total) revenue,
      sum(quantity*(unit_price-unit_cost_snapshot)) gross_profit,
      count(distinct sale_id) sales_count
    from line_data group by sale_date order by sale_date
  )
  select jsonb_build_object(
    'from',p_from,'to',p_to,'currency_code',(select currency_code from biztrack.businesses where id=p_business),
    'revenue',coalesce((select sum(revenue) from daily),0),
    'gross_profit',coalesce((select sum(gross_profit) from daily),0),
    'sales_count',coalesce((select sum(sales_count) from daily),0),
    'daily',coalesce((select jsonb_agg(jsonb_build_object('date',sale_date,'revenue',revenue,
      'gross_profit',gross_profit,'sales_count',sales_count) order by sale_date) from daily),'[]'::jsonb)
  ) into v_result;
  return v_result;
end $$;

revoke all on function biztrack.create_product(uuid,uuid,uuid,text,text,text,numeric,numeric,numeric),
  biztrack.list_sales_products(uuid),
  biztrack.post_product_sale(uuid,uuid,timestamptz,jsonb,text),
  biztrack.product_sales_analytics(uuid,date,date) from public,anon;
grant execute on function biztrack.create_product(uuid,uuid,uuid,text,text,text,numeric,numeric,numeric),
  biztrack.list_sales_products(uuid),
  biztrack.post_product_sale(uuid,uuid,timestamptz,jsonb,text),
  biztrack.product_sales_analytics(uuid,date,date) to authenticated;

commit;
