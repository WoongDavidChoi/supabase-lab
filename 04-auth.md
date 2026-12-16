# 4. Auth

Create users, log in, and inspect the login token.

## At a glance

```text
1. Log in     client ── email + password ──▶ auth ──▶ db (checks auth.users)
2. Get token  client ◀── access token (JWT) ── auth
3. Call API   client ── apikey + JWT ──▶ rest, storage, functions ...
4. Authorize  db uses the user ID (sub) and role in the JWT to decide access
```

The `auth` service confirms **who** the user is and issues a token. RLS, covered in scenario 5, decides **what** that user can do.

| Header | Question it answers | Value |
|---|---|---|
| `apikey` | Which app is calling? | Public or secret key |
| `Authorization: Bearer ...` | Which user is calling? | JWT from login |

## 4-1. Create two users with the admin API

**Input**

```bash
PW=$(openssl rand -hex 12)
for u in alice bob; do
  curl -s -X POST "$URL/auth/v1/admin/users" -H "apikey: $SEC" -H 'Content-Type: application/json' \
    -d "{\"email\":\"hs_$u@example.com\",\"password\":\"$PW\",\"email_confirm\":true}" | jq -c '{id,email,role,email_confirmed_at}'
done
```

**Output**

```text
{"id":"e1adc4a5-2cd3-4f4a-a372-2b77fcaaa005","email":"hs_alice@example.com","role":"authenticated","email_confirmed_at":"2026-12-16T07:32:15.506135827Z"}
{"id":"83e71043-acfc-4309-8e49-4c47b6e0cc95","email":"hs_bob@example.com","role":"authenticated","email_confirmed_at":"2026-12-16T07:32:15.6080347Z"}
```

**Explanation**

These calls use the admin API with the secret key. `email_confirm: true` marks the email address as already verified. The `id` values identify each data owner in later steps.

## 4-2. Call the admin API with the public key

**Input**

```bash
curl -s -w '\nHTTP %{http_code}\n' "$URL/auth/v1/admin/users" -H "apikey: $PUB"
```

**Output**

```text
{"code":403,"error_code":"not_admin","msg":"User not allowed"}
HTTP 403
```

**Explanation**

The public key cannot list users.

## 4-3. Log in

**Input**

```bash
login() { curl -s -X POST "$URL/auth/v1/token?grant_type=password" -H "apikey: $PUB" \
  -H 'Content-Type: application/json' -d "{\"email\":\"hs_$1@example.com\",\"password\":\"$PW\"}"; }
ALICE_JSON=$(login alice); BOB_JSON=$(login bob)
ALICE=$(jq -r .access_token <<<"$ALICE_JSON"); BOB=$(jq -r .access_token <<<"$BOB_JSON")
ALICE_ID=$(jq -r .user.id <<<"$ALICE_JSON"); BOB_ID=$(jq -r .user.id <<<"$BOB_JSON")
jq '{access_token, token_type, expires_in, refresh_token, user: {id: .user.id, email: .user.email}}' <<<"$ALICE_JSON"
```

**Output**

```text
{
  "access_token": "<JWT>",
  "token_type": "bearer",
  "expires_in": 3600,
  "refresh_token": "<REFRESH_TOKEN>",
  "user": {
    "id": "e1adc4a5-2cd3-4f4a-a372-2b77fcaaa005",
    "email": "hs_alice@example.com"
  }
}
```

**Explanation**

- `access_token`: used to call the API. It expires after 3600 seconds (1 hour).
- `refresh_token`: used to get a new token after that.

## 4-4. Decode the token (JWT)

**Input**

```bash
jwt_part() { python3 -c 'import sys,base64,json; p=sys.argv[1].split(".")[int(sys.argv[2])]; print(json.dumps(json.loads(base64.urlsafe_b64decode(p+"="*(-len(p)%4))),indent=2))' "$1" "$2"; }
jwt_part "$ALICE" 0; jwt_part "$ALICE" 1
```

**Output**

```text
{
  "alg": "ES256",
  "kid": "1fbf77b7-329d-4bdb-8353-48e40ecbf2ed",
  "typ": "JWT"
}
{
  "iss": "http://localhost:8000/auth/v1",
  "sub": "e1adc4a5-2cd3-4f4a-a372-2b77fcaaa005",
  "aud": "authenticated",
  "exp": 1797409935,
  "iat": 1797406335,
  "email": "hs_alice@example.com",
  "phone": "",
  "app_metadata": {
    "provider": "email",
    "providers": [
      "email"
    ]
  },
  "user_metadata": {
    "email_verified": true
  },
  "role": "authenticated",
  "aal": "aal1",
  "amr": [
    {
      "method": "password",
      "timestamp": 1797406335
    }
  ],
  "session_id": "b60acd32-d4cc-4c22-ba87-1e3ce5e0e131",
  "is_anonymous": false
}
```

