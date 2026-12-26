# Invoked through SSH by connect-caddy.sh with domain and expected already set.
set -eu
umask 077
fail() { echo "$*" >&2; exit 1; }
cd /volume1/docker/playarr-review
file=/volume1/docker/caddy/Caddyfile
network=playarr-review_default
backend=playarr-review-review-1
origin="https://$domain"
[ "$(cat config/instance-id)" = "$expected" ] || fail 'This is a different installation.'
[ -f proxy.env ] && [ -f .env ] || fail 'Finish the initial installation first.'
sudo -v
docker_cmd() { sudo docker "$@"; }
compose_review() { docker_cmd compose -p playarr-review --env-file .env -f compose.yaml "$@"; }
on_network() {
  docker_cmd inspect --format '{{range $name, $v := .NetworkSettings.Networks}}{{println $name}}{{end}}' "$1" | grep -Fxq "$network"
}
check_review() {
  printf '%s' "$1" | grep -Fq "\"id\":\"$expected\"" &&
    printf '%s' "$1" | grep -Fq '"setup":false' &&
    printf '%s' "$1" | grep -Fq "\"publicUrl\":\"$origin\""
}
[ "$(docker_cmd inspect -f '{{ index .Config.Labels "com.docker.compose.project" }}' "$backend")" = playarr-review ] || fail 'Unexpected review container.'
on_network "$backend" || fail 'Unexpected review network.'
mounted=$(docker_cmd inspect --format '{{range .Mounts}}{{if eq .Destination "/etc/caddy/Caddyfile"}}{{.Source}}{{end}}{{end}}' caddy)
[ "$mounted" = "$file" ] && [ ! -L "$file" ] || fail 'Unexpected Caddyfile mount. No change made.'
# Take a private recovery copy outside the running server, the Caddy config directory and build context.
backup=$(mktemp -d "$PWD/.route.XXXXXXXX")
chmod 700 "$backup"
sudo cat "$file" > "$backup/Caddyfile"
docker_cmd exec caddy cat /etc/caddy/Caddyfile > "$backup/mounted"
cmp -s "$backup/Caddyfile" "$backup/mounted" || fail 'Caddy sees another version of its file. No change made.'
printf '\n# Playarr review site\n%s {\n    reverse_proxy %s:4000\n}\n' "$domain" "$backend" > "$backup/site"
append=1
if grep -Fiq "$domain" "$backup/Caddyfile"; then
  tail -c "$(wc -c < "$backup/site")" "$backup/Caddyfile" | cmp -s - "$backup/site" || fail 'A different route already mentions this hostname. No change made.'
  append=0
fi
cp "$backup/Caddyfile" "$backup/proposed"
if [ "$append" = 1 ]; then cat "$backup/site" >> "$backup/proposed"; fi
docker_cmd exec -i -w /etc/caddy caddy caddy validate --config - --adapter caddyfile < "$backup/proposed" > "$backup/validate.log" 2>&1 ||
  fail "Caddy validation failed. Check $backup/validate.log on the NAS."
echo "Caddy configuration validated. Private backup at $backup"
# Attach the proxy to the isolated project. The review service never joins the household network.
if ! on_network caddy; then docker_cmd network connect "$network" caddy; fi
on_network caddy || fail 'Caddy did not join the review network.'
for f in proxy.env .env; do
  cp "$f" "$backup/$f"
  sed '/^REVIEW_SERVER_URL=/d; /^REVIEW_TRUST_PROXY=/d' "$f" > "$backup/new-$f"
  printf 'REVIEW_SERVER_URL=%s\nREVIEW_TRUST_PROXY=caddy\n' "$origin" >> "$backup/new-$f"
  chmod 600 "$backup/new-$f"
  if ! cmp -s "$f" "$backup/new-$f"; then mv "$backup/new-$f" "$f"; fi
done
compose_review config --quiet
compose_review up -d --no-build --no-deps review
ready=0
for attempt in $(seq 1 45); do
  body=$(docker_cmd exec caddy wget -q -T 3 -O - "http://$backend:4000/api/server" 2>/dev/null || true)
  if check_review "$body"; then ready=1; break; fi
  sleep 2
done
[ "$ready" = 1 ] || fail 'Caddy could not verify the private upstream. No Caddyfile change made.'
# A file bind mount retains its inode. Append to that file and reload in place after validating the candidate.
reload() { docker_cmd exec -w /etc/caddy caddy caddy reload --config /etc/caddy/Caddyfile --adapter caddyfile; }
if [ "$append" = 1 ]; then
  sudo cmp -s "$file" "$backup/Caddyfile" || fail 'Caddyfile changed during setup. Try again.'
  sudo tee -a "$file" < "$backup/site" >/dev/null
fi
if ! reload > "$backup/reload.log" 2>&1; then
  if [ "$append" = 1 ] && sudo cmp -s "$file" "$backup/proposed"; then
    sudo tee "$file" < "$backup/Caddyfile" >/dev/null
    reload >> "$backup/reload.log" 2>&1 || fail "Check Caddy manually. Recovery files in $backup"
  fi
  fail "Caddy reload failed. Check $backup/reload.log"
fi
echo 'Caddy reloaded. Waiting for HTTPS and the correct review server.'
for attempt in $(seq 1 40); do
  body=$(curl -fsS --max-time 5 --resolve "$domain:443:127.0.0.1" "$origin/api/server" 2>/dev/null || true)
  if check_review "$body"; then
    echo "Verified $origin on the NAS with the correct server ID and sign-in required."
    exit 0
  fi
  sleep 3
done
fail 'Caddy accepted the route but HTTPS is not ready. Check certificate issuance and DNS before retrying.'
