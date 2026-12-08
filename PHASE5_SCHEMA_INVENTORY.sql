-- Phase 5 planning only: catalog metadata, no application rows or mutations.
-- Run in an authorized SQL session; never grant access just to run this query.
BEGIN TRANSACTION READ ONLY;
SELECT table_name, ordinal_position, column_name, data_type, udt_name,
       is_nullable, column_default, numeric_precision, numeric_scale
FROM information_schema.columns
WHERE table_schema='public' AND table_name IN
 ('journal_batches','journal_lines','journal_audit','transactions','period_locks',
  'ledger_links','corporate_accounts','tier_account_mappings','subsidiaries',
  'users','entity_access')
ORDER BY table_name, ordinal_position;
SELECT n.nspname AS schema_name, c.relname AS table_name, c.relrowsecurity,
       c.relforcerowsecurity, pg_get_userbyid(c.relowner) AS owner
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='public' AND c.relname IN
 ('journal_batches','journal_lines','journal_audit','transactions','period_locks',
  'ledger_links','corporate_accounts','tier_account_mappings','subsidiaries',
  'users','entity_access') ORDER BY c.relname;
SELECT c.relname AS table_name, k.conname, pg_get_constraintdef(k.oid) AS definition
FROM pg_constraint k JOIN pg_class c ON c.oid=k.conrelid
JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='public' AND c.relname IN
 ('journal_batches','journal_lines','journal_audit','transactions','period_locks',
  'ledger_links','corporate_accounts','tier_account_mappings','subsidiaries',
  'users','entity_access') ORDER BY c.relname,k.conname;
SELECT tablename,indexname,indexdef FROM pg_indexes
WHERE schemaname='public' AND tablename IN
 ('journal_batches','journal_lines','journal_audit','transactions','period_locks',
  'ledger_links','corporate_accounts','tier_account_mappings')
ORDER BY tablename,indexname;
SELECT c.relname AS table_name,t.tgname,pg_get_triggerdef(t.oid) AS definition
FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid
JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='public' AND NOT t.tgisinternal AND c.relname IN
 ('journal_batches','journal_lines','journal_audit','transactions','period_locks',
  'ledger_links','corporate_accounts','tier_account_mappings')
ORDER BY c.relname,t.tgname;
SELECT tablename,policyname,roles,cmd,qual,with_check FROM pg_policies
WHERE schemaname='public' AND tablename IN
 ('journal_batches','journal_lines','journal_audit','transactions','period_locks',
  'ledger_links','corporate_accounts','tier_account_mappings')
ORDER BY tablename,policyname;
SELECT table_name,grantee,privilege_type FROM information_schema.table_privileges
WHERE table_schema='public' AND table_name IN
 ('journal_batches','journal_lines','journal_audit','transactions','period_locks',
  'ledger_links','corporate_accounts','tier_account_mappings')
ORDER BY table_name,grantee,privilege_type;
ROLLBACK;
