# Replace only our own marked block in a single, explicitly named virtual host.
# Refuse unknown layouts rather than appending another site or changing a wildcard.
BEGIN {
  while ((getline line < snippet) > 0) {
    gsub(/RELEASE/, release, line)
    block = block line "\n"
  }
  close(snippet)
}
$0 ~ /^[[:space:]]*# BEGIN Playarr public pages[[:space:]]*$/ {
  if (!inside || skipping || ++markers > 1) bad = 1
  skipping = 1
  next
}
$0 ~ /^[[:space:]]*# END Playarr public pages[[:space:]]*$/ {
  if (!skipping) bad = 1
  skipping = 0
  next
}
skipping { next }
/^[[:space:]]*(https:\/\/)?tracklist[.]me(:443)?[[:space:]]*[{][[:space:]]*(#.*)?$/ {
  count++
  inside = 1
  print
  printf "%s", block
  next
}
$0 ~ /^[^[:space:]#].*[{][[:space:]]*$/ { inside = 0 }
inside && /(^|[[:space:]])\/(privacy|support|credits|playarr-site)(\/|[[:space:]]|$)/ { bad = 1 }
{ print }
END { if (count != 1 || bad || skipping || !length(block)) exit 1 }
