-- BizTrack payment-method contract checks. Run after all BizTrack migrations.
begin;
select plan(6);
select has_table('biztrack','sale_payment_methods','sale payment methods are stored separately from legacy sales');
select has_function('biztrack','post_product_sale_with_payment',array['uuid','uuid','timestamp with time zone','jsonb','text','text'],'sale posting accepts an explicit payment method');
select has_function('biztrack','list_product_sale_payments',array['uuid','integer'],'payment history is exposed through a permission-checked RPC');
select has_function('biztrack','product_sales_payment_analytics',array['uuid','date','date'],'Owner payment totals are available for reporting');
select has_function('biztrack','list_product_sales_by_payment',array['uuid','text','date','date','integer'],'Owner can inspect individual cash and M-Pesa transactions for manual reconciliation');
select throws_ok(
  $test$select biztrack.post_product_sale_with_payment(
    null,null,null,'[]'::jsonb,'crypto','Product sale'
  )$test$,
  'P0001','Unsupported payment method',
  'unsupported payment methods are rejected before a sale is posted'
);
select * from finish();
rollback;
