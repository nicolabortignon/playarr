#!/bin/bash
# Packages only the three legal/help pages and their shared assets. The root remains the web player.
set -euo pipefail
if [[ "$#" -gt 0 && !( "$#" -eq 1 && $1 == --package ) && !( "$#" -eq 2 && $1 == --publish && $2 =~ ^[[:alnum:]_][[:alnum:]_.@-]*$ ) ]]; then
  echo 'Usage: bash scripts/review/site.sh [--package | --publish username@nas]' >&2
  exit 2
fi
cd "$(dirname "$0")/../.."
repo=$PWD
node --test --test-reporter=dot apps/ios/scripts/site.test.mjs
work=$(mktemp -d "${TMPDIR:-/tmp}/playarr-site.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/site/playarr-site/assets" review-media
for file in privacy.html support.html credits.html; do
  cp "apps/ios/store/site/$file" "$work/site/"
done
cp apps/ios/store/site/site.css "$work/site/playarr-site/"
for file in apps/ios/store/site/assets/*; do
  [[ -f "$file" && ! -L "$file" ]]
  # The two home page screenshots aren't needed by any public page.
  if grep -Fq "/playarr-site/assets/${file##*/}" "$work"/site/*.html || grep -Fq "assets/${file##*/}" "$work/site/playarr-site/site.css"; then
    cp "$file" "$work/site/playarr-site/assets/"
  fi
done
(cd "$work/site" && zip -q -X -r "$work/site.zip" privacy.html support.html credits.html playarr-site)
unzip -tq "$work/site.zip"
mv "$work/site.zip" "$repo/review-media/Playarr-Site.zip"
echo 'Packaged the public pages in review-media/Playarr-Site.zip'
if [[ ${1:-} != --publish ]]; then exit 0; fi

target=$2
tag=$(node -p "require('node:crypto').randomBytes(8).toString('hex')")
ssh_options=(-o StrictHostKeyChecking=yes -o ClearAllForwardings=yes -o ConnectTimeout=10)
cp scripts/review/{public.caddy,site-caddy.awk} "$work/"
COPYFILE_DISABLE=1 tar -C "$work" -czf - site public.caddy site-caddy.awk |
  ssh -T "${ssh_options[@]}" "$target" "set -eu
    cd /volume1/docker/playarr-review
    umask 077
    mkdir -m 700 .pages-$tag
    cd .pages-$tag
    tar -xzf - --no-same-owner
    chmod -R a+rX site"
ssh -tt "${ssh_options[@]}" "$target" "release=$tag
$(cat scripts/review/site-nas.sh)"
node scripts/review/check-site.mjs
