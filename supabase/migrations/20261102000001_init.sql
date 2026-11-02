-- =====================================================================
-- نظام ERP للمغسلة والمصبغة وغسيل الأحذية  |  المرحلة 1: الأساس
-- يُنفَّذ في Supabase: SQL Editor > New query > Run
-- ملاحظة: كل المبالغ أعداد صحيحة بوحدة "درهم" (1 دينار ليبي = 1000 درهم)
--         لتفادي أخطاء الكسور العشرية.
-- =====================================================================

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------
-- 1) الأنواع
-- ---------------------------------------------------------------------
create type user_role     as enum ('owner','manager','cashier','worker','driver');
create type service_kind  as enum ('laundry','dry_clean','shoes');
create type order_status  as enum ('received','in_progress','ready','delivered','cancelled');
create type piece_stage   as enum ('received','sorting','processing','drying_ironing','quality','ready','delivered');
create type pay_method    as enum ('cash','card','transfer','wallet');

-- ---------------------------------------------------------------------
-- 2) دوال مساعدة عامة
-- ---------------------------------------------------------------------
create or replace function set_updated_at() returns trigger
language plpgsql as $$
begin
  new.updated_at := now();
  new.version := coalesce(old.version, 0) + 1;   -- قفل تفاؤلي لمنع تعارض التعديل
  return new;
end $$;

-- ---------------------------------------------------------------------
-- 3) الفروع والمستخدمون
-- ---------------------------------------------------------------------
create table branches (
  id         uuid primary key default gen_random_uuid(),
  name       text not null,
  address    text,
  phone      text,
  currency   text not null default 'LYD',
  created_at timestamptz not null default now()
);

create table profiles (
  id         uuid primary key references auth.users(id) on delete cascade,
  full_name  text not null default '',
  role       user_role not null default 'worker',
  branch_id  uuid references branches(id),
  active     boolean not null default false,   -- الحساب الجديد معطّل حتى يفعّله المالك
  created_at timestamptz not null default now()
);

-- دوال الصلاحيات (security definer لتفادي تكرار RLS على profiles)
create or replace function auth_role() returns user_role
language sql stable security definer set search_path = public as $$
  select role from profiles where id = auth.uid() and active
$$;

create or replace function auth_branch() returns uuid
language sql stable security definer set search_path = public as $$
  select branch_id from profiles where id = auth.uid() and active
$$;

create or replace function can_access(b uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from profiles p
    where p.id = auth.uid() and p.active
      and (p.role = 'owner' or p.branch_id = b)
  )
$$;

create or replace function has_role(variadic roles user_role[]) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(auth_role() = any(roles), false)
$$;

-- إنشاء ملف تعريف تلقائي عند تسجيل مستخدم جديد (غير مفعّل)
create or replace function handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into profiles (id, full_name)
  values (new.id, coalesce(new.raw_user_meta_data->>'full_name', ''));
  return new;
end $$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function handle_new_user();

-- ---------------------------------------------------------------------
-- 4) العملاء والخدمات والأسعار
-- ---------------------------------------------------------------------
create table customers (
  id         uuid primary key default gen_random_uuid(),
  branch_id  uuid not null references branches(id),
  full_name  text not null,
  phone      text not null,
  address    text,
  notes      text,
  wallet     bigint not null default 0,        -- رصيد مسبق الدفع (درهم)
  points     integer not null default 0,
  deleted_at timestamptz,
  version    integer not null default 1,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (branch_id, phone)
);
create index customers_phone_idx on customers (phone);
create index customers_name_idx  on customers using gin (to_tsvector('simple', full_name));

create table services (
  id        uuid primary key default gen_random_uuid(),
  name      text not null,                     -- مثال: غسيل وكي
  kind      service_kind not null,
  active    boolean not null default true,
  unique (name, kind)
);

create table garment_types (
  id     uuid primary key default gen_random_uuid(),
  name   text not null unique,                 -- قميص، بنطلون، بدلة، حذاء رياضي...
  kind   service_kind not null,
  active boolean not null default true
);

