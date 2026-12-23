#!/bin/bash
# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

# Offline regression test for scripts/linux/openc3_upgrade.sh.
#
# Builds a scratch "cosmos-project" with tags v1 and v2 and a user project
# cloned from v1 that has committed its own compose.override.yaml, .env.local,
# cacert.local.pem, plugins/ and custom/. Then it checks that 'upgrade v2 --preview' and 'upgrade v2'
# leave those files alone, that the upgrade still applies v2, and that the
# v1 script hands off to the v2 script. A git 'insteadOf' rule points the
# script's hard-coded GitHub URL at the scratch repo, so nothing hits the
# network.
#
# Usage: scripts/tests/test_openc3_upgrade.sh [path/to/openc3_upgrade.sh]

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="${1:-$ROOT/scripts/linux/openc3_upgrade.sh}"
CORE_URL="https://github.com/OpenC3/cosmos-project.git"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# Keep the user's git config out of the test.
export GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_GLOBAL="$WORK/gitconfig"
: > "$GIT_CONFIG_GLOBAL"
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
unset OPENC3_UPGRADE_REEXEC OPENC3_CACERT_FILE

FAILED=0
fail() {
  echo "FAIL: $*" >&2
  FAILED=1
}

cert() {
  printf -- '-----BEGIN CERTIFICATE-----\n%s\n-----END CERTIFICATE-----\n' "$1"
}

# --- Upstream project with tags v1 and v2 ---------------------------------
UPSTREAM="$WORK/upstream"
git init -q -b main "$UPSTREAM"
mkdir -p "$UPSTREAM/scripts/linux"
cp "$SCRIPT" "$UPSTREAM/scripts/linux/openc3_upgrade.sh"
echo "version: v1" > "$UPSTREAM/compose.yaml"
echo "removed in v2" > "$UPSTREAM/dropped.txt"
{ cert PUBLICKEPT; cert PUBLICREMOVED; } > "$UPSTREAM/cacert.pem"
printf '.env.local\n' > "$UPSTREAM/.gitignore"
git -C "$UPSTREAM" add -A
git -C "$UPSTREAM" commit -q -m v1
git -C "$UPSTREAM" tag v1

echo "version: v2" > "$UPSTREAM/compose.yaml"
git -C "$UPSTREAM" rm -q dropped.txt
echo "# reads cacert.local.pem" > "$UPSTREAM/openc3.sh"
{ cert PUBLICKEPT; cert PUBLICADDED; } > "$UPSTREAM/cacert.pem"
# Mark the v2 script so the test can see the handoff ran it.
awk '{ print } /^set -e$/ { print "echo UPGRADE_SCRIPT_FROM_V2" }' "$SCRIPT" > "$UPSTREAM/scripts/linux/openc3_upgrade.sh"
git -C "$UPSTREAM" add -A
git -C "$UPSTREAM" commit -q -m v2
git -C "$UPSTREAM" tag v2

# --- User project on v1 with its own committed files ----------------------
make_project() {
  local project="$1"
  git clone -q --branch v1 "$UPSTREAM" "$project" 2> /dev/null
  git -C "$project" checkout -q -b main
  git -C "$project" config url."file://$UPSTREAM".insteadOf "$CORE_URL"
  printf 'services:\n  openc3-traefik:\n    ports: ["0.0.0.0:2900:2900"]\n' > "$project/compose.override.yaml"
  echo "OPENC3_EXTERNAL_URL=https://mydomain.com" > "$project/.env.local"
  cert COMMITTEDCA > "$project/cacert.local.pem"
  mkdir -p "$project/plugins/DEFAULT/my-plugin"
  echo "my plugin" > "$project/plugins/DEFAULT/my-plugin/plugin.txt"
  mkdir -p "$project/custom/openc3-operator"
  echo "FROM openc3inc/openc3-operator" > "$project/custom/openc3-operator/Dockerfile"
  git -C "$project" add -f compose.override.yaml .env.local cacert.local.pem plugins custom
  git -C "$project" commit -q -m "user files"
}

USER_FILES=(compose.override.yaml .env.local cacert.local.pem plugins/DEFAULT/my-plugin/plugin.txt custom/openc3-operator/Dockerfile)

