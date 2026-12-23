-- BizTrack Phase 3: enforce granular product, stock and financial visibility permissions.
-- These RPC replacements keep all authorization checks server-side.
begin;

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
  if not (biztrack_private.is_owner(p_business) or biztrack_private.can(p_business,'products.create') or biztrack_private.can(p_business,'inventory.manage')) then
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
  if p_opening_stock > 0 and not (biztrack_private.is_owner(p_business)
      or biztrack_private.can(p_business,'inventory.receive')
      or biztrack_private.can(p_business,'inventory.manage')) then
    raise exception 'Stock receiving permission denied';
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
          or biztrack_private.can(p_business,'inventory.manage')
          or biztrack_private.can(p_business,'products.read')) then
    raise exception 'Product read permission denied';
  end if;
  return query
    select p.id,p.name,p.sku,p.unit,p.selling_price,
      case when biztrack_private.is_owner(p_business)
          or biztrack_private.can(p_business,'reports.costs.read') then p.cost_price else null end,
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
  v_show_profit boolean;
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
    v_show_profit:=biztrack_private.is_owner(p_business)
      or biztrack_private.can(p_business,'reports.profit.read');
    return case when v_show_profit then v_receipt.result
      else v_receipt.result || jsonb_build_object('gross_profit',null) end;
  end if;

  select currency_code into v_currency from biztrack.businesses
    where id=p_business and status='active' for share;
  if not found then raise exception 'Active workspace not found'; end if;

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

  v_show_profit:=biztrack_private.is_owner(p_business)
    or biztrack_private.can(p_business,'reports.profit.read');
  v_result:=jsonb_build_object('sale_id',v_sale,'business_id',p_business,'created_by',auth.uid(),
    'occurred_at',p_occurred_at,'currency_code',v_currency,'revenue',v_total,
    'gross_profit',case when v_show_profit then v_profit else null end,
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
  v_show_profit boolean;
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
          or biztrack_private.can(p_business,'sales.read_own') or biztrack_private.can(p_business,'sales.read_all')
          or biztrack_private.can(p_business,'reports.revenue.read')) then
    raise exception 'Sales report permission denied';
  end if;
  select timezone into v_timezone from biztrack.businesses where id=p_business and status='active';
  if not found then raise exception 'Active workspace not found'; end if;
  v_all:=biztrack_private.is_owner(p_business) or biztrack_private.can(p_business,'sales.read_all')
    or biztrack_private.can(p_business,'reports.read')
    or biztrack_private.can(p_business,'reports.revenue.read');
  v_show_profit:=biztrack_private.is_owner(p_business)
    or biztrack_private.can(p_business,'reports.profit.read');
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
    'gross_profit',case when v_show_profit then coalesce((select sum(gross_profit) from daily),0) else null end,
    'sales_count',coalesce((select sum(sales_count) from daily),0),
    'daily',coalesce((select jsonb_agg(jsonb_build_object('date',sale_date,'revenue',revenue,
      'gross_profit',case when v_show_profit then gross_profit else null end,
      'sales_count',sales_count) order by sale_date) from daily),'[]'::jsonb)
  ) into v_result;
  return v_result;
end $$;

create or replace function biztrack.list_product_sales(
  p_business uuid,
  p_limit integer default 50
) returns jsonb
language plpgsql stable security definer
set search_path=pg_catalog,biztrack,biztrack_private,auth
as $$
declare
  v_timezone text;
  v_all boolean;
  v_show_profit boolean;
  v_show_costs boolean;
  v_result jsonb;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not (biztrack_private.is_owner(p_business) or biztrack_private.active_member(p_business)) then
    raise exception 'Workspace access denied';
  end if;
  if not (biztrack_private.is_owner(p_business) or biztrack_private.can(p_business,'sales.read_own')
          or biztrack_private.can(p_business,'sales.read_all') or biztrack_private.can(p_business,'reports.read')) then
    raise exception 'Sales history permission denied';
  end if;
  if p_limit is null or p_limit<1 or p_limit>100 then raise exception 'Invalid sales history limit'; end if;
  select timezone into v_timezone from biztrack.businesses where id=p_business and status='active';
  if not found then raise exception 'Active workspace not found'; end if;
  v_all:=biztrack_private.is_owner(p_business) or biztrack_private.can(p_business,'sales.read_all')
    or biztrack_private.can(p_business,'reports.read');
  v_show_profit:=biztrack_private.is_owner(p_business)
    or biztrack_private.can(p_business,'reports.profit.read');

  v_show_costs:=biztrack_private.is_owner(p_business)
    or biztrack_private.can(p_business,'reports.costs.read');

  select coalesce(jsonb_agg(x.row_data order by x.occurred_at desc),'[]'::jsonb)
  into v_result
  from (
    select s.occurred_at,
      jsonb_build_object(
        'sale_id',s.id,
        'created_by',s.created_by,
        'occurred_at',s.occurred_at,
        'sale_date',(s.occurred_at at time zone v_timezone)::date,
        'description',s.description,
        'currency_code',s.currency_code,
        'revenue',coalesce(lines.revenue,0),
        'gross_profit',case when v_show_profit then coalesce(lines.gross_profit,0) else null end,
        'status',s.status,
        'lines',coalesce(lines.items,'[]'::jsonb)
      ) as row_data
    from biztrack.sales s
    left join lateral (
      select sum(si.line_total) as revenue,
        sum(si.quantity*(si.unit_price-si.unit_cost_snapshot)) as gross_profit,
        jsonb_agg(jsonb_build_object(
          'product_id',si.product_id,
          'name',si.description,
          'quantity',si.quantity,
          'unit_price',si.unit_price,
          'unit_cost',case when v_show_costs then si.unit_cost_snapshot else null end
        ) order by si.created_at) as items
      from biztrack.sale_items si
      where si.business_id=s.business_id and si.sale_id=s.id
    ) lines on true
    where s.business_id=p_business
      and (v_all or (s.created_by=auth.uid() and biztrack_private.can(p_business,'sales.read_own')))
    order by s.occurred_at desc
    limit p_limit
  ) x;
  return v_result;