create table prices (
  id              uuid primary key default gen_random_uuid(),
  branch_id       uuid not null references branches(id),
  service_id      uuid not null references services(id),
  garment_type_id uuid not null references garment_types(id),
  price           bigint not null check (price >= 0),
  express_price   bigint check (express_price >= 0),   -- سعر الخدمة المستعجلة
  unique (branch_id, service_id, garment_type_id)
);

-- ---------------------------------------------------------------------
-- 5) الطلبات والبنود والقطع
-- ---------------------------------------------------------------------
create table order_counters (
  branch_id uuid primary key references branches(id),
  last_no   bigint not null default 0
);

create or replace function next_order_no(b uuid) returns bigint
language plpgsql security definer set search_path = public as $$
declare n bigint;
begin
  insert into order_counters (branch_id, last_no) values (b, 1)
  on conflict (branch_id) do update set last_no = order_counters.last_no + 1
  returning last_no into n;
  return n;
end $$;

create table orders (
  id            uuid primary key default gen_random_uuid(),
  branch_id     uuid not null references branches(id),
  order_no      bigint not null default 0,   -- 0 = يُرقَّم تلقائيًا بالمشغّل
  customer_id   uuid not null references customers(id),
  status        order_status not null default 'received',
  express       boolean not null default false,
  subtotal      bigint not null default 0 check (subtotal >= 0),
  discount      bigint not null default 0 check (discount >= 0),
  total         bigint not null default 0 check (total >= 0),
  paid          bigint not null default 0 check (paid >= 0),
  promised_at   timestamptz,
  delivered_at  timestamptz,
  notes         text,
  created_by    uuid references profiles(id),
  deleted_at    timestamptz,
  version       integer not null default 1,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  unique (branch_id, order_no),
  check (discount <= subtotal)
);
create index orders_customer_idx on orders (customer_id);
create index orders_status_idx   on orders (branch_id, status);
create index orders_created_idx  on orders (branch_id, created_at desc);

create table order_items (
  id              uuid primary key default gen_random_uuid(),
  order_id        uuid not null references orders(id) on delete cascade,
  branch_id       uuid not null references branches(id),
  service_id      uuid not null references services(id),
  garment_type_id uuid not null references garment_types(id),
  qty             integer not null default 1 check (qty > 0),
  unit_price      bigint not null check (unit_price >= 0),
  line_total      bigint generated always as (qty * unit_price) stored,
  notes           text
);
create index order_items_order_idx on order_items (order_id);

-- القطعة الواحدة = وحدة التتبع (باركود لكل قطعة)
create table pieces (
  id            uuid primary key default gen_random_uuid(),
  branch_id     uuid not null references branches(id),
  order_id      uuid not null references orders(id) on delete cascade,
  order_item_id uuid not null references order_items(id) on delete cascade,
  barcode       text not null unique default upper(encode(gen_random_bytes(5), 'hex')),
  stage         piece_stage not null default 'received',
  condition     text,                          -- ملاحظات البقع والتلف
  photo_path    text,                          -- مسار الصورة في التخزين
  created_at    timestamptz not null default now()
);
create index pieces_order_idx on pieces (order_id);
create index pieces_stage_idx on pieces (branch_id, stage);

create table piece_events (
  id         bigint generated always as identity primary key,
  piece_id   uuid not null references pieces(id) on delete cascade,
  branch_id  uuid not null references branches(id),
  stage      piece_stage not null,
  user_id    uuid references profiles(id) default auth.uid(),
  note       text,
  created_at timestamptz not null default now()
);
create index piece_events_piece_idx on piece_events (piece_id, created_at);

-- كل حدث تتبع يحدّث مرحلة القطعة، ثم حالة الطلب
create or replace function apply_piece_event() returns trigger
language plpgsql security definer set search_path = public as $$
declare oid uuid; remaining int; total_pieces int;
begin
  update pieces set stage = new.stage where id = new.piece_id returning order_id into oid;

  select count(*) filter (where stage <> 'ready' and stage <> 'delivered'),
         count(*)
    into remaining, total_pieces
    from pieces where order_id = oid;

  update orders set status = case
      when remaining = 0 and (select bool_and(stage = 'delivered') from pieces where order_id = oid) then 'delivered'::order_status
      when remaining = 0 then 'ready'::order_status
      else 'in_progress'::order_status end,
    delivered_at = case
      when remaining = 0 and (select bool_and(stage = 'delivered') from pieces where order_id = oid) then now()
      else delivered_at end
  where id = oid and status <> 'cancelled';
  return new;
