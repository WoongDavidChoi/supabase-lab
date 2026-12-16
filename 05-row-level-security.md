# 5. Row Level Security (RLS)

Make each user see only their own rows.

## At a glance

```text
Alice's request (JWT: sub = Alice's ID)
  │
  ▼
① Does the role have table permission (GRANT)?   no → error
  │ yes
  ▼
② Does an RLS policy allow this row?             no → hidden from reads, error on insert
  │ yes
  ▼
Only Alice's rows are returned
```

There are two checks. **GRANT covers the whole table**, and **RLS covers each row**. A request must pass both.

| State | Not logged in | Alice | Secret key |
|---|---|---|---|
| RLS off (5-2) | Sees all | Sees all | Sees all |
| RLS on, no policy (5-3) | Sees none | Sees none | Sees all |
| RLS on, owner-only policy (5-5) | Sees none | **Sees only their own** | Sees all |

## 5-1. Assign an owner to each todo

**Input**

```bash
db <<SQL
update hs_todos set owner_id = '$ALICE_ID' where id in (1,2);
update hs_todos set owner_id = '$BOB_ID'   where id = 3;
select id, title, left(owner_id::text,8) as owner from hs_todos order by id;
SQL
```

**Output**

```text
UPDATE 2
UPDATE 1
 id |      title       |  owner   
----+------------------+----------
  1 | install supabase | e1adc4a5
  2 | learn RLS        | e1adc4a5
  3 | write report     | 83e71043
(3 rows)
```

**Explanation**

Alice now owns 2 todos and Bob owns 1.

## 5-2. Read before enabling RLS

**Input**

```bash
get() { curl -s "$URL/rest/v1/hs_todos?select=id,title&order=id" -H "apikey: $PUB" "$@"; echo; }
echo "anon : $(get)"; echo "alice: $(get -H "Authorization: Bearer $ALICE")"
```

**Output**

```text
anon : [{"id":1,"title":"install supabase"}, 
 {"id":2,"title":"learn RLS"}, 
 {"id":3,"title":"write report"}]
alice: [{"id":1,"title":"install supabase"}, 
 {"id":2,"title":"learn RLS"}, 
 {"id":3,"title":"write report"}]
```

**Explanation**

`owner_id` is filled in, but no rule uses it yet, so everyone still sees everything.

## 5-3. Enable RLS without a policy

**Input**

```bash
db -c 'alter table public.hs_todos enable row level security'
echo "anon : $(get)"; echo "alice: $(get -H "Authorization: Bearer $ALICE")"
```

**Output**

```text
ALTER TABLE
anon : []
alice: []
```

**Explanation**

Once RLS is on, **everything is blocked by default**. Reads return an empty list, not an error. If you get `[]` when you know data exists, check the policies first.

## 5-4. Add owner-only policies

**Input**

```bash
db <<'SQL'
create policy hs_own_select on public.hs_todos for select to authenticated using ((select auth.uid()) = owner_id);
create policy hs_own_insert on public.hs_todos for insert to authenticated with check ((select auth.uid()) = owner_id);
create policy hs_own_update on public.hs_todos for update to authenticated using ((select auth.uid()) = owner_id) with check ((select auth.uid()) = owner_id);
create policy hs_own_delete on public.hs_todos for delete to authenticated using ((select auth.uid()) = owner_id);
alter table public.hs_todos alter column owner_id set default auth.uid();
select policyname, cmd, roles, qual, with_check from pg_policies where tablename='hs_todos' order by 1;
SQL
```

**Output**

```text
CREATE POLICY
CREATE POLICY
CREATE POLICY
CREATE POLICY
ALTER TABLE
  policyname   |  cmd   |      roles      |                   qual                   |                with_check                
---------------+--------+-----------------+------------------------------------------+------------------------------------------
 hs_own_delete | DELETE | {authenticated} | (( SELECT auth.uid() AS uid) = owner_id) | 
 hs_own_insert | INSERT | {authenticated} |                                          | (( SELECT auth.uid() AS uid) = owner_id)
 hs_own_select | SELECT | {authenticated} | (( SELECT auth.uid() AS uid) = owner_id) | 
 hs_own_update | UPDATE | {authenticated} | (( SELECT auth.uid() AS uid) = owner_id) | (( SELECT auth.uid() AS uid) = owner_id)
(4 rows)
```

**Explanation**

- `using`: checks which **existing rows** can be accessed.
- `with check`: checks whether the **values being saved** are allowed.
- `auth.uid()`: the current user's ID, taken from `sub` in the JWT.
- `default auth.uid()`: fills in the owner automatically when a todo is added.

## 5-5. Send the same request as different users

**Input**

```bash
echo "anon  : $(get)"
echo "alice : $(get -H "Authorization: Bearer $ALICE")"
echo "bob   : $(get -H "Authorization: Bearer $BOB")"
echo "secret: $(curl -s "$URL/rest/v1/hs_todos?select=id,title&order=id" -H "apikey: $SEC")"
```

**Output**