end $$;

create or replace function biztrack.record_inventory_movement(
  p_business uuid,
  p_product uuid,
  p_mutation_id uuid,
  p_movement_type text,
  p_quantity numeric,
  p_reference text default null,
  p_notes text default null
) returns jsonb
language plpgsql security definer
set search_path=pg_catalog,biztrack,biztrack_private,auth
as $$
declare
  v_product biztrack.products%rowtype;
  v_receipt biztrack.sync_receipts%rowtype;
  v_payload jsonb;
  v_stock numeric(19,4);
  v_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not biztrack_private.is_owner(p_business) and not biztrack_private.can(p_business,'inventory.manage') then
    if p_movement_type='received' and not biztrack_private.can(p_business,'inventory.receive') then
      raise exception 'Stock receiving permission denied';
    elsif p_movement_type in ('adjustment','damaged') and not biztrack_private.can(p_business,'inventory.adjust') then
      raise exception 'Stock adjustment permission denied';
    end if;
  end if;
  if p_mutation_id is null or p_product is null or p_quantity is null or p_quantity=0
     or p_movement_type not in ('received','adjustment','damaged')
     or (p_movement_type='received' and p_quantity<=0)
     or (p_movement_type='damaged' and p_quantity>=0)
     or length(coalesce(p_reference,''))>200 or length(coalesce(p_notes,''))>1000 then
    raise exception 'Invalid inventory movement';
  end if;
  if not exists(select 1 from biztrack.module_settings
    where business_id=p_business and module_key='inventory' and enabled) then
    raise exception 'Inventory module is disabled for this business';
  end if;
  v_payload:=jsonb_build_object('business_id',p_business,'product_id',p_product,
    'movement_type',p_movement_type,'quantity',p_quantity,
    'reference',p_reference,'notes',p_notes);
  perform pg_advisory_xact_lock(hashtextextended(p_business::text||':'||p_mutation_id::text,0));
  select * into v_receipt from biztrack.sync_receipts
    where business_id=p_business and mutation_id=p_mutation_id;
  if found then
    if v_receipt.actor_id<>auth.uid() or v_receipt.request_payload is distinct from v_payload then
      raise exception 'Mutation ID reused with different payload';
    end if;
    return v_receipt.result;
  end if;

  select * into v_product from biztrack.products
    where business_id=p_business and id=p_product and is_active for update;
  if not found then raise exception 'Product unavailable'; end if;
  select coalesce(sum(quantity),0) into v_stock from biztrack.inventory_movements
    where business_id=p_business and product_id=p_product;
  if v_stock+p_quantity<0 then raise exception 'Inventory movement would create negative stock'; end if;

  insert into biztrack.inventory_movements(
    business_id,product_id,created_by,movement_type,quantity,reference,notes,client_record_id
  ) values (
    p_business,p_product,auth.uid(),p_movement_type,p_quantity,
    nullif(trim(coalesce(p_reference,'')),''),nullif(trim(coalesce(p_notes,'')),''),p_mutation_id
  ) returning id into v_id;

  v_stock:=v_stock+p_quantity;
  v_payload:=jsonb_build_object('movement_id',v_id,'business_id',p_business,
    'product_id',p_product,'movement_type',p_movement_type,'quantity',p_quantity,
    'stock_on_hand',v_stock);
  insert into biztrack.sync_receipts(business_id,mutation_id,actor_id,entity_id,request_payload,result)
  values(p_business,p_mutation_id,auth.uid(),v_id,
    jsonb_build_object('business_id',p_business,'product_id',p_product,
      'movement_type',p_movement_type,'quantity',p_quantity,
      'reference',p_reference,'notes',p_notes),v_payload);
  insert into biztrack.audit_logs(business_id,actor_id,action,entity_type,entity_id,metadata)
  values(p_business,auth.uid(),'inventory.movement_recorded','inventory_movement',v_id,v_payload);
  return v_payload;
