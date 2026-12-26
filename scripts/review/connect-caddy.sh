#!/bin/bash
# From the Mac. The review instance and the separate caddy:2 container must already be running.
set -euo pipefail
if [[ $# != 1 || ! $1 =~ ^[[:alnum:]_][[:alnum:]_.@-]*$ ]]; then
  echo 'Usage: bash scripts/review/connect-caddy.sh username@nas' >&2
  exit 2
fi
cd "$(dirname "$0")/../.."
# The remote script needs only the hostname and expected instance ID, never the credentials.
settings=$(node --env-file=.env.review --input-type=module <<'JS'
const origin = process.env.REVIEW_SERVER_URL || '';
const id = process.env.REVIEW_SERVER_ID || '';
if (!/^https:\/\/[a-z0-9][a-z0-9.-]*\.[a-z]{2,}$/.test(origin) || !/^[a-f0-9-]{36}$/.test(id)) {
  throw Error('Check REVIEW_SERVER_URL and REVIEW_SERVER_ID in .env.review');
}
console.log('domain=' + new URL(origin).hostname + '\nexpected=' + id);
JS
)
ssh -tt -o StrictHostKeyChecking=yes -o ClearAllForwardings=yes -o ConnectTimeout=10 "$1" "$settings
$(cat scripts/review/caddy-nas.sh)"

# Use the public address. The checker refuses redirects and verifies the ID before sending credentials.
node --env-file=.env.review apps/ios/scripts/release.mjs check-review
