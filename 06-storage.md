# 6. Storage

Store files and control who can access them.

## At a glance

```text
Upload request
  │
  ▼
storage ──① check access──▶ db (RLS policies on storage.objects)
  │
  ├─② file details (name, size, type) ──▶ db
  └─③ file contents                   ──▶ disk (volumes/storage)
```

File contents are stored on disk, and file details are stored in the `storage.objects` table. That is why file access also uses RLS, as in scenario 5.

| Download method | Login | Good for |
|---|---|---|
| Private bucket (6-5) | Required | Each user's personal files |
| Signed URL (6-6) | Not required, but expires | Sharing a private file briefly |
| Public bucket (6-7) | Not required | Files anyone may see, such as logos |

## 6-1. Create a private and a public bucket

**Input**

```bash
for b in '"hs-private","name":"hs-private","public":false' '"hs-public","name":"hs-public","public":true'; do
  curl -s -X POST "$URL/storage/v1/bucket" -H "apikey: $SEC" -H 'Content-Type: application/json' -d "{\"id\":$b}"; echo
done
```

**Output**

```text
{"name":"hs-private"}
{"name":"hs-public"}
```

**Explanation**

A bucket is a top-level folder for files. `public` means anyone who knows the URL can **download** a file. It does not mean anyone can upload.

## 6-2. Upload without a policy

**Input**

```bash
echo "hello from alice" > /tmp/hs_hello.txt
upload() { curl -s -w '\nHTTP %{http_code}\n' -X POST "$URL/storage/v1/object/hs-private/$2/hello.txt" -H "apikey: $PUB" \
  -H "Authorization: Bearer $1" -H 'Content-Type: text/plain' --data-binary @/tmp/hs_hello.txt; }
upload "$ALICE" "$ALICE_ID"
```

**Output**

```text
{"statusCode":"403","error":"Unauthorized","message":"new row violates row-level security policy","code":"AccessDenied"}
HTTP 400
```

**Explanation**

Even a logged-in user cannot upload without a policy. The HTTP status is 400 but `statusCode` in the body is 403, so always read the body of Storage errors.

## 6-3. Allow users to access only their own folder

**Input**

```bash
db <<'SQL'
create policy hs_files_select on storage.objects for select to authenticated
  using (bucket_id = 'hs-private' and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy hs_files_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'hs-private' and (storage.foldername(name))[1] = (select auth.uid())::text);
SQL
```

**Output**

```text
CREATE POLICY
CREATE POLICY
```

**Explanation**

Access is allowed only when the first folder in the path is the user's own ID. Files are stored as `<user ID>/<file name>`.

## 6-4. Upload to your own folder and to another user's

**Input**

```bash
echo '[alice -> alice folder]'; upload "$ALICE" "$ALICE_ID"
echo '[bob -> alice folder]';   upload "$BOB" "$ALICE_ID"
```

**Output**

```text
[alice -> alice folder]
{"Key":"hs-private/e1adc4a5-2cd3-4f4a-a372-2b77fcaaa005/hello.txt","Id":"883560a7-f425-4915-98f3-9bf61df15a8b","version":"139c059f-2e6d-449a-93b5-54399792dc55"}
HTTP 200
[bob -> alice folder]
{"statusCode":"403","error":"Unauthorized","message":"new row violates row-level security policy","code":"AccessDenied"}
HTTP 400
```

**Explanation**

Alice uploaded to her own folder. Bob could not upload to Alice's folder.

## 6-5. Download as the owner and as another user

**Input**

```bash
for who in ALICE BOB; do echo "[$who]"
  curl -s -w '\nHTTP %{http_code}\n' "$URL/storage/v1/object/authenticated/hs-private/$ALICE_ID/hello.txt" -H "apikey: $PUB" -H "Authorization: Bearer ${!who}"
done
```

**Output**

```text
[ALICE]
hello from alice

HTTP 200
[BOB]
{"statusCode":"404","error":"not_found","message":"Object not found","code":"NoSuchKey"}
HTTP 400
```

**Explanation**

Bob sees "not found" instead of "access denied", so the response does not reveal that the file exists.

## 6-6. Create a 5-second signed URL

**Input**

```bash
SIGNED=$(curl -s -X POST "$URL/storage/v1/object/sign/hs-private/$ALICE_ID/hello.txt" -H "apikey: $PUB" \
  -H "Authorization: Bearer $ALICE" -H 'Content-Type: application/json' -d '{"expiresIn":5}' | jq -r .signedURL)
echo "$SIGNED"
echo '[now]';   curl -s -w '\nHTTP %{http_code}\n' "$URL/storage/v1$SIGNED"
sleep 7
echo '[after 7 seconds]'; curl -s -w '\nHTTP %{http_code}\n' "$URL/storage/v1$SIGNED"
```

**Output**

```text
/object/sign/hs-private/e1adc4a5-2cd3-4f4a-a372-2b77fcaaa005/hello.txt?token=<JWT>
[now]
hello from alice

HTTP 200
[after 7 seconds]
{"statusCode":"400","error":"InvalidJWT","message":"\"exp\" claim timestamp check failed","code":"InvalidJWT"}
HTTP 400
```

**Explanation**

Use this to share a private file for a short time. It works without a key or login and is rejected after the time limit. Until then, **anyone with the URL** can open the file.

## 6-7. Download from the public bucket

**Input**

```bash
curl -s -X POST "$URL/storage/v1/object/hs-public/hello.txt" -H "apikey: $SEC" -H 'Content-Type: text/plain' -d 'public hello'; echo
curl -s -w '\nHTTP %{http_code}\n' "$URL/storage/v1/object/public/hs-public/hello.txt"
```

**Output**

```text
{"Key":"hs-public/hello.txt","Id":"f2d06746-917e-4cca-bd10-301af0d79c87","version":"cdf91875-30aa-41f2-a3be-5fb1dae28e6d"}
public hello
HTTP 200
```

**Explanation**

Files in a public bucket can be downloaded without a key. The upload used the secret key.

## 6-8. Find where files are stored

**Input**

```bash
db -c "select bucket_id, right(name,9) as file, metadata->>'size' as bytes, metadata->>'mimetype' as type from storage.objects where bucket_id like 'hs-%'"
find volumes/storage -path '*hs-*' -type f
```

**Output**

```text
 bucket_id  |   file    | bytes |    type    
------------+-----------+-------+------------
 hs-private | hello.txt | 17    | text/plain
 hs-public  | hello.txt | 12    | text/plain
(2 rows)

volumes/storage/stub/stub/hs-private/e1adc4a5-2cd3-4f4a-a372-2b77fcaaa005/hello.txt/139c059f-2e6d-449a-93b5-54399792dc55
volumes/storage/stub/stub/hs-public/hello.txt/cdf91875-30aa-41f2-a3be-5fb1dae28e6d
```

**Explanation**

The database holds the name, size, and type. The actual files are under `volumes/storage`. **A database backup alone does not include file contents**, so back up both.

---

[Previous](05-row-level-security.md) | [Index](README.md) | [Next](07-realtime.md)