check_user_files() {
  local project="$1" label="$2" file
  for file in "${USER_FILES[@]}"; do
    if [[ ! -f "$project/$file" ]]; then
      fail "$label: $file was deleted"
    elif ! git -C "$project" diff --quiet HEAD -- "$file"; then
      fail "$label: $file was modified"
    fi
  done
}

# --- upgrade --preview ----------------------------------------------------
PREVIEW="$WORK/preview"
make_project "$PREVIEW"
preview_out="$(cd "$PREVIEW" && "$PREVIEW/scripts/linux/openc3_upgrade.sh" v2 --preview 2>&1)" ||
  fail "--preview exited non-zero: $preview_out"
check_user_files "$PREVIEW" "--preview"
[[ "$preview_out" == *"version: v2"* ]] || fail "--preview did not show the v2 changes"
for file in "${USER_FILES[@]}"; do
  [[ "$preview_out" != *"/$file"* ]] || fail "--preview lists $file"
done
git -C "$PREVIEW" diff --quiet HEAD || fail "--preview changed the working tree"

# --- upgrade --------------------------------------------------------------
# Run from a subdirectory: the script must still apply every path.
UPGRADE="$WORK/upgrade"
make_project "$UPGRADE"
upgrade_out="$(cd "$UPGRADE/plugins" && "$UPGRADE/scripts/linux/openc3_upgrade.sh" v2 2>&1)" ||
  fail "upgrade exited non-zero: $upgrade_out"
check_user_files "$UPGRADE" "upgrade"
[[ "$(cat "$UPGRADE/compose.yaml")" == "version: v2" ]] || fail "upgrade did not apply compose.yaml from v2"
[[ ! -e "$UPGRADE/dropped.txt" ]] || fail "upgrade did not delete a file v2 removed"
[[ "$upgrade_out" == *UPGRADE_SCRIPT_FROM_V2* ]] || fail "upgrade did not hand off to the v2 upgrade script"

# --- private CAs in cacert.pem --------------------------------------------
UPSTREAM_V2_CACERT="$(git -C "$UPSTREAM" show v2:cacert.pem)"

CACERT="$WORK/cacert"
make_project "$CACERT"
# CRLF, and an existing cacert.local.pem without a final newline
{ cert PRIVATEONE | sed 's/$/\r/'; cert COMMITTEDCA; cert PRIVATETWO; } >> "$CACERT/cacert.pem"
printf '%s' "$(cert COMMITTEDCA)" > "$CACERT/cacert.local.pem"
echo '      - "./cacert.pem:/devel/cacert.pem"' >> "$CACERT/compose.override.yaml"
git -C "$CACERT" commit -q -am "private CAs"

cacert_out="$(cd "$CACERT" && ./scripts/linux/openc3_upgrade.sh v2 --preview 2>&1)" ||
  fail "cacert --preview exited non-zero: $cacert_out"
[[ "$cacert_out" == *"compose.override.yaml mounts ./cacert.pem"* ]] || fail "no warning about the override's cacert.pem mount"
[[ "$cacert_out" == *"Would move 2 "* ]] || fail "cacert --preview did not report the private CAs"
git -C "$CACERT" diff --quiet HEAD || fail "cacert --preview changed the working tree"

cacert_out="$(cd "$CACERT" && ./scripts/linux/openc3_upgrade.sh v2 2>&1)" ||
  fail "cacert upgrade exited non-zero: $cacert_out"
[[ "$(cat "$CACERT/cacert.pem")" == "$UPSTREAM_V2_CACERT" ]] || fail "upgrade did not apply cacert.pem from v2"
[[ "$(cat "$CACERT/cacert.local.pem")" == "$(cert COMMITTEDCA; cert PRIVATEONE; cert PRIVATETWO)" ]] ||
  fail "cacert.local.pem is wrong after the upgrade: $(cat "$CACERT/cacert.local.pem")"