end $$;

create trigger piece_event_apply
  after insert on piece_events
  for each row execute function apply_piece_event();

-- نسخ branch_id من الطلب للبنود والقطع تلقائيًا (يمنع التزوير من الواجهة)
create or replace function copy_branch_from_order() returns trigger
language plpgsql as $$
begin
  select branch_id into new.branch_id from orders where id = new.order_id;
  return new;
end $$;
create trigger order_items_branch before insert on order_items
  for each row execute function copy_branch_from_order();
create trigger pieces_branch before insert on pieces
  for each row execute function copy_branch_from_order();

-- ترقيم الطلب تلقائيًا
create or replace function assign_order_no() returns trigger
language plpgsql as $$
begin
  if new.order_no is null or new.order_no = 0 then
    new.order_no := next_order_no(new.branch_id);
  end if;
  return new;
end $$;
-- ملاحظة: order_no not null؛ نمرر 0 من الواجهة ويستبدله المشغّل
create trigger orders_assign_no before insert on orders
  for each row execute function assign_order_no();

-- ---------------------------------------------------------------------
-- 6) المدفوعات (سجل إضافة فقط: التصحيح بقيد عكسي، لا تعديل ولا حذف)
-- ---------------------------------------------------------------------
create table payments (
  id         uuid primary key default gen_random_uuid(),
  branch_id  uuid not null references branches(id),
  order_id   uuid not null references orders(id),
  method     pay_method not null,
  amount     bigint not null check (amount <> 0),   -- السالب = استرداد/عكس
  note       text,
  user_id    uuid references profiles(id) default auth.uid(),
  created_at timestamptz not null default now()
);
create index payments_order_idx on payments (order_id);
create index payments_day_idx   on payments (branch_id, created_at);

create or replace function sync_order_paid() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update orders
     set paid = (select coalesce(sum(amount), 0) from payments where order_id = new.order_id)
   where id = new.order_id;
  return new;
end $$;
create trigger payments_sync after insert on payments
  for each row execute function sync_order_paid();

-- ---------------------------------------------------------------------
-- 7) المصروفات وسجل التدقيق
-- ---------------------------------------------------------------------
create table expenses (
  id         uuid primary key default gen_random_uuid(),
  branch_id  uuid not null references branches(id),
  category   text not null,
  amount     bigint not null check (amount > 0),
  note       text,
  spent_on   date not null default current_date,
  user_id    uuid references profiles(id) default auth.uid(),
  created_at timestamptz not null default now()
);

create table audit_log (
  id         bigint generated always as identity primary key,
  table_name text not null,
  row_id     text,
  action     text not null,
  user_id    uuid default auth.uid(),
  old_data   jsonb,
  new_data   jsonb,
  created_at timestamptz not null default now()
);

create or replace function audit_row() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into audit_log (table_name, row_id, action, old_data, new_data)
  values (tg_table_name,
          coalesce((case when tg_op = 'DELETE' then old.id else new.id end)::text, ''),
          tg_op,
          case when tg_op in ('UPDATE','DELETE') then to_jsonb(old) end,
          case when tg_op in ('INSERT','UPDATE') then to_jsonb(new) end);
  return coalesce(new, old);
end $$;

create trigger audit_orders    after insert or update or delete on orders    for each row execute function audit_row();
create trigger audit_customers after insert or update or delete on customers for each row execute function audit_row();
create trigger audit_payments  after insert or update or delete on payments  for each row execute function audit_row();
create trigger audit_prices    after insert or update or delete on prices    for each row execute function audit_row();

-- مشغّلات تحديث updated_at/version
create trigger customers_touch before update on customers for each row execute function set_updated_at();
create trigger orders_touch    before update on orders    for each row execute function set_updated_at();

