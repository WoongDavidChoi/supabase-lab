# 0. Setup

Prepare shell variables and check the server.

## At a glance

```text
Server terminal (Bash)
  ├─ db ...    → docker exec → psql → run SQL directly in the database
  └─ curl ...  → http://localhost:8000 → API gateway → services
```

The lab uses these two paths. `db` is how an administrator works on the database directly. `curl` calls Supabase the same way a real app does.

| Name | What it is | Keep in mind |
|---|---|---|
| `URL` | Gateway address | `localhost`, because commands run on the server |
| `PUB` | Public key | Safe to include in an app |
| `SEC` | Secret key | Never expose it outside the server |
| `db` | Shortcut for `psql` | Runs as the `postgres` user, which bypasses RLS |

## 0-1. Set variables and a helper function

**Input**

```bash
cd /root/supabase/docker
env_get() { grep "^$1=" .env | cut -d= -f2-; }
URL=http://localhost:8000
PUB=$(env_get SUPABASE_PUBLISHABLE_KEY)
SEC=$(env_get SUPABASE_SECRET_KEY)
db() { docker exec -i supabase-db psql -U postgres -d postgres -P pager=off "$@"; }
echo "PUB=${PUB:0:15}...  SEC=${SEC:0:10}..."
```

**Output**

```text
PUB=sb_publishable_...  SEC=sb_secret_...
```

**Explanation**

This sets up values that later commands use. `PUB` is the public key, `SEC` is the secret key, and `db` is a shortcut that runs `psql` inside the database container. Only the start of each key is printed.

## 0-2. Check server resources

**Input**

```bash
grep PRETTY_NAME /etc/os-release; nproc; free -h; df -h /
```

**Output**

```text
PRETTY_NAME="Red Hat Enterprise Linux 9.8 (Plow)"
4
               total        used        free      shared  buff/cache   available
Mem:           7.3Gi       2.6Gi       673Mi       172Mi       4.5Gi       4.7Gi
Swap:          2.0Gi       0.0Ki       2.0Gi
Filesystem             Size  Used Avail Use% Mounted on
/dev/mapper/rhel-root  247G   25G  223G  10% /
```

**Explanation**

4.7 GiB of memory is available and 223 GB of disk is free, which is enough for this lab.

## 0-3. Resume in a new terminal

**Input**

```bash
source /root/hs-scripts/resume.sh
```

**Output**

```text
Ready: alice=e1adc4a5 bob=83e71043
```

**Explanation**

Variables and functions disappear when you open a new terminal, so run this first. Login tokens expire after 1 hour; run it again when that happens. Each run sets new random passwords for the two test users.

---

[Index](README.md) | [Next](01-architecture.md)