end $$;

create or replace function biztrack.reverse_product_sale(
  p_business uuid,
  p_sale uuid,
  p_mutation_id uuid,
  p_reason text
) returns jsonb
language plpgsql security definer
set search_path=pg_catalog,biztrack,biztrack_private,auth
as $$
declare
  v_sale biztrack.sales%rowtype;
  v_receipt biztrack.sync_receipts%rowtype;
  v_payload jsonb;
  v_result jsonb;
  v_reversal_id uuid;
  v_line record;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not (biztrack_private.is_owner(p_business) or biztrack_private.can(p_business,'sales.correct') or biztrack_private.can(p_business,'sales.reverse')) then
    raise exception 'Sales correction permission denied';
  end if;
  if p_mutation_id is null or p_sale is null or length(trim(coalesce(p_reason,''))) not between 1 and 500 then
    raise exception 'A sale and reversal reason are required';
  end if;
  if not exists(select 1 from biztrack.module_settings
    where business_id=p_business and module_key='inventory' and enabled) then
    raise exception 'Inventory module is disabled for this business';
  end if;

  v_payload:=jsonb_build_object('business_id',p_business,'sale_id',p_sale,'reason',trim(p_reason));
  perform pg_advisory_xact_lock(hashtextextended(p_business::text||':'||p_mutation_id::text,0));
  select * into v_receipt from biztrack.sync_receipts
    where business_id=p_business and mutation_id=p_mutation_id;
  if found then
    if v_receipt.actor_id<>auth.uid() or v_receipt.request_payload is distinct from v_payload then
      raise exception 'Mutation ID reused with different payload';
    end if;
    return v_receipt.result;
  end if;

  select * into v_sale from biztrack.sales
    where business_id=p_business and id=p_sale for update;
  if not found or v_sale.status='voided' then raise exception 'Posted product sale not found'; end if;
  if v_sale.status not in ('paid','partially_paid','open') then raise exception 'Sale cannot be reversed'; end if;
  if not exists(select 1 from biztrack.sale_items
    where business_id=p_business and sale_id=p_sale and product_id is not null) then
    raise exception 'Sale has no product lines to reverse';
  end if;

  insert into biztrack.financial_adjustments(
    business_id,original_sale_id,created_by,amount,reason,client_record_id
  ) values (
    p_business,p_sale,auth.uid(),greatest(v_sale.total_amount,0),trim(p_reason),p_mutation_id
  ) returning id into v_reversal_id;

  -- Restore each sold quantity exactly once, in the same transaction as the void.
  for v_line in
    select product_id,sum(quantity)::numeric(19,4) as quantity
    from biztrack.sale_items
    where business_id=p_business and sale_id=p_sale and product_id is not null
    group by product_id order by product_id
  loop
    perform 1 from biztrack.products
      where business_id=p_business and id=v_line.product_id for update;
    if not found then raise exception 'Sale product no longer exists'; end if;
    insert into biztrack.inventory_movements(
      business_id,product_id,created_by,movement_type,quantity,reference,notes,client_record_id,occurred_at
    ) values (
      p_business,v_line.product_id,auth.uid(),'returned',v_line.quantity,
      'Reversal '||v_reversal_id::text,trim(p_reason),gen_random_uuid(),now()
    );
  end loop;

  update biztrack.sales set status='voided',updated_at=now()
    where business_id=p_business and id=p_sale;

  v_result:=jsonb_build_object('reversal_id',v_reversal_id,'sale_id',p_sale,
    'business_id',p_business,'status','voided','restored_lines',
    (select count(*) from biztrack.sale_items where business_id=p_business and sale_id=p_sale and product_id is not null),
    'restored_quantity',(select coalesce(sum(quantity),0) from biztrack.sale_items
      where business_id=p_business and sale_id=p_sale and product_id is not null));
  insert into biztrack.sync_receipts(business_id,mutation_id,actor_id,entity_id,request_payload,result)
  values(p_business,p_mutation_id,auth.uid(),v_reversal_id,v_payload,v_result);
  insert into biztrack.audit_logs(business_id,actor_id,action,entity_type,entity_id,metadata)
  values(p_business,auth.uid(),'product_sale.reversed','sale',p_sale,
    v_result||jsonb_build_object('reason',trim(p_reason)));
  return v_result;
end $$;


-- Expense correction is a separate capability; do not reuse sales.correct.
drop policy if exists expenses_update on biztrack.expenses;
create policy expenses_update on biztrack.expenses
  for update to authenticated
  using (biztrack_private.is_owner(business_id) or biztrack_private.can(business_id,'expenses.correct'))
  with check (biztrack_private.is_owner(business_id) or biztrack_private.can(business_id,'expenses.correct'));

commit;
