# 8. Edge Functions

Run custom TypeScript code on the server.

## At a glance

```text
client ── apikey + JWT ──▶ api-gw ──▶ functions (hs-summary)
                                        │  forwards the same JWT
                                        ▼
                                      rest ──▶ db (RLS applies)
                                        │
client ◀──── calculated result (JSON) ──┘
```

Edge Functions are server-side TypeScript. Use them for logic that is hard to express as database policies, or to call external APIs.

| What the function uses to reach the database | RLS | Good for |
|---|---|---|
| The caller's JWT (this lab) | Applies | Working with the user's own data |
| The secret key | **Bypassed** | Admin tasks. Your code must check permissions itself |

## 8-1. Create a function

**Input**

```bash
mkdir -p volumes/functions/hs-summary
cat > volumes/functions/hs-summary/index.ts <<'TS'
Deno.serve(async (req) => {
  const auth = req.headers.get('Authorization')
  if (!auth) return Response.json({ error: 'login required' }, { status: 401 })
  const { name = 'guest' } = await req.json().catch(() => ({}))
  // Forward the caller's token so that RLS applies
  const res = await fetch(`${Deno.env.get('SUPABASE_URL')}/rest/v1/hs_todos?select=title,done`, {
    headers: { apikey: req.headers.get('apikey') ?? '', Authorization: auth },
  })
  const todos = await res.json()
  if (!res.ok) return Response.json({ error: todos }, { status: res.status })
  return Response.json({ message: `Hello ${name}`, total: todos.length, done: todos.filter((t) => t.done).length })
})
TS
ls volumes/functions
```

**Output**

```text
deno.jsonc
hello
hs-summary
main
```

**Explanation**

Put a file at `volumes/functions/<name>/index.ts` and call it at `/functions/v1/<name>`. No container restart was needed here.

## 8-2. Call it as each user

**Input**

```bash
for who in ALICE BOB; do
  curl -s -w '  HTTP %{http_code}\n' -X POST "$URL/functions/v1/hs-summary" -H "apikey: $PUB" -H "Authorization: Bearer ${!who}" \
    -H 'Content-Type: application/json' -d "{\"name\":\"$who\"}"
done
```

**Output**

```text
{"message":"Hello ALICE","total":3,"done":2}  HTTP 200
{"message":"Hello BOB","total":2,"done":0}  HTTP 200
```

**Explanation**

The same function counts 3 todos for Alice and 2 for Bob. It forwards the caller's token, so RLS applies. If a function uses the secret key, RLS is bypassed and your code must check permissions itself.

## 8-3. Call it without logging in

**Input**

```bash
curl -s -w '  HTTP %{http_code}\n' -X POST "$URL/functions/v1/hs-summary" -H "apikey: $PUB"
```

**Output**

```text
{"error":"login required"}  HTTP 401
```

**Explanation**

The function code returns this 401. The server has `FUNCTIONS_VERIFY_JWT=false`, so it does not check login tokens automatically. This code checks only that a token is present and leaves the real verification to the REST service it calls.

## 8-4. View function logs

**Input**

```bash
docker compose logs functions --since 1m --no-log-prefix | tail -8 | cut -c1-300
```

**Output**

```text
{"schema":"supabase.edge.logs.v1","stream":"runtime","timestamp":"2026-12-16T07:32:09.959Z","msg":"booted (time: 2174ms)","metadata":{"function_id":"hello","execution_id":"d0c652d3-9d36-4af4-8509-6c2309f5f610","event_type":"Boot","level":"info","boot_time":2174}}
{"schema":"supabase.edge.logs.v1","stream":"runtime","timestamp":"2026-12-16T07:32:09.994Z","msg":"Hello from Functions!\n","metadata":{"function_id":"hello","execution_id":"d0c652d3-9d36-4af4-8509-6c2309f5f610","event_type":"Log","level":"info"}}
{"schema":"supabase.edge.logs.v1","stream":"request","timestamp":"2026-12-16T07:32:10.036Z","msg":"GET /hello 200","metadata":{"function_id":"hello","request_id":"757d15af-d4b7-4fe9-a514-64f7187251e2","execution_id":"d0c652d3-9d36-4af4-8509-6c2309f5f610","request":{"method":"GET","pathname":"/hello"
{"schema":"supabase.edge.logs.v1","stream":"runtime","timestamp":"2026-12-16T07:32:52.872Z","msg":"booted (time: 28ms)","metadata":{"function_id":"hs-summary","execution_id":"54f95b3a-e1da-4d95-a8ea-9cd9b780703a","event_type":"Boot","level":"info","boot_time":28}}
{"schema":"supabase.edge.logs.v1","stream":"request","timestamp":"2026-12-16T07:32:52.885Z","msg":"POST /hs-summary 200","metadata":{"function_id":"hs-summary","request_id":"70ba83d7-39ef-4a8f-8053-44485add9bea","execution_id":"54f95b3a-e1da-4d95-a8ea-9cd9b780703a","request":{"method":"POST","pathna
{"schema":"supabase.edge.logs.v1","stream":"request","timestamp":"2026-12-16T07:32:52.901Z","msg":"POST /hs-summary 200","metadata":{"function_id":"hs-summary","request_id":"3cba23e4-1e75-4294-b3ad-388fcb27d0c8","execution_id":"54f95b3a-e1da-4d95-a8ea-9cd9b780703a","request":{"method":"POST","pathna
{"schema":"supabase.edge.logs.v1","stream":"request","timestamp":"2026-12-16T07:32:52.918Z","msg":"POST /hs-summary 401","metadata":{"function_id":"hs-summary","request_id":"a5508440-e5df-4b00-a4ea-92d22f3aec4b","execution_id":"54f95b3a-e1da-4d95-a8ea-9cd9b780703a","request":{"method":"POST","pathna
```

**Explanation**

`booted` shows how long the function took to start. The first call to `hello` in 1-3 took 2174 ms, and `hs-summary` took 28 ms. Later requests reused the same running instance (`execution_id`).

---

[Previous](07-realtime.md) | [Index](README.md) | [Next](09-operations.md)
