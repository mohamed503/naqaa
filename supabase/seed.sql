-- بيانات أولية للتجربة. نفّذه بعد schema.sql.
-- بعد إنشاء أول مستخدم (من Authentication > Users)، فعّله كمالك بهذا الأمر:
--   update profiles set role = 'owner', active = true,
--          branch_id = (select id from branches limit 1)
--   where id = '<معرّف المستخدم>';

insert into branches (name, address, phone) values ('الفرع الرئيسي', 'طرابلس', null);

insert into services (name, kind) values
  ('غسيل وكي',        'laundry'),
  ('كي فقط',          'laundry'),
  ('تنظيف جاف',       'dry_clean'),
  ('إزالة بقع',       'dry_clean'),
  ('تنظيف حذاء',      'shoes'),
  ('تلميع وترميم',    'shoes');

insert into garment_types (name, kind) values
  ('قميص', 'laundry'), ('بنطلون', 'laundry'), ('ثوب', 'laundry'), ('فستان', 'laundry'),
  ('بدلة', 'dry_clean'), ('معطف', 'dry_clean'), ('ستارة', 'dry_clean'), ('بطانية', 'dry_clean'),
  ('حذاء رياضي', 'shoes'), ('حذاء جلد', 'shoes'), ('حذاء نسائي', 'shoes');

-- أمثلة أسعار (بالدرهم: 2000 = 2 دينار). عدّلها بأسعار محلك.
insert into prices (branch_id, service_id, garment_type_id, price, express_price)
select b.id, s.id, g.id, v.price, v.express
from (values
  ('غسيل وكي','قميص',2000,3000), ('غسيل وكي','بنطلون',2500,3500),
  ('غسيل وكي','ثوب',3000,4500),  ('تنظيف جاف','بدلة',12000,18000),
  ('تنظيف جاف','معطف',10000,15000), ('تنظيف حذاء','حذاء رياضي',8000,12000),
  ('تنظيف حذاء','حذاء جلد',10000,15000)
) as v(service, garment, price, express)
join services s      on s.name = v.service
join garment_types g on g.name = v.garment
cross join (select id from branches limit 1) b;
