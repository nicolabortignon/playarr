#!/bin/bash
# Copy only the verified Creative Commons files to a new directory on the NAS.
# Run from the checkout with an SSH alias or user@nas. No Docker or Playarr settings change.
set -euo pipefail
if [[ $# != 1 || ! $1 =~ ^[[:alnum:]_][[:alnum:]_.@-]*$ ]]; then
  echo 'Usage: bash scripts/copy-review-music.sh user@nas' >&2
  exit 2
fi

cd "$(dirname "$0")/../review-media/Creative Commons"
# Avoid sending unrelated files, links, or a folder from another library.
[[ -f SHA256SUMS && ! -L SHA256SUMS && -f collection.json && -f CREDITS.txt ]]
files=(SHA256SUMS)
while IFS= read -r line; do
  file=${line:66}
  if [[ ! $line =~ ^[0-9a-f]{64}"  " || $file == /* || $file == -* || $file == *..* || ! -f $file || -L $file ]]; then
    echo 'Unexpected path or file in SHA256SUMS' >&2
    exit 1
  fi
  files+=("$file")
done < SHA256SUMS
[[ ${#files[@]} -gt 1 ]]
shasum -a 256 -c SHA256SUMS >/dev/null

# The NAS is Debian. Only rename the staging directory after a second checksum check.
# The target is a sibling of Lidarr's music directory. Never merge into an existing collection.
COPYFILE_DISABLE=1 tar -cf - -- "${files[@]}" | ssh -T -o StrictHostKeyChecking=yes -o ClearAllForwardings=yes -o ConnectTimeout=10 "$1" '
  set -eu
  cd /volume2/data/media
  target=playarr-example
  if [ -e "$target" ] || [ -L "$target" ]; then
    echo "The example directory already exists. No files changed." >&2
    exit 1
  fi
  stage=$(mktemp -d .playarr-example.XXXXXXXX)
  echo "Receiving music in $PWD/$stage"
  tar --no-same-owner -xf - -C "$stage"
  (cd "$stage" && sha256sum --check --quiet SHA256SUMS)
  chmod 755 "$stage"
  mv -nT "$stage" "$target"
  test ! -d "$stage"
  echo "Verified $PWD/$target"
'
