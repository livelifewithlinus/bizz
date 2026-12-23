-- BizTrack native forms and offline submission ingestion.
-- This migration is isolated to BizTrack schemas. Apply only after isolated DB validation.
begin;

insert into biztrack.permissions(permission_key,description) values
 ('forms.create','Create and publish workspace forms'),('forms.read_all','Read all workspace form submissions')
on conflict(permission_key) do nothing;

create table if not exists biztrack.forms (
  id uuid primary key,
  business_id uuid not null references biztrack.businesses(id) on delete cascade,
  title text not null check (length(trim(title)) between 1 and 120),
  status text not null default 'draft' check (status in ('draft','published','archived')),
  current_version integer not null default 0 check (current_version >= 0),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (business_id,id)
);
create index if not exists forms_business_status_idx on biztrack.forms(business_id,status,updated_at desc);

create table if not exists biztrack.form_versions (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null,
  form_id uuid not null,
  version integer not null check (version > 0),
  definition jsonb not null check (jsonb_typeof(definition) = 'object'),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  unique (form_id,version),
  unique (business_id,id),
  foreign key (business_id,form_id) references biztrack.forms(business_id,id) on delete cascade,
  check (jsonb_typeof(definition->'fields') = 'array')
);
create table if not exists biztrack.form_submissions (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null,
  form_id uuid not null,
  form_version_id uuid not null,
  created_by uuid not null references auth.users(id),
  mutation_id uuid not null,
  answers jsonb not null check (jsonb_typeof(answers) = 'object'),
  submitted_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  unique (business_id,mutation_id),
  foreign key (business_id,form_id) references biztrack.forms(business_id,id) on delete restrict,
  foreign key (business_id,form_version_id) references biztrack.form_versions(business_id,id) on delete restrict
);
create index if not exists form_submissions_business_date_idx on biztrack.form_submissions(business_id,submitted_at desc);
create index if not exists form_submissions_creator_idx on biztrack.form_submissions(business_id,created_by,submitted_at desc);

alter table biztrack.forms enable row level security;
alter table biztrack.form_versions enable row level security;
alter table biztrack.form_submissions enable row level security;

drop policy if exists forms_read_member on biztrack.forms;
create policy forms_read_member on biztrack.forms for select to authenticated
using (biztrack_private.active_member(business_id) or biztrack_private.is_owner(business_id));
drop policy if exists form_versions_read_member on biztrack.form_versions;
create policy form_versions_read_member on biztrack.form_versions for select to authenticated
using (biztrack_private.active_member(business_id) or biztrack_private.is_owner(business_id));
drop policy if exists form_submissions_read_scoped on biztrack.form_submissions;
create policy form_submissions_read_scoped on biztrack.form_submissions for select to authenticated
using (
  biztrack_private.is_owner(business_id)
  or (created_by = (select auth.uid()) and biztrack_private.active_member(business_id))
  or (biztrack_private.active_member(business_id) and biztrack_private.can(business_id,'forms.read_all'))
);

revoke all on biztrack.forms, biztrack.form_versions, biztrack.form_submissions from anon, authenticated;
grant select on biztrack.forms, biztrack.form_versions, biztrack.form_submissions to authenticated;

