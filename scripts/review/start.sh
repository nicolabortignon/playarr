#!/bin/sh
# Runs on the NAS. Only the explicitly named project gets built or started.
set -eu
cd /volume1/docker/playarr-review
umask 077
test "$(id -u)" -ne 0 || { echo 'Run this as the NAS account, not root.' >&2; exit 1; }
test -s config/instance-id && test -s config/playarr.db || exit 1
music=/volume2/data/media/playarr-example
expected=$(cat music-checksum)
(
  cd "$music"
  test "$(sha256sum SHA256SUMS | cut -d ' ' -f 1)" = "$expected" || { echo 'Wrong example music inventory' >&2; exit 1; }
  sha256sum --check --quiet SHA256SUMS
  test -z "$(find . -type l -print -quit)" || { echo 'Remove links from the example folder before starting.' >&2; exit 1; }
  test "$(find . -type f | wc -l)" -eq "$(($(wc -l < SHA256SUMS) + 1))" || { echo 'Unexpected files in the example folder' >&2; exit 1; }
)
mkdir -p cache
chmod 700 config cache
chmod 600 config/playarr.db config/instance-id
printf 'REVIEW_UID=%s\nREVIEW_GID=%s\n' "$(id -u)" "$(id -g)" > .env
cat proxy.env >> .env
chmod 600 .env
compose() {
  sudo docker compose -p playarr-review --env-file .env -f compose.yaml "$@"
}
compose config --quiet
compose up -d --build review
# Check the host port and server identity, even if another service was already listening.
expected_id=$(cat config/instance-id)
for attempt in $(seq 1 90); do
  body=$(curl -fsS --max-time 3 http://127.0.0.1:4010/api/server 2>/dev/null || true)
  if [ -n "$body" ]; then
    if printf '%s' "$body" | grep -Fq "\"id\":\"$expected_id\"" && printf '%s' "$body" | grep -Fq '"setup":false'; then
      echo 'Verified Playarr Review on NAS loopback port 4010 with sign-in required.'
      exit 0
    fi
    echo 'Unexpected identity or setup state. Do not connect a public proxy.' >&2
    exit 1
  fi
  sleep 2
done
echo 'Review server did not start. Inspect the review project logs.' >&2
compose logs --tail 20 review
exit 1
