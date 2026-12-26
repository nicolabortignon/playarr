#!/bin/sh
# make publish: a TV release from this Mac, with the upload key kept here rather than in GitHub's secrets
# (docs/tv/release.md §2). It builds HEAD, which must already be on origin/main, in a clean worktree (make
# release-head), signed with the key named in the repo's .env. Then it tags the commit tv-v<versionName>, pushes the tag
# and puts the APK on a GitHub release that isn't marked latest, so the server's updater never takes it; the sideload
# app on the TVs finds it there and offers it in Settings → About.
#
# Needs nothing but git, curl and node: the GitHub token is the one git pushes with (`git credential fill`), which needs
# Contents read and write on the repository. Run again after a failure, it carries on: a tag already pushed for this
# commit is kept, and a release already there stops it.
set -eu

cd "$(dirname "$0")/.." # apps/tv
REPO=nicolabortignon/playarr
API="https://api.github.com/repos/$REPO"
UPLOADS="https://uploads.github.com/repos/$REPO"

commit=$(git rev-parse HEAD)
version=$(git show "$commit:apps/tv/app/build.gradle.kts" | sed -n 's/^ *versionName = "\(.*\)"/\1/p')
[ -n "$version" ] || { echo "No versionName in app/build.gradle.kts at $commit" >&2; exit 1; }
tag="tv-v$version"
apk="build/release/playarr-tv-$version.apk"

git fetch -q origin main
git merge-base --is-ancestor "$commit" origin/main ||
  { echo "HEAD ($commit) isn't on origin/main: push it first, so every release is built from a public commit." >&2; exit 1; }

remote_tag=$(git ls-remote --tags origin "refs/tags/$tag^{}" "refs/tags/$tag" | awk '{print $1}' | tail -n 1)
if [ -n "$remote_tag" ] && [ "$remote_tag" != "$commit" ]; then
  echo "$tag is already another commit ($remote_tag): raise versionName in app/build.gradle.kts." >&2; exit 1
fi

token=$(printf 'protocol=https\nhost=github.com\n\n' | git credential fill 2>/dev/null | sed -n 's/^password=//p')
[ -n "$token" ] || { echo "git has no GitHub token for github.com (git credential fill): store one with Contents read and write." >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# The token goes in a file curl reads, never on a command line other processes can see.
printf 'Authorization: Bearer %s\nAccept: application/vnd.github+json\nX-GitHub-Api-Version: 2022-11-28\n' "$token" > "$work/headers"
chmod 600 "$work/headers"
github() { curl -sS -H @"$work/headers" "$@"; }
json() { node -e 'let s = ""; process.stdin.on("data", d => s += d).on("end", () => { const v = JSON.parse(s)[process.argv[1]]; if (v != null) console.log(v) })' "$1"; }

status=$(github -o /dev/null -w '%{http_code}' "$API/releases/tags/$tag")
[ "$status" = 404 ] || { echo "$tag already has a GitHub release (or GitHub answered $status): nothing to do." >&2; exit 1; }

# The APK: built afresh unless build/release has this commit's already.
if [ ! -f "$apk" ] || [ "$(cat "build/release/playarr-tv-$version.commit" 2>/dev/null)" != "$commit" ]; then
  make release-head
fi

if [ -z "$remote_tag" ]; then
  git rev-parse -q --verify "refs/tags/$tag" >/dev/null || git tag "$tag" "$commit"
  git push -q origin "refs/tags/$tag"
fi

git show "$commit:apps/tv/store/en-US/whats-new.txt" > "$work/notes"
node -e 'const fs = require("fs"); const [tag, version, notes] = process.argv.slice(1);
  process.stdout.write(JSON.stringify({ tag_name: tag, name: `Playarr for TV ${version}`, body: fs.readFileSync(notes, "utf8"), make_latest: "false" }))' \
  "$tag" "$version" "$work/notes" > "$work/release.json"
github -f -X POST --data-binary @"$work/release.json" "$API/releases" > "$work/release"
id=$(json id < "$work/release")
page=$(json html_url < "$work/release")

name="playarr-tv-$version.apk"
github -f -X POST -H 'Content-Type: application/vnd.android.package-archive' --data-binary @"$apk" \
  "$UPLOADS/releases/$id/assets?name=$name" > "$work/asset"

# The TV checks the download against GitHub's digest: make sure it's this APK's.
digest=$(json digest < "$work/asset")
expected="sha256:$(shasum -a 256 "$apk" | cut -d ' ' -f 1)"
if [ -n "$digest" ] && [ "$digest" != "$expected" ]; then
  echo "GitHub has $name as $digest, but the APK is $expected: delete the release and run make publish again." >&2; exit 1
fi
echo "Published $page ($name, $(json size < "$work/asset") bytes)"