```text
anon  : []
alice : [{"id":1,"title":"install supabase"}, 
 {"id":2,"title":"learn RLS"}]
bob   : [{"id":3,"title":"write report"}]
secret: [{"id":1,"title":"install supabase"}, 
 {"id":2,"title":"learn RLS"}, 
 {"id":3,"title":"write report"}]
```

**Explanation**

The URL is the same, but the results differ. The database filtered the rows, not the app. The secret key bypasses RLS, so it sees all of them.

## 5-6. Try to change Alice's data as Bob

**Input**

```bash
echo '[1] insert as alice'
curl -s -w '\nHTTP %{http_code}\n' -X POST "$URL/rest/v1/hs_todos" -H "apikey: $PUB" -H "Authorization: Bearer $BOB" \
  -H 'Content-Type: application/json' -d "{\"project_id\":1,\"title\":\"fake\",\"owner_id\":\"$ALICE_ID\"}"
echo '[2] update alice todo'
curl -s -w '\nHTTP %{http_code}\n' -X PATCH "$URL/rest/v1/hs_todos?id=eq.2" -H "apikey: $PUB" -H "Authorization: Bearer $BOB" \
  -H 'Content-Type: application/json' -H 'Prefer: return=representation' -d '{"title":"hacked"}'
db -c 'select id, title from hs_todos where id = 2'
```

**Output**

```text
[1] insert as alice
{"code":"42501","details":null,"hint":null,"message":"new row violates row-level security policy for table \"hs_todos\""}
HTTP 403
[2] update alice todo
[]
HTTP 200
 id |   title   
----+-----------
  2 | learn RLS
(1 row)
```

**Explanation**

- **Insert**: Bob tried to save a row under Alice's name. `with check` blocked it with 403.
- **Update**: the status is 200 but the body is `[]`. To Bob, Alice's row does not exist, so the request **succeeded and updated 0 rows**. The original is unchanged.

To confirm an update, check the returned rows as well as the status code.

## 5-7. Simulate Alice in SQL

**Input**

```bash
db <<SQL
begin;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"$ALICE_ID","role":"authenticated"}', true) is not null as claims_set;
select auth.uid() = '$ALICE_ID' as i_am_alice, count(*) as visible_rows from hs_todos;
explain (costs off) select * from hs_todos;
rollback;
SQL
```

**Output**

```text
BEGIN
SET
 claims_set 
------------
 t
(1 row)

 i_am_alice | visible_rows 
------------+--------------
 t          |            2
(1 row)

                QUERY PLAN                
------------------------------------------
 Seq Scan on hs_todos
   Filter: ((InitPlan 1).col1 = owner_id)
   InitPlan 1
     ->  Result
(4 rows)

ROLLBACK
```

**Explanation**

This repeats in SQL what the REST service does. After setting the role and user information, `auth.uid()` returns Alice's ID. The `Filter` in the query plan shows that the policy is added to the query like a `where` condition. This is useful for debugging RLS.

## 5-8. Write to a table without RLS

**Input**

```bash
curl -s -w '\nHTTP %{http_code}\n' -X POST "$URL/rest/v1/hs_projects" -H "apikey: $PUB" \
  -H 'Content-Type: application/json' -H 'Prefer: return=representation' -d '{"name":"anon was here"}'
```

**Output**

```text
[{"id":3,"name":"anon was here"}]
HTTP 201
```

**Explanation**

RLS was enabled on the todos but not on `hs_projects`, so someone who was not logged in could add data. **You must enable RLS on each table separately.**

## 5-9. Enable RLS and try again

**Input**

```bash
db <<'SQL'
delete from hs_projects where name = 'anon was here';
alter table public.hs_projects enable row level security;
create policy hs_projects_read on public.hs_projects for select to authenticated using (true);
SQL
curl -s -w '\nHTTP %{http_code}\n' -X POST "$URL/rest/v1/hs_projects" -H "apikey: $PUB" -H 'Content-Type: application/json' -d '{"name":"anon again"}'
echo "anon : $(curl -s "$URL/rest/v1/hs_projects?select=name" -H "apikey: $PUB")"
echo "alice: $(curl -s "$URL/rest/v1/hs_projects?select=name" -H "apikey: $PUB" -H "Authorization: Bearer $ALICE")"
```

**Output**

```text
DELETE 1
ALTER TABLE
CREATE POLICY
{"code":"42501","details":null,"hint":null,"message":"new row violates row-level security policy for table \"hs_projects\""}
HTTP 401
anon : []
alice: [{"name":"study"}, 
 {"name":"work"}]
```

**Explanation**

RLS is now on, and only logged-in users can read. Anonymous inserts are rejected, anonymous reads return `[]`, and Alice can see the list. In 5-6, Bob was logged in and got 403; this request had no login and got 401.

This step ran after 9-1 through 9-7, so the `hs_projects` calls in 9-4 show the result before RLS was enabled.

---

[Previous](04-auth.md) | [Index](README.md) | [Next](06-storage.md)
