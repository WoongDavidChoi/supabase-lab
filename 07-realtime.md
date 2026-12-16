# 7. Realtime

Receive database changes as they happen.

## At a glance

```text
Bob or Alice changes data
  │
  ▼
db ── change log (WAL) ──▶ realtime ── checks RLS ──▶ Alice, who is subscribed
                            (INSERT, UPDATE only)     (open WebSocket connection)
```

REST answers only when the client asks. Realtime keeps a connection open and **tells the client when something changes**. It suits chat, notifications, and shared screens.

| What Bob does | Does Alice receive it? | Why |
|---|---|---|
| INSERT | No | The select policy hides Bob's row |
| DELETE | **Yes, `id` only** | RLS does not apply to delete events |

## 7-1. Enable realtime for the table

**Input**

```bash
db <<'SQL'
alter publication supabase_realtime add table public.hs_todos;
select pubname, schemaname, tablename from pg_publication_tables where tablename='hs_todos';
SQL
```

**Output**

```text
ALTER PUBLICATION
      pubname      | schemaname | tablename 
-------------------+------------+-----------
 supabase_realtime | public     | hs_todos
(1 row)
```

**Explanation**

A `publication` is the list of tables whose changes are sent out. With this method, tables that are not in it send no realtime events.

## 7-2. Prepare a listener

**Input**

```bash
mkdir -p /root/hs-realtime
cat > /root/hs-realtime/listen.mjs <<'JS'
import { createClient } from '@supabase/supabase-js'
const { URL: url, PUB, TOKEN } = process.env
const sb = createClient(url, PUB, { accessToken: async () => TOKEN })
await sb.realtime.setAuth(TOKEN)
sb.channel('hs').on('postgres_changes', { event: '*', schema: 'public', table: 'hs_todos' },
  p => console.log('EVENT', p.eventType, JSON.stringify(p.new), JSON.stringify(p.old)))
  .subscribe((s, e) => console.log('STATUS', s, e?.message ?? ''))
setTimeout(() => process.exit(0), 25000)
JS
docker run --rm -v /root/hs-realtime:/app -w /app node:26-alpine npm install --silent --no-audit --no-fund @supabase/supabase-js
ls /root/hs-realtime; grep -A1 '"dependencies"' /root/hs-realtime/package.json
```

**Output**

```text
listen.mjs
node_modules
package.json
package-lock.json
  "dependencies": {
    "@supabase/supabase-js": "^2.120.1"
```

**Explanation**

The listener uses `supabase-js`, the official client. Node.js is not installed on the server, so it runs in the existing `node:26-alpine` image.

## 7-3. Change data while Alice is listening

**Input**

```bash
docker run --rm --name hs-listen --network host -e URL=$URL -e PUB=$PUB -e TOKEN=$ALICE \
  -v /root/hs-realtime:/app -w /app node:26-alpine node listen.mjs > /tmp/hs_listen.log 2>&1 &
LISTEN=$!; sleep 12
post() { curl -s -o /dev/null -w "$2 insert HTTP %{http_code}\n" -X POST "$URL/rest/v1/hs_todos" -H "apikey: $PUB" \
  -H "Authorization: Bearer $1" -H 'Content-Type: application/json' -d "{\"project_id\":1,\"title\":\"realtime $2\"}"; }
post "$ALICE" alice; post "$BOB" bob
curl -s -o /dev/null -w 'alice update HTTP %{http_code}\n' -X PATCH "$URL/rest/v1/hs_todos?title=eq.realtime%20alice" \
  -H "apikey: $PUB" -H "Authorization: Bearer $ALICE" -H 'Content-Type: application/json' -d '{"done":true}'
wait $LISTEN; echo '--- Received by Alice'; cat /tmp/hs_listen.log
```

**Output**

```text
alice insert HTTP 201
bob insert HTTP 201
alice update HTTP 204
--- Received by Alice
STATUS SUBSCRIBED 
EVENT INSERT {"id":8,"done":false,"title":"realtime alice","owner_id":"e1adc4a5-2cd3-4f4a-a372-2b77fcaaa005","created_at":"2026-12-16T07:32:39.414141+00:00","project_id":1} {}
EVENT UPDATE {"id":8,"done":true,"title":"realtime alice","owner_id":"e1adc4a5-2cd3-4f4a-a372-2b77fcaaa005","created_at":"2026-12-16T07:32:39.414141+00:00","project_id":1} {"id":8}
```

**Explanation**

Alice and Bob each added a row, but Alice received **only her own events**. The select policy from scenario 5 applies to INSERT and UPDATE.

## 7-4. Insert and delete as Bob while Alice is listening

**Input**

```bash
docker run --rm --name hs-listen --network host -e URL=$URL -e PUB=$PUB -e TOKEN=$ALICE \
  -v /root/hs-realtime:/app -w /app node:26-alpine node listen.mjs > /tmp/hs_listen.log 2>&1 &
LISTEN=$!; sleep 12
curl -s -X POST "$URL/rest/v1/hs_todos" -H "apikey: $PUB" -H "Authorization: Bearer $BOB" -H 'Content-Type: application/json' \
  -H 'Prefer: return=representation' -d '{"project_id":1,"title":"bob temp"}'; echo
curl -s -o /dev/null -w 'bob delete HTTP %{http_code}\n' -X DELETE "$URL/rest/v1/hs_todos?title=eq.bob%20temp" -H "apikey: $PUB" -H "Authorization: Bearer $BOB"
wait $LISTEN; echo '--- Received by Alice'; cat /tmp/hs_listen.log
```

**Output**

```text
[{"id":10,"project_id":1,"owner_id":"83e71043-acfc-4309-8e49-4c47b6e0cc95","title":"bob temp","done":false,"created_at":"2026-12-16T07:34:20.588229+00:00"}]
bob delete HTTP 204
--- Received by Alice
STATUS SUBSCRIBED 
EVENT DELETE {} {"id":10}
```

**Explanation**

Bob's insert was not delivered, but **the delete was delivered to Alice**. The row is already gone, so the policy cannot be checked against it. Only the `id` was sent.

If deletions or IDs are sensitive, consider filling in a `deleted_at` column instead of deleting the row.

---

[Previous](06-storage.md) | [Index](README.md) | [Next](08-edge-functions.md)