-- ---------------------------------------------------------------------
-- 8) الصلاحيات على مستوى الصف (RLS)
-- ---------------------------------------------------------------------
alter table branches       enable row level security;
alter table profiles       enable row level security;
alter table customers      enable row level security;
alter table services       enable row level security;
alter table garment_types  enable row level security;
alter table prices         enable row level security;
alter table order_counters enable row level security;
alter table orders         enable row level security;
alter table order_items    enable row level security;
alter table pieces         enable row level security;
alter table piece_events   enable row level security;
alter table payments       enable row level security;
alter table expenses       enable row level security;
alter table audit_log      enable row level security;

-- الفروع
create policy branches_read  on branches for select to authenticated using (can_access(id));
create policy branches_write on branches for all    to authenticated
  using (has_role('owner')) with check (has_role('owner'));

-- الملفات الشخصية: المستخدم يرى نفسه، والمالك/المدير يرون فريقهم، والتعديل للمالك فقط
create policy profiles_read_self on profiles for select to authenticated using (id = auth.uid());
create policy profiles_read_team on profiles for select to authenticated
  using (has_role('owner','manager') and (auth_role() = 'owner' or branch_id = auth_branch()));
create policy profiles_update_owner on profiles for update to authenticated
  using (has_role('owner')) with check (has_role('owner'));

-- العملاء
create policy customers_read on customers for select to authenticated using (can_access(branch_id));
create policy customers_insert on customers for insert to authenticated
  with check (can_access(branch_id) and has_role('owner','manager','cashier'));
create policy customers_update on customers for update to authenticated
  using (can_access(branch_id) and has_role('owner','manager','cashier'))
  with check (can_access(branch_id));

-- الخدمات وأنواع القطع: قراءة للجميع، تعديل للمدير والمالك
create policy services_read  on services      for select to authenticated using (auth_role() is not null);
create policy services_write on services      for all    to authenticated
  using (has_role('owner','manager')) with check (has_role('owner','manager'));
create policy garments_read  on garment_types for select to authenticated using (auth_role() is not null);
create policy garments_write on garment_types for all    to authenticated
  using (has_role('owner','manager')) with check (has_role('owner','manager'));

create policy prices_read  on prices for select to authenticated using (can_access(branch_id));
create policy prices_write on prices for all    to authenticated
  using (can_access(branch_id) and has_role('owner','manager'))
  with check (can_access(branch_id) and has_role('owner','manager'));

-- الطلبات والبنود والقطع
create policy orders_read on orders for select to authenticated using (can_access(branch_id));
create policy orders_insert on orders for insert to authenticated
  with check (can_access(branch_id) and has_role('owner','manager','cashier'));
create policy orders_update on orders for update to authenticated
  using (can_access(branch_id) and has_role('owner','manager','cashier'))
  with check (can_access(branch_id));

create policy items_read on order_items for select to authenticated using (can_access(branch_id));
create policy items_insert on order_items for insert to authenticated
  with check (has_role('owner','manager','cashier'));

create policy pieces_read on pieces for select to authenticated using (can_access(branch_id));
create policy pieces_insert on pieces for insert to authenticated
  with check (has_role('owner','manager','cashier'));
-- تحديث القطعة يتم عبر مشغّل piece_events فقط (لا تعديل مباشر من الواجهة)

-- أحداث التتبع: عمال المحطات وغيرهم يضيفون ولا يعدلون
create policy events_read on piece_events for select to authenticated using (can_access(branch_id));
create policy events_insert on piece_events for insert to authenticated
  with check (can_access(branch_id) and has_role('owner','manager','cashier','worker','driver'));

-- المدفوعات: إضافة فقط
create policy payments_read on payments for select to authenticated
  using (can_access(branch_id) and has_role('owner','manager','cashier'));
create policy payments_insert on payments for insert to authenticated
  with check (can_access(branch_id) and has_role('owner','manager','cashier'));

-- المصروفات
create policy expenses_read on expenses for select to authenticated
  using (can_access(branch_id) and has_role('owner','manager'));
create policy expenses_insert on expenses for insert to authenticated
  with check (can_access(branch_id) and has_role('owner','manager'));

-- سجل التدقيق: قراءة للمالك والمدير فقط، والكتابة عبر المشغّلات
create policy audit_read on audit_log for select to authenticated
  using (has_role('owner','manager'));

-- منع الوصول المباشر لعدّاد الترقيم
revoke all on order_counters from anon, authenticated;
revoke all on audit_log from anon;
