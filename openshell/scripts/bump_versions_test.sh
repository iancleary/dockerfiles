#!/usr/bin/env bash
# Offline checks for the version bump helpers and the pin layout.
set -euo pipefail

root=$(cd -P -- "$(dirname -- "$0")/../.." && pwd -P)
# shellcheck disable=SC1091
. "$root/openshell/scripts/bump-versions.sh"

fail() {
  printf 'FAIL %s\n' "$1" >&2
  exit 1
}

assert_eq() {
  local name=$1 got=$2 want=$3
  [[ "$got" == "$want" ]] || fail "${name}: got [${got}] want [${want}]"
}

status=0
got=$(newest_matching minor 1.2.3 1.2.0 1.2.4 1.3.0 1.2.4-rc.1) || status=$?
[[ "$status" -eq 0 ]] || fail "newest minor status ${status}"
assert_eq "newest minor" "$got" "1.2.4"

status=0
got=$(newest_matching zero 0.13.5 0.13.4 0.14.0 1.0.0) || status=$?
[[ "$status" -eq 0 ]] || fail "newest zero status ${status}"
assert_eq "newest zero" "$got" "0.14.0"

status=0
newest_matching minor 1.2.3 1.2.0 1.2.2 || status=$?
[[ "$status" -eq 2 ]] || fail "downgrade status ${status}"

status=0
newest_matching minor 1.2.3 1.3.0 1.3.1 || status=$?
[[ "$status" -eq 1 ]] || fail "no match status ${status}"

status=0
got=$(pick_action_tag 4 refs/tags/v4.4.1 refs/tags/v4.5.0 refs/tags/v5.0.0 refs/tags/v4.5.0-rc.1) || status=$?
[[ "$status" -eq 0 ]] || fail "action tag status ${status}"
assert_eq "action tag" "$got" "v4.5.0"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

printf '%s\n' \
  "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  one.tar.gz" \
  "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb *two.tar.gz" \
  >"$tmp/sums"
assert_eq "named checksum" "$(checksum_for_name "$tmp/sums" one.tar.gz)" \
  "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
assert_eq "star checksum" "$(checksum_for_name "$tmp/sums" two.tar.gz)" \
  "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
printf '%s\n' "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc  only.tar.gz" >"$tmp/one"
assert_eq "single sidecar" "$(checksum_for_name "$tmp/one" "")" \
  "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
if checksum_for_name "$tmp/sums" missing.tar.gz; then
  fail "missing checksum should fail"
fi

printf '%s\n' 'FD_VERSION=1.0.0' 'FD_SHA256_AMD64=abc' >"$tmp/env"
set_kv "$tmp/env" FD_VERSION 1.0.1
assert_eq "set version" "$(kv "$tmp/env" FD_VERSION)" "1.0.1"
assert_eq "untouched checksum" "$(kv "$tmp/env" FD_SHA256_AMD64)" "abc"
set_kv "$tmp/env" FD_VERSION 1.0.1
assert_eq "set same value" "$(kv "$tmp/env" FD_VERSION)" "1.0.1"

cat >"$tmp/channel.toml" <<'EOF'
[pkg.rustc]
version = "1.99.1 (58cf8f9c3 2026-10-13)"

[pkg.rustc.target.x86_64-unknown-linux-gnu]
xz_hash = "2ff05ff9c08a90861e7f6e4065b40a8b87463b4576186fd613871c3e37f2091f"
EOF
assert_eq "toml semver" "$(toml_value "$tmp/channel.toml" pkg.rustc version semver)" "1.99.1"
assert_eq "toml sha" \
  "$(toml_value "$tmp/channel.toml" pkg.rustc.target.x86_64-unknown-linux-gnu xz_hash sha256)" \
  "2ff05ff9c08a90861e7f6e4065b40a8b87463b4576186fd613871c3e37f2091f"

cd "$root"
[[ ! -f renovate.json ]] || fail "renovate.json should be gone"
[[ ! -f openshell/common/versions.env ]] || fail "common/versions.env should be gone"
[[ ! -f openshell/versions/node.env ]] || fail "node.env should be gone"
[[ -f .github/workflows/openshell-bump.yml ]] || fail "missing bump workflow"

if grep -R -n -E 'RUST_DIST_DATE|ARG (PI|CODEX|CLAUDE)_VERSION=' \
  openshell .github/workflows \
  --include='Dockerfile' --include='*.sh' --include='*.yml' --include='*.env' \
  --exclude=bump_versions_test.sh; then
  fail "hard-coded version arg or rust dist date remains"
fi

if grep -R -n -E 'NODE_VERSION|nodejs\.org|versions/node\.env' \
  openshell .github justfile \
  --include='Dockerfile' --include='*.sh' --include='*.yml' --include='*.env' --include='justfile' \
  --exclude=bump_versions_test.sh; then
  fail "node install pin remains"
