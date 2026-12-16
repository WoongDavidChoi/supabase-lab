# 9. Operations

Monitor, back up, restore, and check replication.

## At a glance

```text
Apps and tools ──▶ supavisor (connection pooler, 5432 / 6543)
                       │
                       ▼
                  db (primary) ── change log (WAL) ──▶ pg-standby (read-only copy)
                       │
                       └── pg_dump ──▶ backup file ──▶ restore elsewhere to verify
```

Replication and backups solve different problems, so **you need both**.

| | Replication (standby) | Backup (`pg_dump`) |
|---|---|---|
| Contents | Keeps following the primary | Data at the time of the backup |
| Server failure | Can take over quickly | Needs time to restore |
| Accidental delete | The delete is copied too | Can bring back the earlier data |

## 9-1. Check resource usage

**Input**

```bash
docker stats --no-stream --format 'table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}'
```

**Output**

```text
NAME                             CPU %     MEM USAGE / LIMIT
pg-standby                       0.86%     53.58MiB / 7.313GiB
supabase-storage                 0.04%     216.8MiB / 7.313GiB
realtime-dev.supabase-realtime   0.48%     285.4MiB / 7.313GiB
supabase-meta                    0.49%     229.1MiB / 7.313GiB
supabase-pooler                  6.34%     257.9MiB / 7.313GiB
supabase-auth                    0.02%     14.3MiB / 7.313GiB
supabase-rest                    0.14%     66.71MiB / 7.313GiB
supabase-db                      1.68%     127.4MiB / 7.313GiB
supabase-studio                  6.50%     455.9MiB / 7.313GiB
supabase-imgproxy                0.00%     138.9MiB / 7.313GiB
supabase-edge-functions          0.16%     301.1MiB / 2GiB
supabase-envoy                   4.82%     121.7MiB / 7.313GiB
```

**Explanation**

Total memory use is about 2.2 GiB. `studio` uses the most, at about 456 MiB. Only `functions` has its own limit, 2 GiB.

## 9-2. Back up the lab tables

**Input**

```bash
docker exec supabase-db pg_dump -U postgres -d postgres -t 'public.hs_*' --no-owner --no-privileges > /root/hs_backup.sql
ls -lh /root/hs_backup.sql; grep -E '^(CREATE|ALTER|COPY)' /root/hs_backup.sql
```

**Output**

```text
-rw-r--r-- 1 root root 4.7K Dec 15 23:32 /root/hs_backup.sql
CREATE TABLE public.hs_projects (
ALTER TABLE public.hs_projects ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
CREATE TABLE public.hs_todos (
ALTER TABLE public.hs_todos ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
COPY public.hs_projects (id, name) FROM stdin;
COPY public.hs_todos (id, project_id, owner_id, title, done, created_at) FROM stdin;
ALTER TABLE ONLY public.hs_projects
ALTER TABLE ONLY public.hs_projects
ALTER TABLE ONLY public.hs_todos
ALTER TABLE ONLY public.hs_todos
CREATE POLICY hs_own_delete ON public.hs_todos FOR DELETE TO authenticated USING ((( SELECT auth.uid() AS uid) = owner_id));
CREATE POLICY hs_own_insert ON public.hs_todos FOR INSERT TO authenticated WITH CHECK ((( SELECT auth.uid() AS uid) = owner_id));
CREATE POLICY hs_own_select ON public.hs_todos FOR SELECT TO authenticated USING ((( SELECT auth.uid() AS uid) = owner_id));
CREATE POLICY hs_own_update ON public.hs_todos FOR UPDATE TO authenticated USING ((( SELECT auth.uid() AS uid) = owner_id)) WITH CHECK ((( SELECT auth.uid() AS uid) = owner_id));
ALTER TABLE public.hs_todos ENABLE ROW LEVEL SECURITY;
```

**Explanation**

`pg_dump` saved the table definitions, data, and RLS policies to a SQL file. Only some tables were selected, so the `auth` schema is not included. That causes the failure in the next step.

## 9-3. Restore into a new database (fails)

**Input**

