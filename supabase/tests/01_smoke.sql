-- اختبارات SQL الأساسية. أي فشل = raise exception = فشل CI.
-- تعمل بعد: الستاب، migrations، seed.
\set ON_ERROR_STOP on

create or replace function pg_temp.assert(cond boolean, msg text) returns void
language plpgsql as $$ begin if not coalesce(cond, false) then raise exception 'فشل الاختبار: %', msg; end if; end $$;

-- ---------- تجهيز: مالك + كاشير + مستخدم غير مفعّل ----------
insert into auth.users(id) values
  ('00000000-0000-0000-0000-000000000001'),   -- مالك
  ('00000000-0000-0000-0000-000000000002'),   -- غير مفعّل
  ('00000000-0000-0000-0000-000000000003'),   -- كاشير
  ('00000000-0000-0000-0000-000000000004');   -- عامل محطة

update profiles set role='owner',  active=true, branch_id=(select id from branches limit 1) where id='00000000-0000-0000-0000-000000000001';
update profiles set role='cashier',active=true, branch_id=(select id from branches limit 1) where id='00000000-0000-0000-0000-000000000003';
update profiles set role='worker', active=true, branch_id=(select id from branches limit 1) where id='00000000-0000-0000-0000-000000000004';

select pg_temp.assert((select active from profiles where id='00000000-0000-0000-0000-000000000002') = false,
  'الحساب الجديد يجب أن يكون غير مفعّل');

-- ---------- طلب بقطعتين ----------
insert into customers(branch_id, full_name, phone)
  select id, 'عميل تجريبي', '0910000000' from branches;

with o as (
  insert into orders(branch_id, customer_id, subtotal, total)
  select b.id, c.id, 4000, 4000 from branches b, customers c returning id),
i as (
  insert into order_items(order_id, service_id, garment_type_id, qty, unit_price)
  select o.id, (select id from services where name='غسيل وكي'),
         (select id from garment_types where name='قميص'), 2, 2000 from o
  returning id, order_id)
insert into pieces(order_id, order_item_id)
  select order_id, id from i union all select order_id, id from i;

select pg_temp.assert((select order_no from orders) = 1, 'الترقية التلقائية تبدأ من 1');
select pg_temp.assert((select line_total from order_items) = 4000, 'إجمالي البند = الكمية × السعر');
select pg_temp.assert((select count(*) from pieces) = 2, 'قطعتان');

-- ---------- حالة الطلب تتبع القطع ----------
insert into piece_events(piece_id, branch_id, stage)
  select id, branch_id, 'ready' from pieces order by id limit 1;
select pg_temp.assert((select status from orders) = 'in_progress', 'قطعة جاهزة من اثنتين = in_progress');

insert into piece_events(piece_id, branch_id, stage)
  select id, branch_id, 'ready' from pieces where stage <> 'ready';
select pg_temp.assert((select status from orders) = 'ready', 'كل القطع جاهزة = ready');

insert into piece_events(piece_id, branch_id, stage)
  select id, branch_id, 'delivered' from pieces;
select pg_temp.assert((select status from orders) = 'delivered', 'كل القطع مسلّمة = delivered');
select pg_temp.assert((select delivered_at is not null from orders), 'delivered_at يُملأ');

-- ---------- المدفوعات ----------
insert into payments(branch_id, order_id, method, amount)
  select branch_id, id, 'cash', 3000 from orders;
select pg_temp.assert((select paid from orders) = 3000, 'دفع جزئي');
insert into payments(branch_id, order_id, method, amount)
  select branch_id, id, 'cash', 1000 from orders;
select pg_temp.assert((select paid from orders) = 4000, 'دفع كامل');
insert into payments(branch_id, order_id, method, amount)
  select branch_id, id, 'cash', -500 from orders;
select pg_temp.assert((select paid from orders) = 3500, 'استرداد بقيد سالب');

-- قيود المال
do $$ begin
  begin
    update orders set discount = 999999 where true;
    raise exception 'لم يُرفض خصم أكبر من المجموع';
  exception when check_violation then null; end;
  begin
    insert into payments(branch_id, order_id, method, amount)
      select branch_id, id, 'cash', 0 from orders;
    raise exception 'لم تُرفض دفعة بمبلغ صفر';
  exception when check_violation then null; end;
end $$;

select pg_temp.assert((select count(*) from audit_log) > 0, 'سجل التدقيق يمتلئ');

-- ---------- الصلاحيات (RLS) ----------
grant usage on schema public to authenticated;
grant select, insert, update on all tables in schema public to authenticated;
grant usage on all sequences in schema public to authenticated;
grant usage on schema auth to authenticated;

set role authenticated;

-- مستخدم غير مفعّل لا يرى شيئًا
set request.uid = '00000000-0000-0000-0000-000000000002';
select pg_temp.assert((select count(*) from orders) = 0,    'غير المفعّل لا يرى الطلبات');
select pg_temp.assert((select count(*) from customers) = 0, 'غير المفعّل لا يرى العملاء');
select pg_temp.assert((select count(*) from payments) = 0,  'غير المفعّل لا يرى المدفوعات');
select pg_temp.assert((select count(*) from services) = 0,  'غير المفعّل لا يرى الخدمات');

-- المالك يرى
set request.uid = '00000000-0000-0000-0000-000000000001';
select pg_temp.assert((select count(*) from orders) = 1,   'المالك يرى الطلب');
select pg_temp.assert((select count(*) from audit_log) > 0, 'المالك يقرأ التدقيق');

-- الكاشير يرى المدفوعات ولا يرى التدقيق ولا المصروفات
set request.uid = '00000000-0000-0000-0000-000000000003';
select pg_temp.assert((select count(*) from payments) > 0,  'الكاشير يرى المدفوعات');
select pg_temp.assert((select count(*) from audit_log) = 0, 'الكاشير لا يقرأ التدقيق');

-- عامل المحطة لا يرى المدفوعات ولا يستطيع إضافة دفعة
set request.uid = '00000000-0000-0000-0000-000000000004';
select pg_temp.assert((select count(*) from payments) = 0, 'العامل لا يرى المدفوعات');
select pg_temp.assert((select count(*) from orders) = 1,   'العامل يرى الطلبات');
do $$ begin
  begin
    insert into payments(branch_id, order_id, method, amount)
      select branch_id, id, 'cash', 100 from orders;
    raise exception 'العامل أضاف دفعة';
  exception when insufficient_privilege then null; end;
end $$;

reset role;
select 'كل اختبارات SQL نجحت' as result;
