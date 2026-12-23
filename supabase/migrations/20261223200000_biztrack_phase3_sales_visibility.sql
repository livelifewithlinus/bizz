-- BizTrack Phase 3: enforce cost visibility through guarded RPC responses and provide owner-visible sales history.
begin;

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
    return v_receipt.result;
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
    or biztrack_private.can(p_business,'inventory.manage');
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
          or biztrack_private.can(p_business,'sales.read_own') or biztrack_private.can(p_business,'sales.read_all')) then
    raise exception 'Sales report permission denied';
  end if;
  select timezone into v_timezone from biztrack.businesses where id=p_business and status='active';
  if not found then raise exception 'Active workspace not found'; end if;
  v_all:=biztrack_private.is_owner(p_business) or biztrack_private.can(p_business,'sales.read_all')
    or biztrack_private.can(p_business,'reports.read');
  v_show_profit:=biztrack_private.is_owner(p_business)
    or biztrack_private.can(p_business,'inventory.manage');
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
    or biztrack_private.can(p_business,'inventory.manage');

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
          'unit_cost',case when v_show_profit then si.unit_cost_snapshot else null end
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

revoke all on function biztrack.list_product_sales(uuid,integer) from public,anon;
grant execute on function biztrack.list_product_sales(uuid,integer) to authenticated;

commit;
