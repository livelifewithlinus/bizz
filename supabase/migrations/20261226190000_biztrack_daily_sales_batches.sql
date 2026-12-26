-- BizTrack: business-wide daily sales batches and Owner reconciliation/approval.
-- Additive migration. Apply only to the verified BizTrack Supabase project after review.
begin;

create table if not exists biztrack.daily_sales_batches (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references biztrack.businesses(id) on delete cascade,
  sales_date date not null,
  currency_code text not null check(currency_code ~ '^[A-Z]{3}$'),
  status text not null default 'pending_review'
    check(status in ('pending_review','approved','rejected','needs_reapproval')),
  sales_count integer not null default 0 check(sales_count>=0),
  total_sales numeric(19,4) not null default 0 check(total_sales>=0),
  cash_sales numeric(19,4) not null default 0 check(cash_sales>=0),
  mpesa_sales numeric(19,4) not null default 0 check(mpesa_sales>=0),
  unclassified_sales numeric(19,4) not null default 0 check(unclassified_sales>=0),
  actual_cash numeric(19,4) check(actual_cash is null or actual_cash>=0),
  verified_mpesa numeric(19,4) check(verified_mpesa is null or verified_mpesa>=0),
  cash_difference numeric(19,4),
  mpesa_difference numeric(19,4),
  reconciliation_notes text,
  rejection_reason text,
  approved_by uuid references auth.users(id),
  approved_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(business_id,sales_date),
  unique(business_id,id)
);
create index if not exists daily_sales_batches_business_date_idx
  on biztrack.daily_sales_batches(business_id,sales_date desc);

create table if not exists biztrack.daily_sales_batch_events (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references biztrack.businesses(id) on delete cascade,
  batch_id uuid not null,
  actor_id uuid references auth.users(id),
  event_type text not null check(event_type in ('reconciliation_saved','approved','rejected','reapproval_required')),
  notes text,
  snapshot jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  foreign key(business_id,batch_id) references biztrack.daily_sales_batches(business_id,id) on delete restrict
);
create index if not exists daily_sales_batch_events_batch_idx
  on biztrack.daily_sales_batch_events(business_id,batch_id,created_at desc);

alter table biztrack.daily_sales_batches enable row level security;
alter table biztrack.daily_sales_batch_events enable row level security;
revoke all on biztrack.daily_sales_batches,biztrack.daily_sales_batch_events from public,anon,authenticated;

create or replace function biztrack.get_daily_sales_batch(p_business uuid,p_date date)
returns jsonb
language plpgsql stable security definer
set search_path=pg_catalog,biztrack,biztrack_private,auth
as $$
declare v_timezone text; v_currency text; v_batch biztrack.daily_sales_batches%rowtype; v_result jsonb;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not biztrack_private.is_owner(p_business) then raise exception 'Only the business Owner can review daily batches'; end if;
  if p_date is null then raise exception 'A business date is required'; end if;
  select timezone,currency_code into v_timezone,v_currency from biztrack.businesses
    where id=p_business and status='active';
  if not found then raise exception 'Active business not found'; end if;
  select * into v_batch from biztrack.daily_sales_batches where business_id=p_business and sales_date=p_date;

  with scoped as (
    select s.id,s.created_by,s.occurred_at,s.total_amount,s.currency_code,
      coalesce(pm.payment_method,'unclassified') payment_method,
      coalesce((select jsonb_agg(jsonb_build_object(
        'product',si.description,'quantity',si.quantity,'unit_price',si.unit_price,'line_amount',si.line_total
      ) order by si.created_at) from biztrack.sale_items si
        where si.business_id=s.business_id and si.sale_id=s.id),'[]'::jsonb) lines,
      coalesce(pr.full_name,'Team member') salesperson
    from biztrack.sales s
    left join biztrack.sale_payment_methods pm on pm.business_id=s.business_id and pm.sale_id=s.id
    left join biztrack.profiles pr on pr.id=s.created_by
    where s.business_id=p_business and s.status<>'voided'
      and (s.occurred_at at time zone v_timezone)::date=p_date
  ), totals as (
    select count(*)::integer sales_count,
      coalesce(sum(total_amount),0)::numeric(19,4) total_sales,
      coalesce(sum(total_amount) filter(where payment_method='cash'),0)::numeric(19,4) cash_sales,
      coalesce(sum(total_amount) filter(where payment_method='mpesa'),0)::numeric(19,4) mpesa_sales,
      coalesce(sum(total_amount) filter(where payment_method='unclassified'),0)::numeric(19,4) unclassified_sales,
      count(*) filter(where payment_method='cash')::integer cash_transactions,
      count(*) filter(where payment_method='mpesa')::integer mpesa_transactions,
      count(*) filter(where payment_method='unclassified')::integer unclassified_transactions,
      coalesce(jsonb_agg(jsonb_build_object(
        'sale_id',id,'sale_reference','BT-'||upper(substr(replace(id::text,'-',''),1,10)),
        'salesperson',salesperson,'created_by',created_by,'occurred_at',occurred_at,
        'amount',total_amount,'currency_code',currency_code,'payment_method',payment_method,'lines',lines
      ) order by occurred_at desc),'[]'::jsonb) transactions
    from scoped
  )
  select jsonb_build_object(
    'batch_id',v_batch.id,'business_id',p_business,'sales_date',p_date,'currency_code',v_currency,
    'status',coalesce(v_batch.status,'pending_review'),
    'sales_count',totals.sales_count,'total_sales',totals.total_sales,
    'cash_sales',totals.cash_sales,'mpesa_sales',totals.mpesa_sales,'unclassified_sales',totals.unclassified_sales,
    'cash_transactions',totals.cash_transactions,'mpesa_transactions',totals.mpesa_transactions,
    'unclassified_transactions',totals.unclassified_transactions,
    'actual_cash',v_batch.actual_cash,'verified_mpesa',v_batch.verified_mpesa,
    'cash_difference',v_batch.cash_difference,'mpesa_difference',v_batch.mpesa_difference,
    'reconciliation_notes',v_batch.reconciliation_notes,'rejection_reason',v_batch.rejection_reason,
    'approved_by',v_batch.approved_by,'approved_at',v_batch.approved_at,'transactions',totals.transactions
  ) into v_result from totals;
  return v_result;
