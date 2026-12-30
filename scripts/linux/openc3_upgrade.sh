#!/bin/bash

set -e

if ! command -v git &> /dev/null
then
  echo "git not found!!!"
  exit 1
fi

# Determine if this is Core or Enterprise installation
REPO_ROOT="$(git rev-parse --show-toplevel)"
# Run from the project root so the diff, pathspecs and 'git apply' all agree
# on paths no matter which directory openc3.sh was started from.
cd "$REPO_ROOT"
if [[ -d "$REPO_ROOT/openc3-enterprise-traefik" ]]; then
  IS_ENTERPRISE=true
else
  IS_ENTERPRISE=false
fi

# Files the user owns. COSMOS never ships these, so the upgrade must never
# touch them. Without the exclude, a committed compose.override.yaml shows up
# in 'git diff -R <tag>' as a deletion (it doesn't exist in the tag) and would
# be removed. plugins/ holds the user's own plugins, and custom/ the Dockerfiles
# for images that extend COSMOS (docs/guides/container-extension.md).
EXCLUDE_PATHSPECS=(
  ':(exclude)plugins/'
  ':(exclude)compose.override.yaml'
  ':(exclude).env.local'
  ':(exclude)custom/'
)

usage() {
  echo "Usage: openc3.sh upgrade <tag> --preview" >&2
  echo "e.g. openc3.sh upgrade v6.4.1" >&2
  echo "The '--preview' flag will show the diff without applying changes." >&2
  if [[ "$IS_ENTERPRISE" == false ]]; then
    echo "" >&2
    echo "You can also upgrade to Enterprise versions of OpenC3 if you have access" >&2
    echo "e.g. openc3.sh upgrade enterprise-v6.4.1" >&2
    echo "NOTE: Upgrading to Enterprise preserves all your existing data" >&2
    echo "but is a one-way operation and cannot be undone." >&2
  fi
  exit 1
}

if [[ "$#" -eq 0 ]]; then
  usage $0
fi

# Check for help flag
if [[ "$1" == "--help" ]] || [[ "$1" == "-h" ]]; then
  usage $0
fi

if [[ "$IS_ENTERPRISE" == true ]] || echo "$1" | grep -qi "enterprise"; then
  UPGRADING_TO_ENTERPRISE=true
else
  UPGRADING_TO_ENTERPRISE=false
fi

# Strip a leading "enterprise-" from the tag argument if present
case "$1" in
  enterprise-*) tag="${1#enterprise-}" ;;
  *) tag="$1" ;;
esac

# Setup the 'cosmos' remote for core or enterprise. Keep a URL the user set
# (e.g. a mirror) unless it is the official URL of the other edition. Going
# from Core to Enterprise sets the Enterprise URL even then: the Core project's
# remote serves Core, which has the same tag names, so keeping it would apply
# Core files. An Enterprise mirror can take over the official URL with an
# 'insteadOf' rule. Move projects off the private GitHub enterprise repo that
# older versions of this script set, unless an 'insteadOf' rule sends that URL
# somewhere else, like a mirror. That check comes first: an older script going
# from Core to Enterprise sets that URL, fetches through the rule and then
# hands off to this one.
CORE_URL="https://github.com/OpenC3/cosmos-project.git"
ENTERPRISE_URL="https://repos.openc3.com/OpenC3/cosmos-enterprise-project.git"
OLD_ENTERPRISE_URL="https://github.com/OpenC3/cosmos-enterprise-project.git"
if [[ "$UPGRADING_TO_ENTERPRISE" == true ]]; then
  COSMOS_URL="$ENTERPRISE_URL"
  REMOTE_DESC="enterprise"
else
  COSMOS_URL="$CORE_URL"
  REMOTE_DESC="core"