```bash
docker exec supabase-db createdb -U postgres hs_restore
docker exec -i supabase-db psql -U postgres -d hs_restore < /root/hs_backup.sql 2>&1 | grep -E 'ERROR|COPY'
for d in postgres hs_restore; do
  echo "$d: $(docker exec supabase-db psql -U postgres -d $d -Atc "select count(*)||' rows, md5='||md5(string_agg(t::text,'|' order by id)) from public.hs_todos t")"
done
```

**Output**

```text
ERROR:  schema "auth" does not exist
ERROR:  relation "public.hs_todos" does not exist
COPY 2
ERROR:  relation "public.hs_todos" does not exist
ERROR:  syntax error at or near "1"
ERROR:  relation "public.hs_todos_id_seq" does not exist
ERROR:  relation "public.hs_todos" does not exist
ERROR:  relation "public.hs_todos" does not exist
ERROR:  relation "public.hs_todos" does not exist
ERROR:  relation "public.hs_todos" does not exist
ERROR:  relation "public.hs_todos" does not exist
ERROR:  relation "public.hs_todos" does not exist
ERROR:  relation "public.hs_todos" does not exist
postgres: 5 rows, md5=c25dddf98d922a242a1303d3d2a84099
ERROR:  relation "public.hs_todos" does not exist
LINE 1: ...='||md5(string_agg(t::text,'|' order by id)) from public.hs_...
                                                             ^
hs_restore: 
```

**Explanation**

**The restore failed.** The first error, `schema "auth" does not exist`, is the cause, and the rest follow from it. The default value and policies on `hs_todos` use `auth.uid()`, which the new database does not have.

When there are many errors, **start from the top**. Step 9-8 shows the fix.

## 9-4. Restart the REST service

**Input**

```bash
docker compose restart rest 2>&1
for i in 1 2 3 4 5 6; do curl -s -o /dev/null -w "try $i: HTTP %{http_code}\n" "$URL/rest/v1/hs_projects?select=id" -H "apikey: $PUB"; sleep 1; done
echo "alice: $(get -H "Authorization: Bearer $ALICE")"
```

**Output**

```text
 Container supabase-rest Restarting 
 Container supabase-rest Started 
try 1: HTTP 503
try 2: HTTP 200
try 3: HTTP 200
try 4: HTTP 200
try 5: HTTP 200
try 6: HTTP 200
alice: [{"id":1,"title":"install supabase"}, 
 {"id":2,"title":"learn RLS"}, 
 {"id":8,"title":"realtime alice"}]
```

**Explanation**

The first request after the restart returned 503, and the service was back about 1 second later. Data is stored in the database, so restarting the REST service does not affect it.

The database container was not restarted, to avoid disturbing the existing replication setup. This lab therefore did not test whether data survives a database restart.

## 9-5. Connect through the connection pooler

**Input**

```bash
for p in 5432 6543; do
  docker exec -e PGPASSWORD="$(env_get POSTGRES_PASSWORD)" supabase-db psql -h supabase-pooler -p $p \
    -U "postgres.$(env_get POOLER_TENANT_ID)" -d postgres -Atc "select 'port $p ok, user=' || current_user"
done
```

**Output**

```text
port 5432 ok, user=postgres
port 6543 ok, user=postgres
```

**Explanation**

Connections from outside go through the connection pooler. The user name has the form `postgres.<tenant ID>`.

| Port | Mode | Good for |
|---|---|---|
| 5432 | Session: holds a connection until the client disconnects | Admin tools, long-running servers |
| 6543 | Transaction: borrows a connection for each transaction | Serverless apps with many short connections |

## 9-6. Check replication

**Input**

```bash
db -c "select application_name, state, sync_state, pg_wal_lsn_diff(sent_lsn, replay_lsn) as lag_bytes from pg_stat_replication"
docker exec pg-standby psql -U postgres -d postgres -Atc "select 'standby='||pg_is_in_recovery()||', hs_todos='||count(*) from public.hs_todos"
docker exec pg-standby psql -U postgres -d postgres -c "insert into public.hs_projects(name) values ('from standby')"
```