fi

if grep -R -n -E '[a-f0-9]{64}' openshell \
  --include='Dockerfile' --include='install-*.sh' --exclude-dir=versions; then
  fail "sha256 pin lives outside versions/"
fi

dupes=$(grep -h -E '^[A-Z0-9_]+=' openshell/versions/*.env | cut -d= -f1 | sort | uniq -d || true)
[[ -z "$dupes" ]] || fail "duplicate version keys: ${dupes}"

debian=$(grep -E '^DEBIAN_IMAGE=' openshell/versions/base.env | cut -d= -f2-)
[[ "$debian" =~ ^debian:bookworm-slim@sha256:[a-f0-9]{64}$ ]] || fail "bad DEBIAN_IMAGE"

grep -q 'cron: "0 13 \* \* 1"' .github/workflows/openshell-bump.yml || fail "bump cron"
grep -q 'contents: write' .github/workflows/openshell-bump.yml || fail "contents write"
grep -q 'actions: write' .github/workflows/openshell-bump.yml || fail "actions write"
grep -q 'issues: write' .github/workflows/openshell-bump.yml || fail "issues write"
grep -q 'group: openshell-version-bump' .github/workflows/openshell-bump.yml || fail "concurrency group"
grep -q 'publish=release' .github/workflows/openshell-bump.yml || fail "release dispatch"
grep -q 'GH_REPO: ${{ github.repository }}' .github/workflows/openshell-bump.yml || fail "GH_REPO"
bump_token=$(awk '
  /^      - name: Bump version files$/ { in_step=1; next }
  in_step && /^      - name:/ { exit }
  in_step && /GH_TOKEN: \$\{\{ github.token \}\}/ { found=1 }
  END { if (found) print "yes" }
' .github/workflows/openshell-bump.yml)
[[ "$bump_token" == yes ]] || fail "bump step lacks GH_TOKEN"
bump_permissions=$(awk '
  /^  bump:$/ { in_job=1; next }
  in_job && /^  [a-z]/ { exit }
  in_job && /^    permissions:$/ { collecting=1; next }
  collecting && /^      contents: read$/ { contents=1; next }
  collecting && /^      [A-Za-z0-9-]+: / { extra=1 }
  collecting && /^    [A-Za-z0-9-]+:/ { collecting=0 }
  END { if (contents && !extra) print "yes" }
' .github/workflows/openshell-bump.yml)
[[ "$bump_permissions" == yes ]] || fail "bump job permissions are not contents read only"
grep -F -q 'gh issue list --repo' .github/workflows/openshell-bump.yml || fail "issue list repo"
grep -F -q 'gh issue comment "$number" --repo' .github/workflows/openshell-bump.yml || fail "issue comment repo"
grep -F -q 'gh issue create --repo' .github/workflows/openshell-bump.yml || fail "issue create repo"
grep -F -q 'gh workflow run openshell-images.yml --repo' .github/workflows/openshell-bump.yml || fail "dispatch repo"
grep -F -q 'bot_id=41898282' .github/workflows/openshell-bump.yml || fail "actions bot id"
grep -F -q 'just_recipes_test.sh' .github/workflows/openshell-bump.yml || fail "verify recipe check"
grep -F -q 'just_recipes_test.sh' .github/workflows/openshell-images.yml || fail "image workflow recipe check"
if grep -n 'quote(justfile())' openshell/justfile; then
  fail "module recipes must not call justfile()"
fi

printf 'hello\n' >"$tmp/blob"
good=$(sha256sum "$tmp/blob" | awk '{print $1}')
verify_sha256_file "$tmp/blob" "$good" "fixture"
bad=$(printf 'ab%.0s' {1..32})
if (verify_sha256_file "$tmp/blob" "$bad" "fixture") 2>/dev/null; then
  fail "checksum mismatch was accepted"
fi
assert_same_checksum "$good" "$good" "same"
assert_same_checksum "$good" "" "one source"
if (assert_same_checksum "$good" "$bad" "asset") 2>/dev/null; then
  fail "checksum disagreement was accepted"
fi
assert_eq "attestation verified" "$(classify_attestation_output 0 'ok')" "verified"
assert_eq "attestation absent" "$(classify_attestation_output 1 'Error: HTTP 404: Not Found')" "absent"
status=0
classify_attestation_output 1 'signature is invalid' >/dev/null || status=$?
[[ "$status" -ne 0 ]] || fail "bad attestation was accepted"
status=0
classify_attestation_output 1 'gh: To use GitHub CLI in a GitHub Actions workflow, set the GH_TOKEN environment variable.' >/dev/null || status=$?
[[ "$status" -ne 0 ]] || fail "missing GH_TOKEN was treated as a verified or absent attestation"

printf 'bump version tests passed\n'
