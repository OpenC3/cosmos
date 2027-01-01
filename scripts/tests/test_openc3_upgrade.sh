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
# plugins/ and custom/. Then it checks that 'upgrade v2 --preview' and 'upgrade v2'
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
unset OPENC3_UPGRADE_REEXEC OPENC3_REDIS_PASSWORD OPENC3_SR_REDIS_PASSWORD

FAILED=0
fail() {
  echo "FAIL: $*" >&2
  FAILED=1
}

# --- Upstream project with tags v1 and v2 ---------------------------------
UPSTREAM="$WORK/upstream"
git init -q -b main "$UPSTREAM"
mkdir -p "$UPSTREAM/scripts/linux"
cp "$SCRIPT" "$UPSTREAM/scripts/linux/openc3_upgrade.sh"
echo "version: v1" > "$UPSTREAM/compose.yaml"
echo "removed in v2" > "$UPSTREAM/dropped.txt"
printf '.env.local\n' > "$UPSTREAM/.gitignore"
git -C "$UPSTREAM" add -A
git -C "$UPSTREAM" commit -q -m v1
git -C "$UPSTREAM" tag v1

echo "version: v2" > "$UPSTREAM/compose.yaml"
git -C "$UPSTREAM" rm -q dropped.txt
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
  mkdir -p "$project/plugins/DEFAULT/my-plugin"
  echo "my plugin" > "$project/plugins/DEFAULT/my-plugin/plugin.txt"
  mkdir -p "$project/custom/openc3-operator"
  echo "FROM openc3inc/openc3-operator" > "$project/custom/openc3-operator/Dockerfile"
  git -C "$project" add -f compose.override.yaml .env.local plugins custom
  git -C "$project" commit -q -m "user files"
}

USER_FILES=(compose.override.yaml .env.local plugins/DEFAULT/my-plugin/plugin.txt custom/openc3-operator/Dockerfile)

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
  [[ "$preview_out" != *"$file"* ]] || fail "--preview lists $file"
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

# --- Redis passwords in users.acl -----------------------------------------
ACL=openc3-redis/users.acl
cp "$SCRIPT" "$UPSTREAM/scripts/linux/openc3_upgrade.sh"
printf 'OPENC3_REDIS_PASSWORD=default1\nDOMAIN=example\n' > "$UPSTREAM/.env"
mkdir -p "$UPSTREAM/openc3-redis"
printf 'user openc3 on #default1 allkeys +@read\nuser scriptrunner on #default2 +@read\nuser default off' > "$UPSTREAM/$ACL"
git -C "$UPSTREAM" add -A
git -C "$UPSTREAM" commit -q -m v3
git -C "$UPSTREAM" tag v3
# v4 changes the permissions and, like Enterprise, v4ent moves the file
printf 'user openc3 on #default1 allkeys +@read -@dangerous\nuser scriptrunner on #default2 +@read\nuser default off' > "$UPSTREAM/$ACL"
git -C "$UPSTREAM" commit -qam v4
git -C "$UPSTREAM" tag v4
mkdir "$UPSTREAM/openc3-enterprise-redis"
git -C "$UPSTREAM" mv "$ACL" openc3-enterprise-redis/users.acl
git -C "$UPSTREAM" commit -qm v4ent
git -C "$UPSTREAM" tag v4ent