# Recovery after an old upgrade script replaced cacert.pem: restore it from git
# and run the same upgrade again. CAs already moved must not be added twice.
cp "$CACERT/cacert.local.pem" "$WORK/migrated.pem"
git -C "$CACERT" checkout -q HEAD -- cacert.pem
git -C "$CACERT" add -A
(cd "$CACERT" && ./scripts/linux/openc3_upgrade.sh v2 > /dev/null 2>&1) || fail "second cacert upgrade exited non-zero"
cmp -s "$CACERT/cacert.local.pem" "$WORK/migrated.pem" || fail "a second upgrade changed cacert.local.pem"
[[ "$(cat "$CACERT/cacert.pem")" == "$UPSTREAM_V2_CACERT" ]] || fail "a second upgrade did not apply cacert.pem from v2"

# cacert.pem replaced with only the user's CA
REPLACED="$WORK/replaced"
make_project "$REPLACED"
git -C "$REPLACED" rm -q cacert.local.pem
cert PRIVATEONE > "$REPLACED/cacert.pem"
replaced_out="$(cd "$REPLACED" && ./scripts/linux/openc3_upgrade.sh v2 2>&1)" ||
  fail "replaced cacert upgrade exited non-zero: $replaced_out"
[[ "$(cat "$REPLACED/cacert.local.pem" 2> /dev/null)" == "$(cert PRIVATEONE)" ]] || fail "a replaced cacert.pem was not moved"
[[ "$replaced_out" == *"trust the public CAs"* ]] || fail "no warning that public CAs are trusted again"

# v1 doesn't read cacert.local.pem, so nothing may be moved there
OLD_TARGET="$WORK/old-target"
make_project "$OLD_TARGET"
git -C "$OLD_TARGET" rm -q cacert.local.pem
cert PRIVATEONE >> "$OLD_TARGET/cacert.pem"
(cd "$OLD_TARGET" && ./scripts/linux/openc3_upgrade.sh v1 > /dev/null 2>&1) || fail "upgrade to v1 exited non-zero"
[[ ! -e "$OLD_TARGET/cacert.local.pem" ]] || fail "moved CAs for a release that doesn't read cacert.local.pem"

# Without the release history private CAs can't be told apart, so stop before
# cacert.pem is replaced
NO_HISTORY="$WORK/no-history"
make_project "$NO_HISTORY"
cert PRIVATEONE >> "$NO_HISTORY/cacert.pem"
cp "$NO_HISTORY/cacert.pem" "$WORK/unmigrated.pem"
mkdir "$WORK/bin"
printf '#!/bin/bash\n[[ "$1" != log ]] || exit 1\nexec "%s" "$@"\n' "$(command -v git)" > "$WORK/bin/git"
chmod +x "$WORK/bin/git"
if (cd "$NO_HISTORY" && PATH="$WORK/bin:$PATH" ./scripts/linux/openc3_upgrade.sh v2 > /dev/null 2>&1); then
  fail "upgrade continued without the cacert.pem history"
fi
cmp -s "$NO_HISTORY/cacert.pem" "$WORK/unmigrated.pem" || fail "upgrade replaced cacert.pem without moving private CAs"

# A write that fails partway must not leave a cut-off certificate behind: TLS
# clients reject the whole file, and running the upgrade again wouldn't fix it
PARTIAL="$WORK/partial"
make_project "$PARTIAL"
cert PRIVATEONE >> "$PARTIAL/cacert.pem"
mkdir "$WORK/partial-bin"
printf '#!/bin/bash\n[[ "$1" == "|" ]] || exec "%s" "$@"\nhead -c 40\nexit 1\n' "$(command -v tr)" > "$WORK/partial-bin/tr"
chmod +x "$WORK/partial-bin/tr"
if (cd "$PARTIAL" && PATH="$WORK/partial-bin:$PATH" ./scripts/linux/openc3_upgrade.sh v2 > /dev/null 2>&1); then
  fail "upgrade continued after cacert.local.pem could not be written"
fi
check_user_files "$PARTIAL" "partial write"
cmp -s "$PARTIAL/cacert.pem" "$WORK/unmigrated.pem" || fail "partial write: cacert.pem was replaced"

# An unedited cacert.pem has nothing to move, even with a CA that v2 removed
UNEDITED="$WORK/unedited"
make_project "$UNEDITED"
git -C "$UNEDITED" rm -q cacert.local.pem
(cd "$UNEDITED" && ./scripts/linux/openc3_upgrade.sh v2 > /dev/null 2>&1) || fail "unedited cacert upgrade exited non-zero"
[[ ! -e "$UNEDITED/cacert.local.pem" ]] || fail "created cacert.local.pem for an unedited cacert.pem"