end
$$;

create or replace function biztrack.save_daily_sales_reconciliation(
  p_business uuid,p_date date,p_actual_cash numeric,p_verified_mpesa numeric,p_notes text default null
) returns uuid
language plpgsql security definer
set search_path=pg_catalog,biztrack,biztrack_private,auth
as $$
declare v_data jsonb; v_id uuid; v_cash numeric(19,4); v_mpesa numeric(19,4); v_status text;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not biztrack_private.is_owner(p_business) then raise exception 'Only the business Owner can reconcile sales'; end if;
  if p_date is null or p_actual_cash is null or p_verified_mpesa is null or p_actual_cash<0 or p_verified_mpesa<0 then
    raise exception 'Enter valid non-negative cash and M-Pesa totals';
  end if;
  v_data:=biztrack.get_daily_sales_batch(p_business,p_date);
  v_cash:=(v_data->>'cash_sales')::numeric;
  v_mpesa:=(v_data->>'mpesa_sales')::numeric;
  if (p_actual_cash<>v_cash or p_verified_mpesa<>v_mpesa) and length(trim(coalesce(p_notes,'')))<3 then
    raise exception 'Explain the cash or M-Pesa discrepancy before saving';
  end if;
  insert into biztrack.daily_sales_batches(
    business_id,sales_date,currency_code,status,sales_count,total_sales,cash_sales,mpesa_sales,unclassified_sales,
    actual_cash,verified_mpesa,cash_difference,mpesa_difference,reconciliation_notes,rejection_reason,updated_at
  ) values(
    p_business,p_date,v_data->>'currency_code','pending_review',(v_data->>'sales_count')::integer,
    (v_data->>'total_sales')::numeric,v_cash,v_mpesa,(v_data->>'unclassified_sales')::numeric,
    p_actual_cash,p_verified_mpesa,p_actual_cash-v_cash,p_verified_mpesa-v_mpesa,nullif(trim(p_notes),''),null,now()
  ) on conflict(business_id,sales_date) do update set
    currency_code=excluded.currency_code,status=case when biztrack.daily_sales_batches.status='approved' then 'needs_reapproval' else 'pending_review' end,
    sales_count=excluded.sales_count,total_sales=excluded.total_sales,cash_sales=excluded.cash_sales,
    mpesa_sales=excluded.mpesa_sales,unclassified_sales=excluded.unclassified_sales,
    actual_cash=excluded.actual_cash,verified_mpesa=excluded.verified_mpesa,
    cash_difference=excluded.cash_difference,mpesa_difference=excluded.mpesa_difference,
    reconciliation_notes=excluded.reconciliation_notes,rejection_reason=null,updated_at=now()
  returning id into v_id;
  insert into biztrack.daily_sales_batch_events(business_id,batch_id,actor_id,event_type,notes,snapshot)
  values(p_business,v_id,auth.uid(),'reconciliation_saved',p_notes,v_data);
  return v_id;
end
$$;

