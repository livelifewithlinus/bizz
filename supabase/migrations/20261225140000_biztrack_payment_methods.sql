-- BizTrack: record the customer's payment method with each product sale.
-- This migration adds a separate, server-controlled payment record so legacy sales
-- remain intact and the existing posting RPC stays backward compatible.
begin;

create table if not exists biztrack.sale_payment_methods (
  business_id uuid not null references biztrack.businesses(id) on delete cascade,
  sale_id uuid not null references biztrack.sales(id) on delete cascade,
  payment_method text not null check (payment_method in ('cash','mpesa')),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  primary key (business_id, sale_id)
);

alter table biztrack.sale_payment_methods enable row level security;
revoke all on biztrack.sale_payment_methods from public, anon, authenticated;

create or replace function biztrack.post_product_sale_with_payment(
  p_business uuid,
  p_mutation_id uuid,
  p_occurred_at timestamptz,
  p_lines jsonb,
  p_payment_method text,
  p_description text default 'Product sale'
) returns jsonb
language plpgsql security definer
set search_path=pg_catalog,biztrack,biztrack_private,auth
as $$
declare
  v_result jsonb;
  v_sale uuid;
  v_existing_method text;
begin
  if coalesce(p_payment_method,'') not in ('cash','mpesa') then
    raise exception 'Unsupported payment method';
  end if;

  -- The original transactional sale RPC enforces membership, permissions,
  -- stock locking, idempotency and catalogue-price snapshots.
  v_result := biztrack.post_product_sale(
    p_business,p_mutation_id,p_occurred_at,p_lines,p_description
  );
  v_sale := (v_result->>'sale_id')::uuid;

  insert into biztrack.sale_payment_methods(
    business_id,sale_id,payment_method,created_by
  ) values (
    p_business,v_sale,p_payment_method,auth.uid()
  ) on conflict (business_id,sale_id) do nothing;

  select payment_method into v_existing_method
  from biztrack.sale_payment_methods
  where business_id=p_business and sale_id=v_sale;

  -- Replaying the same mutation with a different payment method must fail;
  -- the sale and its payment record roll back together.
  if v_existing_method is distinct from p_payment_method then
    raise exception 'Sale mutation was already recorded with a different payment method';
  end if;

  return v_result || jsonb_build_object('payment_method',p_payment_method);
end
$$;

create or replace function biztrack.list_product_sale_payments(
  p_business uuid,
  p_limit integer default 50
) returns table(sale_id uuid,payment_method text)
language plpgsql stable security definer
set search_path=pg_catalog,biztrack,biztrack_private,auth
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not (biztrack_private.is_owner(p_business) or biztrack_private.active_member(p_business)) then
    raise exception 'Workspace access denied';
  end if;
  if not (biztrack_private.is_owner(p_business)
    or biztrack_private.can(p_business,'sales.read_own')
    or biztrack_private.can(p_business,'sales.read_all')
    or biztrack_private.can(p_business,'reports.read')) then
    raise exception 'Sales history permission denied';
  end if;
  if p_limit is null or p_limit<1 or p_limit>200 then
    raise exception 'Invalid payment history limit';
  end if;

  return query
    select pm.sale_id,pm.payment_method
    from biztrack.sale_payment_methods pm
    join biztrack.sales s on s.id=pm.sale_id and s.business_id=pm.business_id
    where pm.business_id=p_business
      and (biztrack_private.is_owner(p_business)
        or biztrack_private.can(p_business,'sales.read_all')
        or biztrack_private.can(p_business,'reports.read')
        or s.created_by=auth.uid())
    order by s.occurred_at desc
    limit p_limit;
end
$$;

