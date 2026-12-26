# The upload and recovery copy are private. Only the site subdirectory goes inside Caddy.
set -eu
umask 077
fail() { echo "$*" >&2; exit 1; }
cd "/volume1/docker/playarr-review/.pages-$release"
file=/volume1/docker/caddy/Caddyfile
sudo -v
docker_cmd() { sudo docker "$@"; }
mounts=$(docker_cmd inspect --format '{{range .Mounts}}{{println .Source .Destination}}{{end}}' caddy)
printf '%s\n' "$mounts" | grep -Fxq "$file /etc/caddy/Caddyfile" || fail 'Unexpected Caddyfile mount.'
printf '%s\n' "$mounts" | grep -Fxq '/volume1/docker/caddy/config /config' || fail 'Unexpected Caddy config mount.'
[ ! -L "$file" ] || fail 'Caddyfile must be a regular file.'
sudo cat "$file" > original
docker_cmd exec caddy cat /etc/caddy/Caddyfile > mounted
cmp -s original mounted || fail 'Caddyfile differs from the active mount. No change made.'
awk -v snippet=public.caddy -v release="$release" -f site-caddy.awk original > proposed ||
  fail 'Cannot safely identify one tracklist.me block or there is an existing public path. Caddyfile unchanged.'
get() { curl -qfsS --max-time 12 --resolve "$1:443:127.0.0.1" "https://$1$2"; }
identity() {
  get "$1" /api/server | sed -n 's/.*"id":"\([0-9a-f-]*\)".*"setup":false.*/\1/p'
}
main_id=$(identity tracklist.me)
review_id=$(identity review.tracklist.me)
[ -n "$main_id" ] && [ -n "$review_id" ] && [ "$main_id" != "$review_id" ] || fail 'Both original sites must respond before publication.'
docker_cmd cp "$PWD/site" "caddy:/config/playarr-public-$release"
docker_cmd exec -i -w /etc/caddy caddy caddy validate --config - --adapter caddyfile < proposed > validate.log 2>&1 ||
  fail "Candidate failed validation. See $PWD/validate.log. Original unchanged."
echo "Validated Caddy config. Private backup at $PWD/original"
reload() { docker_cmd exec -w /etc/caddy caddy caddy reload --config /etc/caddy/Caddyfile --adapter caddyfile; }
verify() {
  for name in privacy support credits; do
    get tracklist.me "/$name" > response && cmp -s response "site/$name.html" || return 1
  done
  get tracklist.me /playarr-site/site.css > response && cmp -s response site/playarr-site/site.css || return 1
  [ "$(identity tracklist.me)" = "$main_id" ] && [ "$(identity review.tracklist.me)" = "$review_id" ]
}
sudo cmp -s "$file" original || fail 'Caddyfile changed during validation. No change made.'
# Keep the bind-mounted file inode intact. Restore the original if reload or any check fails.
sudo tee "$file" < proposed > /dev/null
if reload > reload.log 2>&1 && verify; then
  echo 'Verified /privacy, /support, /credits, the stylesheet and both Playarr servers on the NAS.'
else
  sudo cmp -s "$file" proposed || fail "Concurrent Caddy change. Check $PWD/original and reload.log."
  sudo tee "$file" < original > /dev/null
  reload >> reload.log 2>&1 || fail "Original file restored, but reload failed. Check $PWD/reload.log."
  fail "Publication check failed. Restored the original site. See $PWD/reload.log."
fi