fi
# The configured URL, before any 'insteadOf' rewrite ('git remote get-url' applies them)
CURRENT_URL="$(git config --get remote.cosmos.url || true)"
SET_REMOTE=false
if [[ -n "$CURRENT_URL" && "$CURRENT_URL" != "$COSMOS_URL" ]]; then
  if [[ "$CURRENT_URL" == "$OLD_ENTERPRISE_URL" ]]; then
    if [[ "$UPGRADING_TO_ENTERPRISE" == false ]]; then
      SET_REMOTE=true # The other edition
    else
      case "$(git remote get-url cosmos)" in
        "$OLD_ENTERPRISE_URL" | "$COSMOS_URL") SET_REMOTE=true ;;
        *) ;; # Rewritten to a mirror, keep it
      esac
    fi
  elif [[ "$IS_ENTERPRISE" == false && "$UPGRADING_TO_ENTERPRISE" == true ]]; then
    SET_REMOTE=true
  else
    case "$CURRENT_URL" in
      "$CORE_URL" | "$ENTERPRISE_URL") SET_REMOTE=true ;; # The other edition
      *) ;; # Custom URL, keep it
    esac
  fi
fi
if [[ -z "$CURRENT_URL" ]]; then
  echo "Adding 'cosmos' remote for the $REMOTE_DESC repository."
  git remote add cosmos "$COSMOS_URL"
elif [[ "$SET_REMOTE" == true ]]; then
  echo "Setting 'cosmos' remote to the $REMOTE_DESC repository."
  git remote set-url cosmos "$COSMOS_URL"
else
  echo "Using 'cosmos' remote: $CURRENT_URL"
fi

# OPENC3_UPGRADE_REEXEC is set when this script was started by an older
# version of itself (see below), which already fetched.
if [[ -z "$OPENC3_UPGRADE_REEXEC" ]]; then
  # Fetch the latest changes from the 'cosmos' remote
  echo "Fetching latest changes from 'cosmos' remote."
  git fetch cosmos
fi

# Check the tag is valid
if ! git tag | grep -q "^$tag$"; then
  echo "Error: '$tag' is not a valid git tag." >&2
  echo "Available tags:" >&2
  git tag | sort
  usage $0
fi

# Get the commit hash for the tag from the 'cosmos' remote. The fetch doesn't
# replace a local tag of the same name, like a Core tag when upgrading to
# Enterprise, so 'refs/tags/<tag>' could still be the Core release.
hash="$(git ls-remote cosmos refs/tags/$tag | awk '{print $1}')"
if [[ -z "$hash" ]]; then
  echo "Error: '$tag' was not found on the 'cosmos' remote." >&2
  exit 1
fi

# Run the upgrade logic from the version being installed rather than this
# (older) copy, so fixes to the upgrade itself - like new files to exclude -
# apply to the upgrade that delivers them. Only hand off to a script that
# knows about OPENC3_UPGRADE_REEXEC; an older tag's script would hand back.
if [[ -z "$OPENC3_UPGRADE_REEXEC" ]]; then
  new_script="$(git cat-file -p "$hash:scripts/linux/openc3_upgrade.sh" 2> /dev/null || true)"
  if [[ "$new_script" == *OPENC3_UPGRADE_REEXEC* ]]; then
    echo "Running the upgrade script from '$tag'."
    OPENC3_UPGRADE_REEXEC=1 exec bash -c "$new_script" "$0" "$@"
  fi
fi

# Warn if upgrading from core to enterprise (but not if just previewing)
if [[ "$IS_ENTERPRISE" == false ]] && [[ "$UPGRADING_TO_ENTERPRISE" == true ]] && [[ "$2" != "--preview" ]]; then
  echo "" >&2
  echo "WARNING: You are upgrading from OpenC3 Core to OpenC3 Enterprise." >&2
  echo "This is a ONE-WAY operation and CANNOT be undone." >&2
  echo "All your existing data will be preserved, but you will not be able" >&2
  echo "to downgrade back to the Core version." >&2
  echo "" >&2
  read -p "Are you sure you want to continue? (yes/no): " -r
  echo
  if [[ ! $REPLY =~ ^[Yy][Ee][Ss]$ ]]; then
    echo "Upgrade cancelled."
    exit 1
  fi
fi

# Run the release's project migrations, if it ships any, before its files
# replace the user's. They carry user settings forward when a release moves
# them (e.g. out of a file the upgrade is about to replace) and print anything
# the user must still do. With --preview they only report. A failure stops the
# upgrade before anything changes.
migrate_script="$(git cat-file -p "$hash:scripts/linux/openc3_upgrade_migrate.sh" 2> /dev/null || true)"
if [[ -n "$migrate_script" ]]; then
  bash -c "$migrate_script" openc3_upgrade_migrate.sh "$hash" "$2"
