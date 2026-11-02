# نموذج البيانات — نقاء

المصدر الوحيد للحقيقة: `supabase/migrations/`. هذا الملف ملخص.

## القواعد

- المبالغ `bigint` بالدرهم (1 دينار = 1000 درهم). لا أعداد عشرية.
- `payments` إضافة فقط: لا UPDATE ولا DELETE. الاسترداد بمبلغ سالب.
- حذف منطقي (`deleted_at`) للعملاء والطلبات.
- `version` يزيد مع كل تعديل (قفل تفاؤلي).
- `branch_id` موجود في كل جدول تشغيلي. للبنود والقطع يُنسخ من الطلب بمشغّل.
- ترقيم الطلب لكل فرع: `order_no = 0` يُستبدل تلقائيًا.

## الجداول (الحالية في migration الأولى)

| الجدول | الغرض |
| --- | --- |
| branches | الفروع والعملة |
| profiles | مستخدمون بأدوار وفرع، `active=false` افتراضيًا |
| customers | العملاء، الرصيد، النقاط |
| services / garment_types / prices | الخدمات وأنواع القطع وقوائم الأسعار |
| orders | الطلب، الحالة، الإجمالي، المدفوع |
| order_items | بنود الطلب (إجمالي البند عمود محسوب) |
| pieces | القطعة بباركود فريد ومرحلة حالية |
| piece_events | سجل نقل القطعة بين المراحل |
| payments | المدفوعات |
| expenses | المصروفات |
| audit_log | سجل تدقيق للطلبات والعملاء والمدفوعات والأسعار |
| order_counters | عدّاد ترقيم لكل فرع (لا وصول مباشر) |

## الجداول المخطط لها (مراحل لاحقة)

deliveries، claims، inventory_items، inventory_movements، equipment، maintenance، attendance، payroll. تُضاف بـ migrations في مراحلها.

## تدفق الحالات

قطعة: `received → sorting → processing → drying_ironing → quality → ready → delivered`.
طلب: `received → in_progress → ready → delivered` (وتُلغى بـ `cancelled`)، ويُحسب من حالات قطعه تلقائيًا.

## الصلاحيات

انظر `docs/SECURITY.md`.