create or replace function biztrack.approve_daily_sales_batch(p_business uuid,p_date date)
returns jsonb
language plpgsql security definer
set search_path=pg_catalog,biztrack,biztrack_private,auth
as $$
declare v_batch biztrack.daily_sales_batches%rowtype; v_data jsonb; v_cash numeric; v_mpesa numeric;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not biztrack_private.is_owner(p_business) then raise exception 'Only the business Owner can approve daily sales'; end if;
  select * into v_batch from biztrack.daily_sales_batches
    where business_id=p_business and sales_date=p_date for update;
  if not found then raise exception 'Save the reconciliation before approving this batch'; end if;
  v_data:=biztrack.get_daily_sales_batch(p_business,p_date);
  v_cash:=(v_data->>'cash_sales')::numeric; v_mpesa:=(v_data->>'mpesa_sales')::numeric;
  if coalesce((v_data->>'sales_count')::integer,0)=0 then raise exception 'There are no sales to approve for this business date'; end if;
  if coalesce((v_data->>'unclassified_sales')::numeric,0)>0 then raise exception 'Every sale must have Cash or M-Pesa recorded before approval'; end if;
  if (v_batch.actual_cash is null or v_batch.verified_mpesa is null) then raise exception 'Cash and M-Pesa reconciliation are required'; end if;
  if v_batch.actual_cash<>v_cash or v_batch.verified_mpesa<>v_mpesa
    then if length(trim(coalesce(v_batch.reconciliation_notes,'')))<3 then raise exception 'Explain discrepancies before approval'; end if;
  end if;
  update biztrack.daily_sales_batches set status='approved',
    sales_count=(v_data->>'sales_count')::integer,total_sales=(v_data->>'total_sales')::numeric,
    cash_sales=v_cash,mpesa_sales=v_mpesa,unclassified_sales=(v_data->>'unclassified_sales')::numeric,
    cash_difference=actual_cash-v_cash,mpesa_difference=verified_mpesa-v_mpesa,
    approved_by=auth.uid(),approved_at=now(),updated_at=now()
    where id=v_batch.id returning * into v_batch;
  insert into biztrack.daily_sales_batch_events(business_id,batch_id,actor_id,event_type,notes,snapshot)
  values(p_business,v_batch.id,auth.uid(),'approved',v_batch.reconciliation_notes,v_data);
  return jsonb_build_object('batch_id',v_batch.id,'status',v_batch.status,'approved_at',v_batch.approved_at);
end
$$;

create or replace function biztrack.reject_daily_sales_batch(p_business uuid,p_date date,p_reason text)
returns jsonb
language plpgsql security definer
set search_path=pg_catalog,biztrack,biztrack_private,auth
as $$
declare v_batch biztrack.daily_sales_batches%rowtype;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not biztrack_private.is_owner(p_business) then raise exception 'Only the business Owner can reject daily sales'; end if;
  if length(trim(coalesce(p_reason,'')))<3 then raise exception 'A clear rejection reason is required'; end if;
  select * into v_batch from biztrack.daily_sales_batches
    where business_id=p_business and sales_date=p_date for update;
  if not found then raise exception 'Daily batch does not exist. Save its reconciliation first.'; end if;
  update biztrack.daily_sales_batches set status='rejected',rejection_reason=left(trim(p_reason),1000),
    approved_by=null,approved_at=null,updated_at=now() where id=v_batch.id returning * into v_batch;
  insert into biztrack.daily_sales_batch_events(business_id,batch_id,actor_id,event_type,notes,snapshot)
  values(p_business,v_batch.id,auth.uid(),'rejected',p_reason,jsonb_build_object('status',v_batch.status));
  return jsonb_build_object('batch_id',v_batch.id,'status',v_batch.status,'rejection_reason',v_batch.rejection_reason);
end
$$;

create or replace function biztrack_private.flag_approved_daily_batch_changed()
returns trigger
language plpgsql security definer
set search_path=pg_catalog,biztrack,biztrack_private
as $$
declare v_timezone text; v_date date; v_batch biztrack.daily_sales_batches%rowtype;
begin
  select timezone into v_timezone from biztrack.businesses where id=new.business_id;
  v_date:=(new.occurred_at at time zone v_timezone)::date;
  update biztrack.daily_sales_batches set status='needs_reapproval',updated_at=now()
    where business_id=new.business_id and sales_date=v_date and status='approved'
    returning * into v_batch;
  if found then
    insert into biztrack.daily_sales_batch_events(business_id,batch_id,actor_id,event_type,notes,snapshot)
    values(new.business_id,v_batch.id,new.created_by,'reapproval_required',
      'A sale changed after the daily batch was approved.',jsonb_build_object('sale_id',new.id,'occurred_at',new.occurred_at));
  end if;
  return new;
end
$$;

drop trigger if exists sales_flag_approved_daily_batch_changed on biztrack.sales;
create trigger sales_flag_approved_daily_batch_changed
after insert or update of status,occurred_at,total_amount on biztrack.sales
for each row execute function biztrack_private.flag_approved_daily_batch_changed();
revoke all on function biztrack_private.flag_approved_daily_batch_changed() from public,anon,authenticated;

revoke all on function biztrack.get_daily_sales_batch(uuid,date),
  biztrack.save_daily_sales_reconciliation(uuid,date,numeric,numeric,text),
  biztrack.approve_daily_sales_batch(uuid,date),
  biztrack.reject_daily_sales_batch(uuid,date,text) from public,anon;
grant execute on function biztrack.get_daily_sales_batch(uuid,date),
  biztrack.save_daily_sales_reconciliation(uuid,date,numeric,numeric,text),
  biztrack.approve_daily_sales_batch(uuid,date),
  biztrack.reject_daily_sales_batch(uuid,date,text) to authenticated;

commit;
