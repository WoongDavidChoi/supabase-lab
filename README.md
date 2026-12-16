# Supabase Hands-on Lab

Each step shows the **input** (command), the **output** (actual result), and an **explanation**.

| # | Scenario | Goal |
|---|---|---|
| 0 | [Setup](00-setup.md) | Prepare shell variables and check the server. |
| 1 | [Architecture](01-architecture.md) | See which services run and how requests reach them. |
| 2 | [Database](02-database.md) | Create two related tables and work with them in SQL. |
| 3 | [REST API](03-rest-api.md) | Read and change table data over HTTP, with no server code. |
| 4 | [Auth](04-auth.md) | Create users, log in, and inspect the login token. |
| 5 | [Row Level Security (RLS)](05-row-level-security.md) | Make each user see only their own rows. |
| 6 | [Storage](06-storage.md) | Store files and control who can access them. |
| 7 | [Realtime](07-realtime.md) | Receive database changes as they happen. |
| 8 | [Edge Functions](08-edge-functions.md) | Run custom TypeScript code on the server. |
| 9 | [Operations](09-operations.md) | Monitor, back up, restore, and check replication. |

## Key points

1. **PostgreSQL is the center of Supabase.** The REST API, login, file storage, and realtime features all use this database.
2. **New tables are open to the API by default in this environment.** Without RLS, the public key alone can read and write them (3-1, 5-8).
3. **One set of RLS policies protects several features.** This lab confirmed it for REST, Edge Functions, and Realtime INSERT and UPDATE events. Realtime DELETE events are the exception (7-4).
4. **The secret key (`sb_secret_...`) bypasses RLS.** Never put it in a browser or app (5-5).
5. **A backup is only trustworthy once you have restored it.** The backup succeeded, but the first restore failed (9-3, 9-8).

## Terms

| Term | Meaning |
|---|---|
| Publishable (public) key | A key that is safe to include in an app. Without a login, requests use the `anon` role |
| Secret key | An admin key for servers only. Uses the `service_role` role, which bypasses RLS |
| JWT | A signed token issued at login. It says who the user is |
| RLS (Row Level Security) | A PostgreSQL feature that checks access to each row |
| Policy | A rule that RLS uses to allow access |

## Before you start

- **Environment:** self-hosted Supabase on Docker Compose, RHEL 9.8. Run on 2026-12-16.
- **Where to run:** on the server, in one Bash session. Later steps use variables and functions from earlier ones.
- **Hidden values:** keys and tokens are replaced with labels such as `<JWT>`.
- **Lab objects:** names start with `hs_` or `hs-`. They still exist on the server, so create commands will fail if you run them again before cleanup.
- **New terminal:** run `source /root/hs-scripts/resume.sh` (step 0-3) to continue with the existing lab.
- **Cleanup:** `bash /root/hs-scripts/cleanup.sh` removes the lab objects. This script has not been tested yet.
