# CHANGELOG

## غير منشور

- قُبلت قرارات ADR 0001 إلى 0011 بموافقة المالك (2026-11-03). المفتوح: وجهة النسخ الاحتياطي، النطاق المخصص، منطقة Supabase، الطابعة الفعلية.

- ملفات الأساس: README، PRD، ARCHITECTURE، DATA_MODEL، SECURITY، RUNBOOK، ADR 0001–0009، ROADMAP، AGENTS.
- migration أولى: الجداول والمشغّلات وRLS (`supabase/migrations/20261102000001_init.sql`).
- اختبارات SQL أولى في `supabase/tests/`.
- CI على GitHub Actions.
- ADR 0010 (TLS وCSP) وقالب `_headers` وسكربت فحصه `scripts/check-headers.sh`.
- ADR 0011 (أنماط التصميم: Strategy وغيره) مع الفجوات المعروفة في migration الأولى.
- `docs/NFR.md`: التوسع والتوفر والأداء.
