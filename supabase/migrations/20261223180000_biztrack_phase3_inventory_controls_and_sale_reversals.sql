-- BizTrack Phase 3: controlled inventory writes and auditable product-sale reversals.
-- Validate only against an isolated Supabase/PostgreSQL database.
begin;

-- Inventory movements are an append-only ledger. Authenticated clients must not
-- insert arbitrary rows directly; all writes go through permission-checked RPCs.
revoke insert, update, delete on biztrack.inventory_movements from anon, authenticated;
drop policy if exists inventory_insert on biztrack.inventory_movements;
-- Product sales are written and corrected only by trusted transactional RPCs.
-- Direct table updates could void a sale without restoring stock or rewrite historical totals.
revoke insert, update, delete on biztrack.sales from anon, authenticated;
revoke insert, update, delete on biztrack.sale_items from anon, authenticated;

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
  if not (biztrack_private.is_owner(p_business) or biztrack_private.can(p_business,'inventory.manage')) then
    raise exception 'Inventory management permission denied';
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
  if not (biztrack_private.is_owner(p_business) or biztrack_private.can(p_business,'sales.correct')) then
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

revoke all on function biztrack.record_inventory_movement(uuid,uuid,uuid,text,numeric,text,text) from public,anon;
revoke all on function biztrack.reverse_product_sale(uuid,uuid,uuid,text) from public,anon;
grant execute on function biztrack.record_inventory_movement(uuid,uuid,uuid,text,numeric,text,text) to authenticated;
grant execute on function biztrack.reverse_product_sale(uuid,uuid,uuid,text) to authenticated;

commit;