**Explanation**

A JWT has three parts: `header.payload.signature`. Anyone who has the token can read the first two, so **never put secrets in it**.

| Field | Meaning |
|---|---|
| `alg: ES256` | Signed with a private key and verified with a public key |
| `sub` | User ID. `auth.uid()` in RLS uses this value |
| `role` | Database role to use |
| `exp` | Expiry time |

## 4-5. Get the current user

**Input**

```bash
curl -s "$URL/auth/v1/user" -H "apikey: $PUB" -H "Authorization: Bearer $ALICE" | jq -c '{id,email,role}'
```

**Output**

```text
{"id":"e1adc4a5-2cd3-4f4a-a372-2b77fcaaa005","email":"hs_alice@example.com","role":"authenticated"}
```

**Explanation**

`apikey` shows which app sent the request. `Authorization` shows which user sent it.

## 4-6. Try a wrong password and a modified token

**Input**

```bash
curl -s -w '\nHTTP %{http_code}\n' -X POST "$URL/auth/v1/token?grant_type=password" -H "apikey: $PUB" \
  -H 'Content-Type: application/json' -d '{"email":"hs_alice@example.com","password":"wrong-password"}'
curl -s -w '\nHTTP %{http_code}\n' "$URL/auth/v1/user" -H "apikey: $PUB" -H "Authorization: Bearer ${ALICE%??????????}AAAAAAAAAA"
```

**Output**

```text
{"code":400,"error_code":"invalid_credentials","msg":"Invalid login credentials"}
HTTP 400
{"code":403,"error_code":"bad_jwt","msg":"invalid JWT: unable to parse or verify signature, token signature is invalid: crypto/ecdsa: verification error"}
HTTP 403
```

**Explanation**

A wrong password returns 400. Changing only the end of the token breaks the signature, so it is rejected with 403. This is why a token can be read but not forged.

## 4-7. Try a normal sign-up

**Input**

```bash
curl -s -w '\nHTTP %{http_code}\n' -X POST "$URL/auth/v1/signup" -H "apikey: $PUB" \
  -H 'Content-Type: application/json' -d "{\"email\":\"hs_carol@example.com\",\"password\":\"$PW\"}"
docker compose logs auth --since 30s --no-log-prefix 2>&1 | grep -iE 'smtp|mail|lookup' | tail -2 | cut -c1-400
```

**Output**

```text
{"code":500,"error_code":"unexpected_failure","msg":"Error sending confirmation email","error_id":"cef7e944-84a1-4447-89a9-e193778ab8fc"}
HTTP 500
{"auth_audit_event":{"action":"user_confirmation_requested","actor_id":"bd1b7512-3920-459a-a493-0fbd69b138b3","actor_username":"hs_carol@example.com","actor_via_sso":false,"audit_log_id":"8f92caf6-024b-4c31-9ab4-fab0114dda47","created_at":"2026-12-16T07:32:16.238851452Z","ip_address":"","log_type":"user","request_id":"cef7e944-84a1-4447-89a9-e193778ab8fc","traits":{"provider":"email"},"user_agent"
{"auth_event":{"action":"user_confirmation_requested","actor_id":"bd1b7512-3920-459a-a493-0fbd69b138b3","actor_username":"hs_carol@example.com","actor_via_sso":false,"log_type":"user","traits":{"provider":"email"}},"component":"api","duration":138716560,"error":"dial tcp: lookup supabase-mail on 127.0.0.11:53: no such host","error_code":"unexpected_failure","level":"error","method":"POST","msg":"r
```

**Explanation**

This failure comes from **the current server configuration**. The log shows the cause, `lookup supabase-mail ... no such host`: there is no mail server to send the confirmation email.

To fix it, put real SMTP settings in `.env`. For a lab only, you can set `ENABLE_EMAIL_AUTOCONFIRM=true` instead. The existing settings were not changed here.

## 4-8. View users in the database

**Input**

```bash
db -c "select id, email, left(encrypted_password,7) as hash_prefix, email_confirmed_at is not null as confirmed from auth.users where email like 'hs\_%' order by email"
```

**Output**

```text
                  id                  |        email         | hash_prefix | confirmed 
--------------------------------------+----------------------+-------------+-----------
 e1adc4a5-2cd3-4f4a-a372-2b77fcaaa005 | hs_alice@example.com | $2a$10$     | t
 83e71043-acfc-4309-8e49-4c47b6e0cc95 | hs_bob@example.com   | $2a$10$     | t
(2 rows)
```

**Explanation**

Passwords are stored as bcrypt hashes (`$2a$10$`), not as plain text. The `hs_carol` user from the failed sign-up in 4-7 was not saved.

---

[Previous](03-rest-api.md) | [Index](README.md) | [Next](05-row-level-security.md)
