#!/usr/bin/env bash
# Clean-install check for a list repo. A stranger's "install" here is reading the list, so this acts as a stranger on a
# bare machine (fresh HOME, an empty working directory, a bare PATH, nothing from this checkout) and checks with curl alone
# that the repo's files are served and that the links in its README lead somewhere: the README, LICENSE and CONTRIBUTING
# answer 200 from raw.githubusercontent.com, and every http(s) link in the README is fetched. The links the repo owns (its
# own page and files) must answer 200, or the check fails. A link to somebody else's site or repo that answers 404 or 410 is
# listed as dead and a host that refuses an anonymous client (401, 403, 429, no answer) as unverified: both are printed so
# the list can be cleaned, neither fails the check, because an API endpoint listed here legitimately answers 404 at its
# root and the maintainers of those sites are not this repo. A check where no link answered 200 proves nothing and fails.
# It uses github.com and raw.githubusercontent.com only, never api.github.com, which rate-limits the shared runners.
# Exit 0 only when every step worked.
set -euo pipefail

REPO=Egoushka/awesome-x402

fail() { echo "OUTSIDER-FAIL: $*" >&2; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export HOME="$work/home"
mkdir -p "$HOME" "$work/empty"
cd "$work/empty"
export PATH=/usr/local/bin:/usr/bin:/bin
unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME

command -v curl >/dev/null || fail "curl is required on the machine"

raw="https://raw.githubusercontent.com/$REPO/HEAD"

echo "== the repo page answers"
code=$(curl -sS -L -o /dev/null -w '%{http_code}' -A 'outsider-check' "https://github.com/$REPO") || code=000
[ "$code" = 200 ] || fail "https://github.com/$REPO answered HTTP $code"

echo "== README, LICENSE and CONTRIBUTING are served"
for f in README.md LICENSE CONTRIBUTING.md; do
  code=$(curl -sS -L -o "$work/$f" -w '%{http_code}' -A 'outsider-check' "$raw/$f") || code=000
  [ "$code" = 200 ] || fail "$raw/$f answered HTTP $code"
  [ -s "$work/$f" ] || fail "$f is empty"
  echo "ok   $f"
done
grep -q '^# ' "$work/README.md" || fail "README has no H1 title"

echo "== the links in the README"
grep -oE 'https?://[A-Za-z0-9._~:/?#@!$&*+,;=%-]*' "$work/README.md" | sed 's/[.,;:)]*$//' | sort -u > "$work/links"
n=$(wc -l < "$work/links")
[ "$n" -gt 0 ] || fail "the README links to nothing"

probe() {
  local code
  code=$(curl -sS -L -o /dev/null -w '%{http_code}' -A 'outsider-check' "$1" 2>/dev/null) || code=000
  printf '%s %s\n' "$code" "$1"
}
export -f probe
par=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)

xargs -P "$par" -I{} bash -c 'probe "$1"' _ {} < "$work/links" > "$work/pass1"
# a second pass for every answer that was not conclusive the first time (a throttled shared runner shows up as 429)
awk '$1 != 200 && $1 != 404 && $1 != 410 {print $2}' "$work/pass1" > "$work/again"
awk '$1 == 200 || $1 == 404 || $1 == 410' "$work/pass1" > "$work/final"
if [ -s "$work/again" ]; then
  xargs -P "$par" -I{} bash -c 'probe "$1"' _ {} < "$work/again" >> "$work/final"
fi

ok=$(awk '$1 == 200' "$work/final" | wc -l)
dead=$(awk '$1 == 404 || $1 == 410' "$work/final" | wc -l)
unverified=$(awk '$1 != 200 && $1 != 404 && $1 != 410' "$work/final" | wc -l)
awk '$1 != 200 && $1 != 404 && $1 != 410 {print "unverified " $1 " " $2}' "$work/final" | sort -k3
awk '$1 == 404 || $1 == 410 {print "dead " $1 " " $2}' "$work/final" | sort -k3
echo "$n links: $ok answer 200, $dead dead, $unverified unverified"
# the repo's own links must answer
own=$(awk -v p="https://github.com/$REPO" '$1 != 200 && ($2 == p || index($2, p "/") == 1 || index($2, p "#") == 1)' "$work/final")
[ -z "$own" ] || { echo "$own" >&2; fail "this repo's own links in the README do not answer 200"; }
[ "$ok" -gt 0 ] || fail "no link in the README could be checked"
echo "ok"