# Usage: check_acl <label> <openc3 token in users.acl> <.env.local> <answers> <tag> <openc3 token after> [scriptrunner token after]
check_acl() {
  local label="acl-$1" token="$2" env_local="$3" answers="$4" tag="$5" want="$6" want_sr="${7:-#default2}" file="$ACL" project out
  project="$WORK/$label"
  git clone -q --branch v3 "$UPSTREAM" "$project" 2> /dev/null
  git -C "$project" config url."file://$UPSTREAM".insteadOf "$CORE_URL"
  git -C "$project" config --add url."file://$UPSTREAM".insteadOf "$ENT_URL"
  printf 'user openc3 on %s allkeys +@read\nuser scriptrunner on #default2 +@read\nuser default off' "$token" > "$project/$ACL"
  [[ -z "$env_local" ]] || printf '%s\n' "$env_local" > "$project/.env.local"
  out="$(cd "$project" && ./scripts/linux/openc3_upgrade.sh "$tag" 2>&1 <<< "$answers")" ||
    fail "$label: upgrade exited non-zero: $out"
  [[ "$tag" != enterprise-* ]] || file=openc3-enterprise-redis/users.acl
  [[ "$(cat "$project/$file")" == "user openc3 on $want allkeys +@read -@dangerous
user scriptrunner on $want_sr +@read
user default off" ]] || fail "$label: users.acl is wrong: $(cat "$project/$file") $out"
}
sha() { local text="$1"; printf '%s' "$text" | shasum -a 256 | cut -d' ' -f1; }
PASSWORD='p$a%s"s/w&o!rd='

DEFAULT='#default1'
check_acl unedited "$DEFAULT" "" "" v4 "$DEFAULT"
check_acl env-local '#mine' "OPENC3_REDIS_PASSWORD='$PASSWORD'" "" v4 "#$(sha "$PASSWORD")"
check_acl scriptrunner "$DEFAULT" "OPENC3_SR_REDIS_PASSWORD=mine2" "" v4 "$DEFAULT" "#$(sha mine2)"
check_acl option-like '#mine' "OPENC3_REDIS_PASSWORD=-h" "" v4 "#$(sha -h)"
# The hash must match what openc3.sh loads: comments, nested quotes, variables
# from .env, and a shell variable over .env.local
check_acl comment '#mine' "export OPENC3_REDIS_PASSWORD=mine  # comment" "" v4 "#$(sha mine)"
check_acl nested-quotes '#mine' "OPENC3_REDIS_PASSWORD=\"'mine'\"" "" v4 "#$(sha "'mine'")"
check_acl variable '#mine' 'OPENC3_REDIS_PASSWORD=mine-$DOMAIN' "" v4 "#$(sha mine-example)"
OPENC3_REDIS_PASSWORD=shell check_acl shell-env '#mine' "OPENC3_REDIS_PASSWORD=mine" "" v4 "#$(sha shell)"
check_acl quoted '#mine' 'OPENC3_REDIS_PASSWORD="my pass"' "" v4 "#$(sha "my pass")"
# An older upgrade already reset users.acl: upgrading again repairs it
check_acl repair "$DEFAULT" "OPENC3_REDIS_PASSWORD=mine" "" v4 "#$(sha mine)"
# ...even when nothing else is left to upgrade
git clone -q --branch v4 "$UPSTREAM" "$WORK/acl-again" 2> /dev/null
git -C "$WORK/acl-again" config url."file://$UPSTREAM".insteadOf "$CORE_URL"
echo "OPENC3_REDIS_PASSWORD=mine" > "$WORK/acl-again/.env.local"
again_out="$(cd "$WORK/acl-again" && ./scripts/linux/openc3_upgrade.sh v4 2>&1)" ||
  fail "acl-again: upgrade exited non-zero: $again_out"
grep -q "^user openc3 on #$(sha mine) " "$WORK/acl-again/$ACL" || fail "acl-again: password not repaired"
# Not in .env.local: ask
check_acl keep '#mine' "OTHER=1" yes v4 '#mine'
check_acl keep-plaintext '>mine' "" y v4 "#$(sha mine)"
check_acl reset '#mine' "" no v4 "$DEFAULT"
check_acl no-answer '#mine' "" "" v4 "$DEFAULT"
check_acl to-enterprise '#mine' "OPENC3_REDIS_PASSWORD=mine" yes enterprise-v4ent "#$(sha mine)"

# A line in .env.local that bash can't read is reported, not hidden
git clone -q --branch v3 "$UPSTREAM" "$WORK/acl-bad-env" 2> /dev/null
git -C "$WORK/acl-bad-env" config url."file://$UPSTREAM".insteadOf "$CORE_URL"
echo 'OPENC3_REDIS_PASSWORD="mine' > "$WORK/acl-bad-env/.env.local"
bad_env_out="$(cd "$WORK/acl-bad-env" && ./scripts/linux/openc3_upgrade.sh v4 2>&1 < /dev/null)" || true
[[ "$bad_env_out" == *".env.local: line"* ]] || fail "acl-bad-env: did not report the error: $bad_env_out"

# Without a working hash tool the upgrade stops before changing anything
git clone -q --branch v3 "$UPSTREAM" "$WORK/acl-no-hash" 2> /dev/null
git -C "$WORK/acl-no-hash" config url."file://$UPSTREAM".insteadOf "$CORE_URL"
mkdir "$WORK/bin"
printf '#!/bin/sh\nexit 1\n' > "$WORK/bin/shasum"
chmod +x "$WORK/bin/shasum"
if (cd "$WORK/acl-no-hash" && PATH="$WORK/bin:$PATH" ./scripts/linux/openc3_upgrade.sh v4 > /dev/null 2>&1); then
  fail "acl-no-hash: upgrade reported success"
fi
git -C "$WORK/acl-no-hash" diff --quiet HEAD || fail "acl-no-hash: changed files"

if [[ "$FAILED" -ne 0 ]]; then
  exit 1
fi
echo "openc3_upgrade.sh tests passed"