fi

# If the --preview flag is set, show the diff without applying changes
if [[ "$2" == "--preview" ]]; then
  git diff -R $hash -- . "${EXCLUDE_PATHSPECS[@]}"
  exit 0
fi

if [[ "$UPGRADING_TO_ENTERPRISE" == true ]]; then
  acl="openc3-enterprise-redis/users.acl"
else
  acl="openc3-redis/users.acl"
fi
old_acl="$(cat "$acl" 2> /dev/null || cat openc3-redis/users.acl 2> /dev/null || true)"

# Not 'openc3_util.sh hash', which treats a password like -h as an option
hash_password() {
  local password="$1" digest
  if command -v shasum &> /dev/null; then
    digest="$(printf '%s' "$password" | shasum -a 256)"
  else
    digest="$(printf '%s' "$password" | sha256sum)"
  fi
  digest="${digest%% *}"
  if [[ ! "$digest" =~ ^[0-9a-f]{64}$ ]]; then
    echo "Error: could not hash a password. Install shasum or sha256sum." >&2
    return 1
  fi
  printf '%s' "$digest"
}
# Find out before anything changes
hash_password test > /dev/null

# 'git apply' fails on an empty patch, e.g. when repeating an upgrade to repair
# users.acl
if ! git diff --quiet $hash -- . "${EXCLUDE_PATHSPECS[@]}"; then
  git diff -R $hash --binary -- . "${EXCLUDE_PATHSPECS[@]}" | git apply --whitespace=fix
fi

# The release's users.acl has the default Redis passwords. Put back the user's,
# or Redis rejects the ones in .env.local (WRONGPASS). openc3_upgrade.bat does
# the same.
sync_redis_password() {
  local user="$1" key="$2" password old new want=""
  new="$(sed -nE "s/^user $user on #([^ ]+).*/\1/p" "$acl")"
  # Must be the value the containers get, so read it like source_env_files in
  # openc3.sh: the shell environment wins, then the sourced .env.local
  password="${!key}"
  if [[ -z "$password" && -f .env.local ]]; then
    password="$(
      set +e
      # shellcheck source=/dev/null
      . ./.env > /dev/null 2>&1
      unset "$key"
      # shellcheck source=/dev/null
      . ./.env.local > /dev/null 2>&1
      printf '%s' "${!key}"
    )"
  fi
  old="$(printf '%s\n' "$old_acl" | tr -d '\r' | sed -nE "s/^user $user on ([#>][^ ]+).*/\1/p")"
  case "$old" in
    '>'*) old="$(hash_password "${old#>}")" ;;
    *) old="${old#\#}" ;;
  esac
  if [[ -n "$password" ]]; then
    want="$(hash_password "$password")"
  elif [[ -n "$old" && "$old" != "$new" ]]; then
    echo "$acl had your own password for Redis user '$user', but $key is not in .env.local."
    echo "Keep it only if you set $key another way or will add it to .env.local."
    read -p "Keep your password? No resets it to the default. (yes/no): " -r || echo
    if [[ $REPLY =~ ^[Yy]([Ee][Ss])?$ ]]; then
      want="$old"
    fi
  fi
  if [[ -n "$new" && -n "$want" && "$want" != "$new" ]]; then
    sed -E "s/^(user $user on )#[^ ]+/\1#$want/" "$acl" > "$acl.tmp"
    cat "$acl.tmp" > "$acl"
    rm "$acl.tmp"
    echo "Set your password for Redis user '$user' in $acl."
  fi
}
if [[ -f "$acl" ]]; then
  sync_redis_password openc3 OPENC3_REDIS_PASSWORD
  sync_redis_password scriptrunner OPENC3_SR_REDIS_PASSWORD
fi

echo "Applied changes from tag '$1'."
echo "We recommend committing these changes to your local repository."
echo "e.g. git commit -am 'Upgrade to $1'"
echo "You can now run 'openc3.sh run' to start the upgraded OpenC3 environment."
echo