# --- downgrade ------------------------------------------------------------
# A release from before cacert.local.pem hands off too, but its script would
# delete the file
git -C "$UPSTREAM" checkout -q -b before-local-cas v1
sed 's/cacert\.local\.pem/unknown.pem/g' "$SCRIPT" > "$UPSTREAM/scripts/linux/openc3_upgrade.sh"
git -C "$UPSTREAM" commit -q -am v0
git -C "$UPSTREAM" tag v0
git -C "$UPSTREAM" checkout -q main
DOWNGRADE="$WORK/downgrade"
make_project "$DOWNGRADE"
downgrade_out="$(cd "$DOWNGRADE" && ./scripts/linux/openc3_upgrade.sh v0 2>&1)" || fail "downgrade exited non-zero: $downgrade_out"
check_user_files "$DOWNGRADE" "downgrade"

# --- openc3.sh joins cacert.pem and cacert.local.pem ----------------------
BUNDLE="$WORK/bundle"
mkdir -p "$BUNDLE/bin"
cp "$ROOT/openc3.sh" "$ROOT/.env" "$ROOT/compose.yaml" "$BUNDLE/"
printf '#!/bin/bash\necho "${OPENC3_CACERT_FILE:-unset}" > "%s"\n' "$BUNDLE/selected" > "$BUNDLE/bin/docker"
chmod +x "$BUNDLE/bin/docker"
cert PUBLICKEPT > "$BUNDLE/cacert.pem"
cert PRIVATEONE > "$BUNDLE/cacert.local.pem"
bundle_certs() {
  PATH="$BUNDLE/bin:$PATH" "$BUNDLE/openc3.sh" status > /dev/null 2>&1 || true
  grep -v -e '-----' -e '^$' "$BUNDLE/cacert.pem.bundle" | paste -sd ' ' -
}
[[ "$(bundle_certs)" == "PUBLICKEPT PRIVATEONE" ]] || fail "cacert.pem.bundle doesn't have both files"
[[ "$(cat "$BUNDLE/selected")" == "./cacert.pem.bundle" ]] || fail "openc3.sh didn't select cacert.pem.bundle"
OPENC3_CACERT_FILE=/shell/ca.pem bundle_certs > /dev/null
[[ "$(cat "$BUNDLE/selected")" == "/shell/ca.pem" ]] || fail "openc3.sh overrides the shell's OPENC3_CACERT_FILE"
echo "OPENC3_CACERT_FILE=/env/ca.pem" > "$BUNDLE/.env.local"
bundle_certs > /dev/null
[[ "$(cat "$BUNDLE/selected")" == "unset" ]] || fail "openc3.sh overrides OPENC3_CACERT_FILE from .env.local"
rm "$BUNDLE/.env.local"
# .env.local can still select the bundle once cacert.local.pem is gone
rm "$BUNDLE/cacert.local.pem"
cert PUBLICADDED >> "$BUNDLE/cacert.pem"
[[ "$(bundle_certs)" == "PUBLICKEPT PUBLICADDED" ]] || fail "cacert.pem.bundle kept a removed CA"
[[ "$(cat "$BUNDLE/selected")" == "unset" ]] || fail "openc3.sh overrides .env.local without a cacert.local.pem"

# --- 'cosmos' remote ------------------------------------------------------
ENT_URL="https://repos.openc3.com/OpenC3/cosmos-enterprise-project.git"
OLD_ENT_URL="https://github.com/OpenC3/cosmos-enterprise-project.git"
MIRROR_URL="https://mirror.example.com/OpenC3/cosmos-project.git"
# A mirror whose URL doesn't name either edition
CUSTOM_URL="https://git.example.com/ops/openc3.git"

