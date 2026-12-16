# Usage: source resume.sh
# If Supabase is installed elsewhere, set SUPABASE_DIR first.
# Restores variables and login tokens in a new terminal. Tokens last 1 hour.
cd "${SUPABASE_DIR:-/root/supabase/docker}" || return 1
env_get() { grep "^$1=" .env | cut -d= -f2-; }
URL=http://localhost:8000
PUB=$(env_get SUPABASE_PUBLISHABLE_KEY); SEC=$(env_get SUPABASE_SECRET_KEY)
db() { docker exec -i supabase-db psql -U postgres -d postgres -P pager=off "$@"; }
login() { curl -s -X POST "$URL/auth/v1/token?grant_type=password" -H "apikey: $PUB" \
  -H 'Content-Type: application/json' -d "{\"email\":\"hs_$1@example.com\",\"password\":\"$PW\"}"; }
get() { curl -s "$URL/rest/v1/hs_todos?select=id,title&order=id" -H "apikey: $PUB" "$@"; echo; }
PW=$(openssl rand -hex 12)
ALICE_ID=$(db -Atc "select id from auth.users where email='hs_alice@example.com'")
BOB_ID=$(db -Atc "select id from auth.users where email='hs_bob@example.com'")
for id in $ALICE_ID $BOB_ID; do   # set a new random password for each test user
  curl -s -o /dev/null -X PUT "$URL/auth/v1/admin/users/$id" -H "apikey: $SEC" -H 'Content-Type: application/json' -d "{\"password\":\"$PW\"}"
done
ALICE=$(login alice | jq -r .access_token); BOB=$(login bob | jq -r .access_token)
echo "Ready: alice=${ALICE_ID:0:8} bob=${BOB_ID:0:8}"
