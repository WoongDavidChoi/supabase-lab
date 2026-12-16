# 3. REST API

Read and change table data over HTTP, with no server code.

## At a glance

```text
GET /rest/v1/hs_todos?done=eq.false
  │
  ▼
api-gw   checks the apikey
  │
  ▼
rest     turns the URL into SQL and picks a role (anon / authenticated / service_role)
  │
  ▼
db       select ... from hs_todos where done = false  (checks permissions and RLS)
  │
  ▼
JSON response
```

The `rest` service (PostgREST) reads the table structure and creates the API automatically. No server code was written.

| HTTP method | SQL | Success code in this lab |
|---|---|---|
| `GET` | `select` | 200, or 206 for a partial result |
| `POST` | `insert` | 201 |
| `PATCH` | `update` | 200, or 204 with no body |
| `DELETE` | `delete` | 204 |

## 3-1. Read rows with the public key

**Input**

```bash
curl -s -w '\nHTTP %{http_code}\n' "$URL/rest/v1/hs_todos?select=id,title,done" -H "apikey: $PUB"
```

**Output**

```text
[{"id":2,"title":"learn RLS","done":false}, 
 {"id":3,"title":"write report","done":false}, 
 {"id":1,"title":"install supabase","done":true}]
HTTP 200
```

**Explanation**

All rows are returned without a login, because of the automatic permissions and disabled RLS seen in 2-6.

## 3-2. Grant table permissions explicitly

**Input**

```bash
db <<'SQL'
grant select, insert, update, delete on public.hs_projects, public.hs_todos to anon, authenticated, service_role;
notify pgrst, 'reload schema';
SQL
sleep 2
```

**Output**

```text
GRANT
NOTIFY
```

**Explanation**

The permissions already existed on this server, so **this step changes nothing here**. It is needed in environments without automatic permissions. `notify pgrst` tells the REST service to read the table structure again.

## 3-3. Filter and sort

**Input**

```bash
curl -s "$URL/rest/v1/hs_todos?select=id,title,done&done=eq.false&order=id.desc" -H "apikey: $PUB" | jq -c '.[]'
```

**Output**

```text
{"id":3,"title":"write report","done":false}
{"id":2,"title":"learn RLS","done":false}
```

**Explanation**

Conditions in the URL become SQL.

| URL | SQL |
|---|---|
| `select=id,title,done` | `select id, title, done` |
| `done=eq.false` | `where done = false` |
| `order=id.desc` | `order by id desc` |

## 3-4. Read related data in one request

**Input**

```bash
curl -s "$URL/rest/v1/hs_projects?select=name,hs_todos(id,title)" -H "apikey: $PUB" | jq .
```

**Output**

```text
[
  {
    "name": "study",
    "hs_todos": [
      {
        "id": 2,
        "title": "learn RLS"
      },
      {
        "id": 1,
        "title": "install supabase"
      }
    ]
  },
  {
    "name": "work",
    "hs_todos": [
      {
        "id": 3,
        "title": "write report"
      }
    ]
  }
]
```

**Explanation**

Because of the foreign key, one request can return projects together with their todos.

## 3-5. Create a row

**Input**

```bash
curl -s -w '\nHTTP %{http_code}\n' -X POST "$URL/rest/v1/hs_todos" -H "apikey: $PUB" \
  -H 'Content-Type: application/json' -H 'Prefer: return=representation' \
  -d '{"project_id":1,"title":"made by REST"}'
```

**Output**

```text
[{"id":6,"project_id":1,"owner_id":null,"title":"made by REST","done":false,"created_at":"2026-12-16T07:32:13.094537+00:00"}]
HTTP 201
```

**Explanation**

201 means the row was created. The response includes the saved row because of `Prefer: return=representation`.

## 3-6. Update and delete a row

**Input**

```bash
curl -s -X PATCH "$URL/rest/v1/hs_todos?title=eq.made%20by%20REST" -H "apikey: $PUB" \
  -H 'Content-Type: application/json' -H 'Prefer: return=representation' -d '{"done":true}'; echo
curl -s -o /dev/null -w 'DELETE -> HTTP %{http_code}\n' -X DELETE "$URL/rest/v1/hs_todos?title=eq.made%20by%20REST" -H "apikey: $PUB"
```

**Output**

```text
[{"id":6,"project_id":1,"owner_id":null,"title":"made by REST","done":true,"created_at":"2026-12-16T07:32:13.094537+00:00"}]
DELETE -> HTTP 204
```

**Explanation**

The updated row was returned, and the delete returned 204 (success, no body). **Without a condition, many rows can change at once**, so always check the filter in the URL.

## 3-7. Count and paginate

**Input**

```bash
curl -s -i "$URL/rest/v1/hs_todos?select=id&order=id&limit=2" -H "apikey: $PUB" -H 'Prefer: count=exact' | grep -iE '^HTTP|content-range|^\['
```

**Output**

```text
HTTP/1.1 206 Partial Content
content-range: 0-1/3
[{"id":1}, 
```

**Explanation**

`content-range: 0-1/3` means rows 0 to 1 out of 3 were returned. The status is 206 instead of 200 because the result is partial. `grep` kept only the first line of the body, so the second row is not shown.

## 3-8. Call a database function

**Input**

```bash
db <<'SQL'
create function public.hs_stats() returns json language sql stable as
$$ select json_build_object('total', count(*), 'done', count(*) filter (where done)) from public.hs_todos $$;
grant execute on function public.hs_stats() to anon, authenticated;
notify pgrst, 'reload schema';
SQL
sleep 2
curl -s -X POST "$URL/rest/v1/rpc/hs_stats" -H "apikey: $PUB"
```

**Output**

```text
CREATE FUNCTION
GRANT
NOTIFY
{"total" : 3, "done" : 1}
```

**Explanation**

Database functions are called at `/rest/v1/rpc/<function name>`. They are useful for doing several queries or calculations in one call.

---

[Previous](02-database.md) | [Index](README.md) | [Next](04-auth.md)