# Runs 'upgrade <tag> --preview' in a new project and checks the 'cosmos'
# remote's configured URL (not the insteadOf rewrite) afterwards.
#
# Usage: check_remote <label> <start_url> <tag> <want_url> [old_ent_rewrite] [edition]
#   label            names the project directory and failure messages
#   start_url        the 'cosmos' remote before the upgrade ("" for none)
#   tag              the tag to upgrade to
#   want_url         the 'cosmos' remote expected after the upgrade
#   old_ent_rewrite  if given, an insteadOf rule sends the old GitHub
#                    enterprise URL here
#   edition          'enterprise' makes the project an Enterprise one;
#                    default core
check_remote() {
  local label="$1" start_url="$2" tag="$3" want_url="$4" old_ent_rewrite="${5:-}" edition="${6:-core}" project out url
  project="$WORK/remote-$label"
  make_project "$project"
  [[ "$edition" != enterprise ]] || mkdir "$project/openc3-enterprise-traefik"
  for url in "$ENT_URL" "$MIRROR_URL" "$CUSTOM_URL"; do
    git -C "$project" config --add url."file://$UPSTREAM".insteadOf "$url"
  done
  [[ -z "$old_ent_rewrite" ]] || git -C "$project" config --add url."$old_ent_rewrite".insteadOf "$OLD_ENT_URL"
  [[ -z "$start_url" ]] || git -C "$project" remote add cosmos "$start_url"
  out="$(cd "$project" && ./scripts/linux/openc3_upgrade.sh "$tag" --preview 2>&1)" ||
    fail "$label: upgrade exited non-zero: $out"
  url="$(git -C "$project" config --get remote.cosmos.url || true)"
  [[ "$url" == "$want_url" ]] || fail "$label: cosmos remote is '$url', expected '$want_url'"
}

check_remote no-remote "" v2 "$CORE_URL"
check_remote no-remote-enterprise "" enterprise-v2 "$ENT_URL"
check_remote core-to-enterprise "$CORE_URL" enterprise-v2 "$ENT_URL"
check_remote mirror-kept "$MIRROR_URL" v2 "$MIRROR_URL"
check_remote custom-kept "$CUSTOM_URL" v2 "$CUSTOM_URL"
# Going from Core to Enterprise always needs the Enterprise repo, whatever the
# Core project's remote was. A Core mirror would apply Core files instead.
check_remote core-custom-to-enterprise "$CUSTOM_URL" enterprise-v2 "$ENT_URL"
check_remote core-mirror-to-enterprise "$MIRROR_URL" enterprise-v2 "$ENT_URL"
# An Enterprise project's mirror is kept, even if its URL looks like Core's.
check_remote enterprise-mirror-kept "$MIRROR_URL" v2 "$MIRROR_URL" "" enterprise
check_remote enterprise-custom-kept "$CUSTOM_URL" v2 "$CUSTOM_URL" "" enterprise
# An Enterprise project on the official Core URL moves to Enterprise.
check_remote enterprise-from-core-url "$CORE_URL" v2 "$ENT_URL" "" enterprise
# A Core project on an official Enterprise URL moves back to Core.
check_remote enterprise-url-to-core "$ENT_URL" v2 "$CORE_URL"
check_remote enterprise-kept "$ENT_URL" enterprise-v2 "$ENT_URL" "" enterprise
check_remote old-enterprise-migrated "$OLD_ENT_URL" enterprise-v2 "$ENT_URL" "" enterprise
# The documented one-time step for older scripts: a rule sending the old URL
# to repos.openc3.com lets the old script fetch, and it hands off with the
# remote still on the old URL. The handed-off script moves it.
OPENC3_UPGRADE_REEXEC=1 check_remote old-enterprise-handoff "$OLD_ENT_URL" enterprise-v2 "$ENT_URL" "$ENT_URL" enterprise
# A rule sending the old URL to the user's own mirror is kept.
check_remote old-enterprise-mirror-kept "$OLD_ENT_URL" enterprise-v2 "$OLD_ENT_URL" "file://$UPSTREAM" enterprise
# The same for a Core project going to Enterprise with an older script, which
# sets the old URL before it hands off.
OPENC3_UPGRADE_REEXEC=1 check_remote core-old-enterprise-handoff "$OLD_ENT_URL" enterprise-v2 "$ENT_URL" "$ENT_URL"
OPENC3_UPGRADE_REEXEC=1 check_remote core-old-enterprise-mirror-handoff "$OLD_ENT_URL" enterprise-v2 "$OLD_ENT_URL" "file://$UPSTREAM"

if [[ "$FAILED" -ne 0 ]]; then
  exit 1
fi
echo "openc3_upgrade.sh tests passed"
