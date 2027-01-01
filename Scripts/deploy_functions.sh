#!/usr/bin/env bash
# Deploy bookmarker's Edge Functions to the production Supabase project.
#
#   bash Scripts/deploy_functions.sh
#
# It asks for a Supabase personal access token (Supabase → Account → Access
# Tokens). The token is used for this run only: it is not written anywhere and
# does not change the Supabase CLI's own login. To skip the question, set
# SUPABASE_ACCESS_TOKEN in the environment first.
#
# categorize is deployed without gateway JWT checks because the share sheet
# calls it with a share key; its quota RPCs are the gate (migration 0018 must
# be applied first). collection-page and delete-account are left alone.
#
# apple-purchase, apple-notify and apple-sweep need migration 0024 and the
# APPLE_* secrets. Without them they answer with an error and change nothing.
set -uo pipefail

REF="pcjuxnhqxyfvgagnblzv"
cd "$(dirname "${BASH_SOURCE[0]}")/.."

command -v supabase >/dev/null || { echo "The supabase CLI is not installed (brew install supabase/tap/supabase)."; exit 1; }

if [ -z "${SUPABASE_ACCESS_TOKEN:-}" ]; then
  printf 'Paste your Supabase access token, then press Return (it will not show): '
  read -rs SUPABASE_ACCESS_TOKEN
  echo
fi
SUPABASE_ACCESS_TOKEN="$(printf '%s' "$SUPABASE_ACCESS_TOKEN" | tr -d '[:space:]')"
[ -n "$SUPABASE_ACCESS_TOKEN" ] || { echo "No token given. Nothing was deployed."; exit 1; }
export SUPABASE_ACCESS_TOKEN

done_ok=()
deploy() {
  local name="$1"; shift
  echo
  echo "── Deploying $name …"
  if supabase functions deploy "$name" --project-ref "$REF" "$@"; then
    done_ok+=("$name")
    return 0
  fi
  echo
  echo "✗ $name did not deploy. Stopped here; nothing after it was touched."
  [ "${#done_ok[@]}" -gt 0 ] && echo "  Already deployed in this run: ${done_ok[*]}"
  echo "  If the message above says Unauthorized, the token is wrong or belongs to another account."
  exit 1
}

deploy categorize --no-verify-jwt
for name in insights name-quest quest-brief topic-art preview thumb notify apple-purchase apple-notify apple-sweep; do
  deploy "$name"
done

echo
echo "✓ All ${#done_ok[@]} functions deployed: ${done_ok[*]}"

# The gateway must no longer turn categorize away for having no JWT.
body="$(curl -s -m 20 -X POST "https://$REF.supabase.co/functions/v1/categorize" -H 'content-type: application/json' -d '{}' || true)"
case "$body" in
  *UNAUTHORIZED_NO_AUTH_HEADER*) echo "! categorize still asks the gateway for a JWT. Tell Claude: \"categorize still 401\"." ;;
  *) echo "✓ categorize answers without a gateway JWT (the share sheet can reach it)." ;;
esac

# Apple has no JWT either; an empty body must reach our own signature check.
body="$(curl -s -m 20 -X POST "https://$REF.supabase.co/functions/v1/apple-notify" -H 'content-type: application/json' -d '{}' || true)"
case "$body" in
  *"Not a notification from Apple"*) echo "✓ apple-notify is open to Apple and refuses anyone else." ;;
  *) echo "! apple-notify did not answer as expected, so Apple may not get through. It said: ${body:0:200}" ;;
esac
echo
echo "You can now delete the access token on the Supabase tokens page."