create or replace function biztrack.product_sales_payment_analytics(
  p_business uuid,
  p_from date,
  p_to date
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
    raise exception 'Invalid analytics date range';
  end if;
  if not (biztrack_private.is_owner(p_business) or biztrack_private.active_member(p_business)) then
    raise exception 'Workspace access denied';
  end if;
  if not (biztrack_private.is_owner(p_business)
    or biztrack_private.can(p_business,'reports.read')
    or biztrack_private.can(p_business,'sales.read_all')) then
    raise exception 'Payment analytics permission denied';
  end if;

  select timezone into v_timezone
  from biztrack.businesses
  where id=p_business and status='active';
  if not found then raise exception 'Active workspace not found'; end if;

  v_all := biztrack_private.is_owner(p_business)
    or biztrack_private.can(p_business,'reports.read')
    or biztrack_private.can(p_business,'sales.read_all');

  select jsonb_build_object(
    'cash_revenue',coalesce(sum(s.subtotal) filter(where pm.payment_method='cash'),0),
    'mpesa_revenue',coalesce(sum(s.subtotal) filter(where pm.payment_method='mpesa'),0),
    'unclassified_revenue',coalesce(sum(s.subtotal) filter(where pm.payment_method is null),0),
    'cash_transactions',count(*) filter(where pm.payment_method='cash'),
    'mpesa_transactions',count(*) filter(where pm.payment_method='mpesa'),
    'unclassified_transactions',count(*) filter(where pm.payment_method is null)
  ) into v_result
  from biztrack.sales s
  left join biztrack.sale_payment_methods pm
    on pm.business_id=s.business_id and pm.sale_id=s.id
  where s.business_id=p_business and s.status<>'voided'
    and s.occurred_at >= (p_from::timestamp at time zone v_timezone)
    and s.occurred_at < ((p_to+1)::timestamp at time zone v_timezone)
    and (v_all or s.created_by=auth.uid());

  return v_result;
end
$$;

revoke all on function biztrack.post_product_sale_with_payment(uuid,uuid,timestamptz,jsonb,text,text),
  biztrack.list_product_sale_payments(uuid,integer),
  biztrack.product_sales_payment_analytics(uuid,date,date) from public,anon;
grant execute on function biztrack.post_product_sale_with_payment(uuid,uuid,timestamptz,jsonb,text,text),
  biztrack.list_product_sale_payments(uuid,integer),
  biztrack.product_sales_payment_analytics(uuid,date,date) to authenticated;


-- Owner-only transaction ledger for manual cash/M-Pesa reconciliation.
create or replace function biztrack.list_product_sales_by_payment(
  p_business uuid,
  p_payment_method text,
  p_from date,
  p_to date,
  p_limit integer default 200
) returns table(
  sale_id uuid,
  occurred_at timestamptz,
  amount numeric,
  currency_code text,
  items jsonb
)
language plpgsql stable security definer
set search_path=pg_catalog,biztrack,biztrack_private,auth
as $$
declare v_timezone text;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not biztrack_private.is_owner(p_business) then
    raise exception 'Only the Owner can view payment reconciliation details';
  end if;
  if coalesce(p_payment_method,'') not in ('cash','mpesa') then
    raise exception 'Unsupported payment method';
  end if;
  if p_from is null or p_to is null or p_to<p_from or p_to-p_from>366 then
    raise exception 'Invalid payment ledger date range';
  end if;
  if p_limit is null or p_limit<1 or p_limit>500 then
    raise exception 'Invalid payment ledger limit';
  end if;
  select timezone into v_timezone from biztrack.businesses
  where id=p_business and status='active';
  if not found then raise exception 'Active workspace not found'; end if;

  return query
  select s.id,s.occurred_at,
    coalesce(sum(si.line_total),0)::numeric,
    s.currency_code,
    coalesce(jsonb_agg(jsonb_build_object(
      'product',si.description,'quantity',si.quantity,'unit_price',si.unit_price,
      'line_amount',si.line_total
    ) order by si.created_at),'[]'::jsonb)
  from biztrack.sales s
  join biztrack.sale_payment_methods pm
    on pm.business_id=s.business_id and pm.sale_id=s.id
  left join biztrack.sale_items si
    on si.business_id=s.business_id and si.sale_id=s.id
  where s.business_id=p_business and s.status<>'voided'
    and pm.payment_method=p_payment_method
    and s.occurred_at >= (p_from::timestamp at time zone v_timezone)
    and s.occurred_at < ((p_to+1)::timestamp at time zone v_timezone)
  group by s.id
  order by s.occurred_at desc
  limit p_limit;
end
$$;

revoke all on function biztrack.list_product_sales_by_payment(uuid,text,date,date,integer) from public,anon;
grant execute on function biztrack.list_product_sales_by_payment(uuid,text,date,date,integer) to authenticated;

commit;
