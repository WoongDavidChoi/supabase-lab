#!/bin/bash
# Usage: bash cleanup.sh
# Removes only the objects created in this lab (names start with hs_ or hs-).
# If Supabase is installed elsewhere, set SUPABASE_DIR first.
cd "${SUPABASE_DIR:-/root/supabase/docker}" || exit 1
URL=http://localhost:8000; SEC=$(grep '^SUPABASE_SECRET_KEY=' .env | cut -d= -f2-)
for b in hs-private hs-public; do
  curl -s -X POST "$URL/storage/v1/bucket/$b/empty" -H "apikey: $SEC"; sleep 2
  curl -s -X DELETE "$URL/storage/v1/bucket/$b" -H "apikey: $SEC"; echo
done
docker exec -i supabase-db psql -U postgres -d postgres <<'SQL'
drop policy if exists hs_files_select on storage.objects;
drop policy if exists hs_files_insert on storage.objects;
drop function if exists public.hs_stats();
drop table if exists public.hs_todos, public.hs_projects;
delete from auth.users where email in ('hs_alice@example.com','hs_bob@example.com','hs_carol@example.com');
drop database if exists hs_restore;
SQL
rm -rf volumes/functions/hs-summary /root/hs-realtime /root/hs_backup.sql /tmp/hs_hello.txt /tmp/hs_listen.log
