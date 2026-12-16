# 1. Architecture

See which services run and how requests reach them.

## At a glance

```text
Client
  │  http://<server>:8000  (most paths need an apikey)
  ▼
api-gw (Envoy) ── /auth/v1/      → auth       login, issues tokens
               ├─ /rest/v1/      → rest       serves tables as a REST API
               ├─ /storage/v1/   → storage    stores files
               ├─ /realtime/v1/  → realtime   pushes changes as they happen
               └─ /functions/v1/ → functions  runs your own code
                                      │
                                      ▼
                                 db (PostgreSQL)
```

Supabase is not one program. It is **a set of services built around PostgreSQL**. The client needs only the gateway address, and the gateway uses the path to choose the service. `functions` uses the database only when your code does.

## 1-1. List running services

**Input**

```bash
docker compose ps --format 'table {{.Service}}\t{{.Image}}\t{{.Status}}'
```

**Output**

```text
SERVICE     IMAGE                                    STATUS
realtime    supabase/realtime:v2.177.1               Up 3 days (healthy)
auth        supabase/gotrue:v2.199.0                 Up 3 days (healthy)
db          supabase/postgres:17.6.1.136             Up 2 days (healthy)
functions   supabase/edge-runtime:v1.79.2            Up 3 days (healthy)
api-gw      envoyproxy/envoy:v1.39.6                 Up 3 days (healthy)
imgproxy    ghcr.io/imgproxy/imgproxy:v4.0.25        Up 3 days (healthy)
meta        supabase/postgres-meta:v0.100.1          Up 3 days (healthy)
supavisor   supabase/supavisor:2.10.2                Up 3 days (healthy)
rest        postgrest/postgrest:v14.18               Up 3 days (healthy)
storage     supabase/storage-api:v1.98.7             Up 3 days (healthy)
studio      supabase/studio:2026.11.30-sha-2135b29   Up 3 days (healthy)
```

**Explanation**

All 11 services are `healthy`. These services are not in the diagram above:

| Service | Role |
|---|---|
| `studio` | Web admin interface |
| `meta` | API that Studio uses to view and change table structure |
| `supavisor` | Connection pooler that shares and reuses database connections |
| `imgproxy` | Resizes images |

## 1-2. Call the gateway without an API key

**Input**

```bash
curl -s -i $URL/rest/v1/
```

**Output**

```text
HTTP/1.1 401 Unauthorized
content-type: text/plain
content-length: 12
date: Wed, 16 Dec 2026 07:32:07 GMT
server: envoy

Unauthorized
```

**Explanation**

`server: envoy` shows that **the gateway rejected the request** before it reached the REST service.

## 1-3. Call each service with the public key

**Input**

```bash
for p in auth/v1/health rest/v1/ storage/v1/bucket functions/v1/hello; do
  curl -s -o /dev/null -w "%{http_code}  /$p\n" "$URL/$p" -H "apikey: $PUB"
done
```

**Output**

```text
200  /auth/v1/health
403  /rest/v1/
200  /storage/v1/bucket
200  /functions/v1/hello
```

**Explanation**

Auth, storage, and functions responded normally. Only `/rest/v1/` returned 403. This is an intentional restriction, not a fault; step 1-6 explains why.

## 1-4. List gateway routes

**Input**

```bash
grep -rhoE 'prefix: "?/[a-z][^" ]*' volumes/api | sort -u | head -40
```

**Output**

```text
prefix: /api/mcp
prefix: /auth/v1/
prefix: /auth/v1/authorize
prefix: /auth/v1/callback
prefix: /auth/v1/sso/saml/acs
prefix: /auth/v1/sso/saml/metadata
prefix: /auth/v1/verify
prefix: /auth/v1/.well-known/jwks.json
prefix: /auth/v1/.well-known/oauth-authorization-server
prefix: /auth/v1/.well-known/openid-configuration
prefix: /functions/v1/
prefix: /graphql/v1
prefix: /mcp
prefix: /pg/
prefix: /realtime/v1/
prefix: /realtime/v1/api
prefix: /realtime/v1/api/openapi
prefix: /realtime/v1/api/tenants
prefix: /rest/v1/
prefix: /storage/v1/
```

**Explanation**

The gateway uses the start of the path to choose the service. Separately listed paths such as `/auth/v1/callback` and `/auth/v1/verify` are used for social login and email links.

## 1-5. List database schemas and roles

**Input**

```bash
db -c '\dn' -c "select rolname, rolcanlogin as login, rolbypassrls as bypass_rls from pg_roles where rolname in ('anon','authenticated','service_role','authenticator','postgres','supabase_admin') order by 1"
```

**Output**

```text
            List of schemas
        Name        |       Owner       
--------------------+-------------------
 _realtime          | supabase_admin
 auth               | supabase_admin
 extensions         | postgres
 graphql            | supabase_admin
 graphql_public     | supabase_admin
 net                | supabase_admin
 pgbouncer          | pgbouncer
 public             | pg_database_owner
 realtime           | supabase_admin
 storage            | supabase_admin
 supabase_functions | supabase_admin
 vault              | supabase_admin
(12 rows)

    rolname     | login | bypass_rls 
----------------+-------+------------
 anon           | f     | f
 authenticated  | f     | f
 authenticator  | t     | f
 postgres       | t     | t
 service_role   | f     | t
 supabase_admin | t     | t
(6 rows)
```

**Explanation**

A **schema** is like a folder inside the database. User data is in `auth`, file details are in `storage`, and your own tables usually go in `public`.

A **role** is a set of permissions. The REST service connects to the database as `authenticator`, then switches to one of these roles for each request:

| Request | Role | RLS |
|---|---|---|
| Public key only | `anon` | Applies |
| Public key + login token | `authenticated` | Applies |
| Secret key | `service_role` | **Bypassed** (`bypass_rls = t`) |

## 1-6. Compare public and secret keys on the REST root

**Input**

```bash
curl -s -w '\nHTTP %{http_code}\n' "$URL/rest/v1/" -H "apikey: $PUB"
curl -s "$URL/rest/v1/" -H "apikey: $SEC" | jq -c '{title: .info.title, paths: (.paths | keys)}'
```

**Output**

```text
RBAC: access denied
HTTP 403
{"title":"standard public schema","paths":["/","/hs_projects","/hs_todos","/notes","/rpc/hs_stats"]}
```

**Explanation**

The root path shows every table and function, so only the secret key can read it. The public key can still call `/rest/v1/<table>`. The `/notes` entry is a table from an earlier exercise.

---

[Previous](00-setup.md) | [Index](README.md) | [Next](02-database.md)