create or replace function biztrack.save_form_definition(
  p_business_id uuid,
  p_form_id uuid,
  p_title text,
  p_definition jsonb,
  p_publish boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
declare
  v_business uuid;
  v_version integer;
  v_form biztrack.forms%rowtype;
  v_field jsonb;
begin
  if p_form_id is null or length(trim(coalesce(p_title,''))) not between 1 and 120
     or jsonb_typeof(p_definition) <> 'object'
     or jsonb_typeof(p_definition->'fields') <> 'array'
     or jsonb_array_length(p_definition->'fields') < 1
     or jsonb_array_length(p_definition->'fields') > 100 then
    raise exception 'Invalid form definition';
  end if;
  v_business := p_business_id;
  if v_business is null or not (biztrack_private.is_owner(v_business) or biztrack_private.can(v_business,'forms.create')) then
    raise exception 'Not permitted to create forms in this workspace';
  end if;
  if exists(select 1 from biztrack.forms where id=p_form_id and business_id<>v_business) then
    raise exception 'Form belongs to another workspace';
  end if;
  if exists(select 1 from biztrack.forms where id=p_form_id) then
    select * into v_form from biztrack.forms where id=p_form_id and business_id=v_business for update;
  else
    insert into biztrack.forms(id,business_id,title,status,created_by)
    values(p_form_id,v_business,trim(p_title),'draft',(select auth.uid()));
    select * into v_form from biztrack.forms where id=p_form_id for update;
  end if;

  if jsonb_array_length(p_definition->'fields') > 100 then raise exception 'Too many form fields'; end if;
  for v_field in select value from jsonb_array_elements(p_definition->'fields') loop
    if coalesce(length(trim(v_field->>'id')),0)=0
       or coalesce(length(trim(v_field->>'label')),0)=0
       or coalesce(v_field->>'type','') not in ('text','long_text','number','date','yes_no')
       or jsonb_typeof(v_field->'required') not in ('boolean','null') then
      raise exception 'Invalid form field';
    end if;
  end loop;
  v_version := v_form.current_version + 1;
  insert into biztrack.form_versions(business_id,form_id,version,definition,created_by)
  values(v_business,p_form_id,v_version,p_definition,(select auth.uid()));
  update biztrack.forms set title=trim(p_title), current_version=v_version,
    status=case when p_publish then 'published' else 'draft' end, updated_at=now()
  where id=p_form_id;
  return jsonb_build_object('form_id',p_form_id,'version',v_version,'status',case when p_publish then 'published' else 'draft' end);
end;
$$;

create or replace function biztrack.sync_form_submission(
  p_mutation_id uuid,
  p_form_id uuid,
  p_form_version_id uuid,
  p_payload jsonb
) returns uuid
language plpgsql
security definer
set search_path = pg_catalog, biztrack, biztrack_private, auth
as $$
declare
  v_business uuid;
  v_result uuid;
  v_field jsonb;
  v_definition jsonb;
begin
  if p_mutation_id is null or p_form_id is null or p_form_version_id is null
     or jsonb_typeof(p_payload) <> 'object' then raise exception 'Invalid submission payload'; end if;
  select business_id into v_business from biztrack.forms
  where id=p_form_id and status='published';
  if v_business is null or not (biztrack_private.is_owner(v_business) or biztrack_private.can(v_business,'forms.submit')) then
    raise exception 'Form is unavailable or submission is not permitted';
  end if;
  select definition into v_definition from biztrack.form_versions
    where id=p_form_version_id and form_id=p_form_id and business_id=v_business;
  if v_definition is null then raise exception 'Form version is invalid'; end if;
  if exists (
    select 1 from jsonb_object_keys(p_payload) answer_key
    where not exists (
      select 1 from jsonb_array_elements(v_definition->'fields') field
      where field->>'id' = answer_key
    )
  ) then raise exception 'Submission contains unknown fields'; end if;
  for v_field in select value from jsonb_array_elements(v_definition->'fields') loop
    if coalesce((v_field->>'required')::boolean,false)
       and (not (p_payload ? (v_field->>'id'))
            or nullif(trim(p_payload->>(v_field->>'id')),'') is null) then
      raise exception 'Required field is missing: %', v_field->>'label';
    end if;
  end loop;
  if exists(select 1 from biztrack.form_submissions where business_id=v_business and mutation_id=p_mutation_id) then
    select id into v_result from biztrack.form_submissions where business_id=v_business and mutation_id=p_mutation_id;
    return v_result;
  end if;
  insert into biztrack.form_submissions(business_id,form_id,form_version_id,created_by,mutation_id,answers)
  values(v_business,p_form_id,p_form_version_id,(select auth.uid()),p_mutation_id,p_payload)
  on conflict (business_id,mutation_id) do update set mutation_id=excluded.mutation_id
  returning id into v_result;
  return v_result;
end;
$$;

revoke all on function biztrack.save_form_definition(uuid,uuid,text,jsonb,boolean) from public, anon;
revoke all on function biztrack.sync_form_submission(uuid,uuid,uuid,jsonb) from public, anon;
grant execute on function biztrack.save_form_definition(uuid,uuid,text,jsonb,boolean) to authenticated;
grant execute on function biztrack.sync_form_submission(uuid,uuid,uuid,jsonb) to authenticated;

commit;