**Output**

```text
        application_name         |   state   | sync_state | lag_bytes 
---------------------------------+-----------+------------+-----------
 standby1                        | streaming | async      |         0
 realtime_replication_connection | streaming | async      |        -1
(2 rows)

standby=true, hs_todos=5
ERROR:  cannot execute INSERT in a read-only transaction
```

**Explanation**

The standby, created in an earlier exercise, also has the 5 rows in `hs_todos`. A standby is read-only, so the write error at the end is expected.

`async` means the primary does not wait for the standby, so the last few changes could be lost in a failure. The second row is the connection that Realtime uses to read changes.

## 9-7. Confirm that earlier data is unchanged

**Input**

```bash
db -c 'select count(*) as notes from public.notes' -c '\l' | grep -E 'notes|^ *[0-9]+$|lab|hs_'
```

**Output**

```text
 notes  
 100000
 hs_restore  | postgres       | UTF8     | icu             | en_US.UTF-8 | en_US.UTF-8 | en-US  |           | 
 lab         | postgres       | UTF8     | icu             | en_US.UTF-8 | en_US.UTF-8 | en-US  |           | 
 lab_restore | supabase_admin | UTF8     | icu             | en_US.UTF-8 | en_US.UTF-8 | en-US  |           | 
```

**Explanation**

The 100,000 rows in `notes` and the `lab` and `lab_restore` databases are unchanged. `hs_restore` was created in this lab.

## 9-8. Fix the restore

**Input**

```bash
docker exec supabase-db dropdb -U postgres hs_restore
docker exec supabase-db createdb -U postgres hs_restore
docker exec -i supabase-db psql -U postgres -d hs_restore <<'SQL'
create schema auth;
create function auth.uid() returns uuid language sql stable as
$$ select (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')::uuid $$;
SQL
docker exec supabase-db pg_dump -U postgres -d postgres -t 'public.hs_*' --no-owner --no-privileges > /root/hs_backup.sql
docker exec -i supabase-db psql -v ON_ERROR_STOP=1 -U postgres -d hs_restore < /root/hs_backup.sql 2>&1 | grep -E 'ERROR|COPY|POLICY'
for d in postgres hs_restore; do
  echo "$d: $(docker exec supabase-db psql -U postgres -d $d -Atc "select count(*)||' rows, md5='||md5(string_agg(t::text,'|' order by id)) from public.hs_todos t")"
done
```

**Output**

```text
CREATE SCHEMA
CREATE FUNCTION
COPY 2
COPY 5
CREATE POLICY
CREATE POLICY
CREATE POLICY
CREATE POLICY
CREATE POLICY
postgres: 5 rows, md5=c25dddf98d922a242a1303d3d2a84099
hs_restore: 5 rows, md5=c25dddf98d922a242a1303d3d2a84099
```

**Explanation**

The restore succeeded after `auth.uid()` was created in the new database. The row counts and `md5` values match, so the todo data is identical to the original. `ON_ERROR_STOP=1` stops at the first error so that failures are not missed.

The function created here is only for testing. For a real migration, restore into a new environment with Supabase installed, and also move the user data (`auth`) and Storage files.

## 9-9. Check replication slots

**Input**

```bash
db -c "select slot_name, slot_type, temporary, active, pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) as retained from pg_replication_slots"
```

**Output**

```text
                  slot_name                   | slot_type | temporary | active | retained 
----------------------------------------------+-----------+-----------+--------+----------
 standby1                                     | physical  | f         | t      | 0 bytes
 supabase_realtime_replication_slot_          | logical   | t         | t      | 4401 kB
 supabase_realtime_messages_replication_slot_ | logical   | t         | t      | 4401 kB
(3 rows)
```

**Explanation**

A replication slot keeps change logs (WAL) that the receiver has not read yet. `standby1` is permanent, so **if the standby stays off for a long time, logs pile up and can fill the disk**. The Realtime slots are temporary (`t`) and disappear when the connection ends.

---

[Previous](08-edge-functions.md) | [Index](README.md)
