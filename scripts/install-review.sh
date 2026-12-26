#!/bin/bash
# One isolated installation, from this checkout including changes that have not been committed.
set -euo pipefail
if [[ $# != 1 || ! $1 =~ ^[[:alnum:]_][[:alnum:]_.@-]*$ ]]; then
  echo 'Usage: bash scripts/install-review.sh username@nas' >&2
  exit 2
fi
cd "$(dirname "$0")/.."
umask 077
target=$1
tmp=$(mktemp -d "${TMPDIR:-/tmp}/playarr-review.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
(cd apps/server && node --import tsx ../../scripts/review/prepare.ts)
node scripts/review/package.mjs "$tmp/bundle"
ssh_options=(-o StrictHostKeyChecking=yes -o ClearAllForwardings=yes -o ConnectTimeout=10)
# Send only the bundle. SSH uses the terminal for password prompts, never the archive stream.
COPYFILE_DISABLE=1 tar -C "$tmp/bundle" -czf - . | ssh -T "${ssh_options[@]}" "$target" '
  set -eu
  umask 077
  cd /volume1/docker
  dest=playarr-review
  if [ -L "$dest" ] || [ -e "$dest" ]; then
    echo "Existing /volume1/docker/playarr-review left untouched. To retry its build, run sh /volume1/docker/playarr-review/start.sh on the NAS." >&2
    exit 1
  fi
  dir=$(mktemp -d .playarr-review.XXXXXXXX)
  chmod 700 "$dir"
  tar -xzf - --no-same-owner -C "$dir"
  test -s "$dir/config/playarr.db"
  test -s "$dir/src/docker/Dockerfile"
  mv -nT "$dir" "$dest"
  test ! -d "$dir"
'
ssh -tt "${ssh_options[@]}" "$target" 'sh /volume1/docker/playarr-review/start.sh'
