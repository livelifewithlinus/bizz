#!/usr/bin/env bash
set -euo pipefail

DB_URL="${DB_URL:-postgresql://postgres:postgres@127.0.0.1:54322/postgres}"
OWNER_ID="99000000-0000-4000-8000-000000000001"
PRODUCT_ID="99000000-0000-4000-8000-000000000002"
PRODUCT_MUTATION_ID="99000000-0000-4000-8000-000000000003"
FIXTURE_FILE="/tmp/biztrack-phase3-concurrency-fixture"

command -v psql >/dev/null || { echo "psql is required"; exit 1; }
command -v pgbench >/dev/null || { echo "pgbench is required"; exit 1; }

cat > /tmp/biztrack-phase3-concurrency-setup.sql <<SQL
\\set ON_ERROR_STOP on
\\o /dev/null
insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values ('$OWNER_ID','authenticated','authenticated','phase3-concurrency@biztrack.test','',now(),'{}','{}',now(),now());
select set_config('request.jwt.claim.sub','$OWNER_ID',false);
select set_config('request.jwt.claims','{"sub":"$OWNER_ID","role":"authenticated","email":"phase3-concurrency@biztrack.test"}',false);
set role authenticated;
select biztrack.create_business('Phase 3 concurrent stock fixture','test','KES','Africa/Nairobi') as business_id \\gset
select biztrack.set_inventory_enabled(:'business_id'::uuid,true);
select biztrack.create_product(
  :'business_id'::uuid,
  '$PRODUCT_MUTATION_ID'::uuid,
  '$PRODUCT_ID'::uuid,
  'Single stock test product','P3-CONCURRENT-001','item',100,60,1
) as product_id \\gset
reset role;
\\o $FIXTURE_FILE
\\echo :business_id :product_id
\\o
SQL

psql "$DB_URL" -X -q -v ON_ERROR_STOP=1 -f /tmp/biztrack-phase3-concurrency-setup.sql
read -r BUSINESS_ID CREATED_PRODUCT_ID < "$FIXTURE_FILE"
test "$CREATED_PRODUCT_ID" = "$PRODUCT_ID"

cat > /tmp/biztrack-phase3-concurrency.sql <<SQL
BEGIN;
SELECT set_config('request.jwt.claim.sub','$OWNER_ID',true);
SELECT set_config('request.jwt.claims','{"sub":"$OWNER_ID","role":"authenticated","email":"phase3-concurrency@biztrack.test"}',true);
SET LOCAL ROLE authenticated;
DO \$\$
BEGIN
  PERFORM biztrack.post_product_sale(
    '$BUSINESS_ID'::uuid,
    gen_random_uuid(),
    now(),
    jsonb_build_array(jsonb_build_object('product_id','$PRODUCT_ID'::uuid,'quantity',1)),
    'Phase 3 concurrent stock test'
  );
EXCEPTION WHEN SQLSTATE 'P0001' THEN
  IF SQLERRM NOT LIKE 'Insufficient stock%' THEN RAISE; END IF;
END
\$\$;
COMMIT;
SQL

# Eight independent sessions race to sell the one remaining unit. Exactly one may commit.
echo "Running concurrent stock test with $(pgbench --version | head -n 1)"
pgbench -n -c 8 -j 8 -t 1 -f /tmp/biztrack-phase3-concurrency.sql "$DB_URL"

SALE_COUNT="$(psql "$DB_URL" -X -qAt -v ON_ERROR_STOP=1 -c "select count(*) from biztrack.sales where business_id='$BUSINESS_ID' and description='Phase 3 concurrent stock test' and status='paid'")"
STOCK="$(psql "$DB_URL" -X -qAt -v ON_ERROR_STOP=1 -c "select coalesce(sum(quantity),0) from biztrack.inventory_movements where business_id='$BUSINESS_ID' and product_id='$PRODUCT_ID'")"

if [[ "$SALE_COUNT" != "1" ]]; then
  echo "Expected exactly one committed sale under concurrency; got $SALE_COUNT"
  exit 1
fi
if [[ "$STOCK" != "0.0000" && "$STOCK" != "0" ]]; then
  echo "Expected final stock 0; got $STOCK"
  exit 1
fi

echo "PASS: 8 concurrent sales requests against 1 unit produced exactly 1 sale and 0 remaining stock."
