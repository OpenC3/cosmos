#!/bin/bash

set +e

# Cached container runtime detection
CONTAINER_CMD=""
CONTAINER_COMPOSE_CMD=""

# Detect the container runtime (docker or podman). Result is cached.
detect_container_runtime() {
  if [[ -n "$CONTAINER_CMD" ]]; then
    return 0
  fi
  if command -v docker &> /dev/null; then
    CONTAINER_CMD="docker"
  elif command -v podman &> /dev/null; then
    CONTAINER_CMD="podman"
  else
    echo "Neither docker nor podman found!" >&2
    exit 1
  fi
}

# Detect the compose command. Tries "<runtime> compose" first, then "docker-compose".
# Never falls back to "podman-compose" since COSMOS only supports docker-compose as the
# standalone compose tool, even when the container runtime is podman.
# Result is cached. Exports DOCKER_COMPOSE_COMMAND for backward compatibility with sub-scripts.
detect_compose_cmd() {
  if [[ -n "$CONTAINER_COMPOSE_CMD" ]]; then
    return 0
  fi
  detect_container_runtime
  if $CONTAINER_CMD compose version &> /dev/null; then
    CONTAINER_COMPOSE_CMD="$CONTAINER_CMD compose"
  elif command -v "docker-compose" &> /dev/null; then
    CONTAINER_COMPOSE_CMD="docker-compose"
  else
    echo "No compose command found! Install '$CONTAINER_CMD compose' or 'docker-compose'." >&2
    exit 1
  fi
  export DOCKER_COMPOSE_COMMAND="$CONTAINER_COMPOSE_CMD"
}

# Print a hint suggesting registry login when an image pull is denied.
# We intentionally do NOT login automatically: forcing a login would require
# credentials for public registries (e.g. docker.io) and break air-gapped builds.
suggest_registry_login() {
  source_env_files

  echo "" >&2
  echo "A container image pull was denied (403 / authentication required)." >&2
  echo "If the image lives in a private registry, login and retry the command:" >&2
  if [[ -n "$OPENC3_REGISTRY" ]]; then
    echo "  $CONTAINER_CMD login $OPENC3_REGISTRY" >&2
  fi
  if [[ "$OPENC3_ENTERPRISE" -eq 1 ]] && [[ -n "$OPENC3_ENTERPRISE_REGISTRY" ]]; then
    echo "  $CONTAINER_CMD login $OPENC3_ENTERPRISE_REGISTRY" >&2
  fi
  if [[ -z "$OPENC3_REGISTRY" ]]; then
    echo "  $CONTAINER_CMD login <registry>" >&2
  fi
}

# Run a container/compose command, streaming its output live. If the command
# fails with a registry authentication error (e.g. 403), suggest logging in.
run_with_registry_check() {
  local tmp status
  tmp="$(mktemp)"
  "$@" 2>&1 | tee "$tmp"
  status=${PIPESTATUS[0]}
  if [[ $status -ne 0 ]] && grep -qiE '403 Forbidden|pull access denied|requested access to the resource is denied|authentication required|unauthorized' "$tmp"; then
    suggest_registry_login
  fi
  rm -f "$tmp"
  return $status
}

# Source the env files into the shell environment, exporting every value.
# .env ships the upstream defaults (tracked); .env.local (if present) is
# sourced last so its values override .env. This mirrors the --env-file
# ordering in COMPOSE_FILE_ARGS below. Sourcing only .env would export its
# values as real shell variables, which outrank Compose's --env-file
# interpolation and silently discard .env.local overrides.
# See https://github.com/OpenC3/cosmos/issues/3710
#
# Variables already present in the shell environment win over both files, to
# match the documented precedence (shell env > .env.local > .env). Sourcing
# alone would clobber them, so their values are saved first and restored
# afterwards.
source_env_files() {
  local dir
  dir="$(dirname -- "$0")"
  local -a env_files=()
  local file key
  if [[ -f "$dir/${ENV_FILE:-.env}" ]]; then
    env_files+=("$dir/${ENV_FILE:-.env}")
  fi
  if [[ -f "$dir/.env.local" ]]; then
    env_files+=("$dir/.env.local")
  fi

  local -a preset=()
  for file in "${env_files[@]}"; do
    while IFS= read -r key; do
      if [[ -n "${!key+x}" ]]; then
        preset+=("$key=${!key}")
      fi
    done < <(sed -nE 's/^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)=.*/\2/p' "$file")
  done

  set -a
  for file in "${env_files[@]}"; do
    # Env files are selected at runtime and may be outside the repository.
    # shellcheck source=/dev/null
    . "$file"
  done
  for key in "${preset[@]}"; do
    export "${key?}"
  done
  set +a
}

# 'cli' and 'cliroot' mount only the current directory (at /openc3/local) into a
# throwaway (--rm) container, so a host path outside it doesn't exist there. The
# CLI can't read it, and anything it writes there (e.g. xtce_converter --output)
# is created inside the container and lost when it exits, with no error. Warn
# about every argument, or the value of an --opt=value / KEY=value argument,
# that resolves outside the current directory. Paths under /openc3 are container
# paths and are left alone.
warn_paths_outside_pwd() {
  local arg val path part physical_pwd
  local -a parts resolved
  # Everything is inside the current directory when it is the root
  if [[ "$PWD" == "/" ]]; then
    return 0
  fi
  physical_pwd="$(pwd -P)"
  for arg in "$@"; do
    val="${arg#*=}"
    case "$val" in
      /* ) path="$val" ;;
      ..|../*|*/..|*/../* ) path="$PWD/$val" ;;
      * ) continue ;;
    esac
    # Resolve '.' and '..' lexically: the path may not exist yet (an output directory)
    resolved=()
    IFS='/' read -r -a parts <<< "$path"
    for part in "${parts[@]}"; do
      case "$part" in
        ''|. ) ;;
        .. )
          if [[ ${#resolved[@]} -gt 0 ]]; then
            unset "resolved[$((${#resolved[@]} - 1))]"
          fi
          ;;
        * ) resolved+=("$part") ;;
      esac
    done
    path="/$(IFS='/'; echo "${resolved[*]}")"
    case "$path" in
      /openc3|/openc3/* ) continue ;;
      # Any other path is a host path, checked against the current directory below
      * ) ;;
    esac
    # Accept the physical path too, e.g. /private/tmp when $PWD is /tmp on macOS
    if [[ "$path" == "$PWD" || "$path" == "$PWD/"* || "$path" == "$physical_pwd" || "$path" == "$physical_pwd/"* ]]; then
      continue
    fi
    echo "WARNING: '$val' is outside the current directory ($PWD)." >&2
    echo "         Only the current directory is mounted into the container (at /openc3/local)," >&2
    echo "         so the CLI can't read that path, and anything it writes there is lost when" >&2
    echo "         the container exits. Run from a directory that contains it and use a" >&2
    echo "         relative path instead." >&2
  done
}

# Helper function to find script - checks PATH first, then falls back to script location
find_script() {
  local script_name="$1"
  if command -v "$script_name" &> /dev/null; then
    echo "$script_name"
  else
    echo "$(dirname -- "$0")/scripts/linux/$script_name"
  fi
}

# Initialize container runtime and compose detection
detect_container_runtime
detect_compose_cmd

# Compose file / env-file arguments used by every compose command below.
#
# Env files: .env ships the upstream defaults (tracked). .env.local (if
# present) is loaded last so its values override .env. .env.local is
# gitignored, so it is the place to put SECRET overrides (passwords, keys)
# that must NOT be checked in. Do NOT put secrets in compose.override.yaml -
# it is tracked. Compose interpolation precedence is:
#   shell env  >  last --env-file  >  earlier --env-file
# so a value in .env.local wins over the same value in .env. Once we pass
# --env-file explicitly, Compose stops auto-loading .env from the cwd, which
# is why .env must be listed explicitly here.
#
# Compose files: a user-provided compose.override.yaml (if present) is merged
# last so local (non-secret) customizations layer on top of compose.yaml
# without editing it. COSMOS ships only compose.override.example.yaml, which
# is not loaded, so upgrades never touch the user's file. See:
# https://github.com/OpenC3/cosmos/issues/3024
# https://docs.docker.com/compose/how-tos/multiple-compose-files/merge/
COMPOSE_ENV_FILE_ARGS=(--env-file "$(dirname -- "$0")/${ENV_FILE:-.env}")
if [[ -f "$(dirname -- "$0")/.env.local" ]]; then
  COMPOSE_ENV_FILE_ARGS+=(--env-file "$(dirname -- "$0")/.env.local")
fi
COMPOSE_FILE_ARGS=("${COMPOSE_ENV_FILE_ARGS[@]}" -f "$(dirname -- "$0")/compose.yaml")
if [[ -f "$(dirname -- "$0")/compose.override.yaml" ]]; then
  COMPOSE_FILE_ARGS+=(-f "$(dirname -- "$0")/compose.override.yaml")
fi

# cacert.pem is replaced by upgrades, so users put private CAs in
# cacert.local.pem. compose.yaml mounts one file, so join the two. Running
# containers have the bundle mounted: write it in place, only on a change, and
# never from a failed read. Keep an existing bundle current without
# cacert.local.pem too: .env.local may select it, with a CA the user removed.
CACERT_DIR="$(dirname -- "$0")"
CACERT_BUNDLE="$CACERT_DIR/cacert.pem.bundle"
CACERT_LOCAL=""
if [[ -f "$CACERT_DIR/cacert.local.pem" ]]; then
  CACERT_LOCAL="$CACERT_DIR/cacert.local.pem"
elif [[ -f "$CACERT_BUNDLE" ]]; then
  CACERT_LOCAL=/dev/null
fi
if [[ -f "$CACERT_DIR/cacert.pem" && -n "$CACERT_LOCAL" ]]; then
  CACERT_TMP="$(mktemp)"
  { cat "$CACERT_DIR/cacert.pem" && echo && cat "$CACERT_LOCAL"; } > "$CACERT_TMP" &&
    { cmp -s "$CACERT_TMP" "$CACERT_BUNDLE" ||
      { cat "$CACERT_TMP" > "$CACERT_BUNDLE" && chmod a+r "$CACERT_BUNDLE"; }; } ||
    echo "WARNING: Could not update $CACERT_BUNDLE, so TLS connections may fail. Check its permissions and the disk space, then run this again." >&2
  rm -f "$CACERT_TMP"
  # The env files aren't loaded yet, and an export here would override them
  if [[ -f "$CACERT_BUNDLE" && "$CACERT_LOCAL" != /dev/null && -z "$OPENC3_CACERT_FILE" ]] &&
    ! grep -qsE '^[[:space:]]*(export[[:space:]]+)?OPENC3_CACERT_FILE=.' "$CACERT_DIR/${ENV_FILE:-.env}" "$CACERT_DIR/.env.local"; then
    export OPENC3_CACERT_FILE="./cacert.pem.bundle"
  fi
fi

$CONTAINER_CMD info | grep -e "rootless$" -e "rootless: true"
if [[ "$?" -ne 0 ]]; then
  export OPENC3_ROOTFUL=1
  OPENC3_USER_ID=$(id -u)
  OPENC3_GROUP_ID=$(id -g)
  export OPENC3_USER_ID OPENC3_GROUP_ID
else
  export OPENC3_ROOTLESS=1
  export OPENC3_USER_ID=0
  export OPENC3_GROUP_ID=0
fi

# Detect if this is a development (build) environment or runtime environment
# by checking for compose-build.yaml
if [[ -f "$(dirname -- "$0")/compose-build.yaml" ]]; then
  export OPENC3_DEVEL=1
else
  export OPENC3_DEVEL=0
fi

# Detect if this is enterprise by checking for enterprise-specific services
if [[ -f "$(dirname -- "$0")/compose-build.yaml" ]] && grep -q "openc3-enterprise-gem" "$(dirname -- "$0")/compose-build.yaml" 2>/dev/null; then
  export OPENC3_ENTERPRISE=1
elif [[ -f "$(dirname -- "$0")/compose.yaml" ]] && grep -q "openc3-metrics" "$(dirname -- "$0")/compose.yaml" 2>/dev/null; then
  export OPENC3_ENTERPRISE=1
else
  export OPENC3_ENTERPRISE=0
fi

# Set display name based on enterprise flag
if [[ "$OPENC3_ENTERPRISE" -eq 1 ]]; then
  export COSMOS_NAME="COSMOS Enterprise"
else
  export COSMOS_NAME="COSMOS Core"
fi

set -e

usage() {
  if [[ "$OPENC3_DEVEL" -eq 1 ]] && [[ "$OPENC3_ENTERPRISE" -eq 1 ]]; then
    cat >&2 << EOF
OpenC3 $COSMOS_NAME - Command and Control System (Enterprise Development Installation)
Usage: $1 COMMAND [OPTIONS]

DESCRIPTION:
  $COSMOS_NAME is a command and control system for embedded systems. This script
  provides a convenient interface for building, running, testing, and managing
  $COSMOS_NAME in Docker containers.

  This is an ENTERPRISE DEVELOPMENT installation with source code and build capabilities.

COMMON COMMANDS:
EOF
  elif [[ "$OPENC3_DEVEL" -eq 1 ]]; then
    cat >&2 << EOF
OpenC3 $COSMOS_NAME - Command and Control System (Development Installation)
Usage: $1 COMMAND [OPTIONS]

DESCRIPTION:
  $COSMOS_NAME is a command and control system for embedded systems. This script
  provides a convenient interface for building, running, testing, and managing
  $COSMOS_NAME in Docker containers.

  This is a DEVELOPMENT installation with source code and build capabilities.

COMMON COMMANDS:
EOF
  elif [[ "$OPENC3_ENTERPRISE" -eq 1 ]]; then
    cat >&2 << EOF
OpenC3 $COSMOS_NAME - Command and Control System (Enterprise Runtime-Only Installation)
Usage: $1 COMMAND [OPTIONS]

DESCRIPTION:
  $COSMOS_NAME is a command and control system for embedded systems. This script
  provides a convenient interface for running, testing, and managing
  $COSMOS_NAME in Docker containers.

  This is an ENTERPRISE RUNTIME-ONLY installation using pre-built images.

COMMON COMMANDS:
EOF
  else
    cat >&2 << EOF
OpenC3 $COSMOS_NAME - Command and Control System (Runtime-Only Installation)
Usage: $1 COMMAND [OPTIONS]

DESCRIPTION:
  $COSMOS_NAME is a command and control system for embedded systems. This script
  provides a convenient interface for running, testing, and managing
  $COSMOS_NAME in Docker containers.

  This is a RUNTIME-ONLY installation using pre-built images.

COMMON COMMANDS:
EOF
  fi
  if [[ "$OPENC3_DEVEL" -eq 1 ]]; then
    cat >&2 << EOF
  start                 Build and run $COSMOS_NAME (equivalent to: build + run)
                        This is the typical command to get $COSMOS_NAME running.

EOF
  else
    cat >&2 << EOF
  run                   Start $COSMOS_NAME containers
                        Access at: http://localhost:2900

EOF
  fi
  cat >&2 << EOF
  stop                  Stop all running $COSMOS_NAME containers gracefully
                        Allows containers to shutdown cleanly.

  cli [COMMAND]         Run $COSMOS_NAME CLI commands in a container
                        Use 'cli help' for available commands
                        Use 'cli --help' for Docker wrapper info
                        Examples:
                          $1 cli generate plugin MyPlugin
                          $1 cli validate myplugin.gem

  cliroot [COMMAND]     Run $COSMOS_NAME CLI commands as root user
                        Same as 'cli' but with root privileges

EOF
  if [[ "$OPENC3_DEVEL" -eq 1 ]]; then
    cat >&2 << EOF
DEVELOPMENT COMMANDS:
  build                 Build all $COSMOS_NAME Docker containers from source
                        Required before first run or after code changes.

  run                   Start $COSMOS_NAME containers in detached mode
                        Access at: http://localhost:2900

EOF
  fi
  cat >&2 << EOF
  test [COMMAND]        Run test suites (rspec, playwright, hash)
                        Use '$1 test' to see available test commands.

  util [COMMAND]        Utility commands (encode, hash, save, load, etc.)
                        Use '$1 util' to see available utilities.

EOF
  if [[ "$OPENC3_DEVEL" -eq 0 ]]; then
    cat >&2 << EOF
  upgrade               Upgrade $COSMOS_NAME to latest version
                        Downloads and installs latest release.

EOF
  fi
  cat >&2 << EOF
STATUS:
  list                  List $COSMOS_NAME Docker images for this installation
                        Only shows images belonging to the current installation.

  status                Show container status for this $COSMOS_NAME installation

CLEANUP:
  destroy [OPTIONS]     Remove $COSMOS_NAME Docker images (keeps other images)
                        Only removes images for the current installation
                        (Core or Enterprise). Does not affect the other.
                        Options:
                          force  - Skip confirmation prompt

  cleanup [OPTIONS]     Remove Docker volumes and data
                        WARNING: This deletes all $COSMOS_NAME data!
                        Options:
                          local  - Also remove local plugin files
                          force  - Skip confirmation prompt

EOF
  if [[ "$OPENC3_DEVEL" -eq 1 ]]; then
    cat >&2 << EOF
REDHAT:
  start-ubi             Build and run with Red Hat UBI images
  build-ubi             Build containers using UBI base images
  run-ubi               Run containers with UBI images
                        For air-gapped or government environments.

EOF
  fi
  cat >&2 << EOF
GETTING STARTED:
  1. First time setup:     $1 start
  2. Access COSMOS:        http://localhost:2900
  3. Stop when done:       $1 stop
  4. Remove everything:    $1 cleanup

MORE INFORMATION:
  Run '$1 COMMAND --help' for detailed help on any command.
  Documentation: https://docs.openc3.com

OPTIONS:
  -h, --help            Show this help message

EOF
  exit 1
}

if [[ "$#" -eq 0 ]]; then
  usage $0
fi

# Check for help flag
if [[ "$1" == "--help" ]] || [[ "$1" == "-h" ]]; then
  usage $0
fi

check_root() {
  if [[ "$(id -u)" -eq 0 ]]; then
    echo "WARNING: $COSMOS_NAME should not be run as the root user, as permissions for Local Mode will be affected. Do not use sudo when running $COSMOS_NAME. See more: https://docs.openc3.com/docs/guides/local-mode"
  fi
}

# Apply the host kernel settings COSMOS needs (vm.max_map_count for the tsdb,
# transparent huge pages off for redis) before starting the containers, so users
# do not have to remember a separate "util hostsetup" step.
#
# Skipped entirely when the host is already tuned, so the common case costs one
# unprivileged read and never launches a privileged container. Tuning requires
# --privileged --pid=host, which is not available everywhere (rootless docker,
# locked down CI, some remote contexts), so a failure only warns: COSMOS runs
# fine without it until a database grows past the default map count.
#
# Set OPENC3_HOSTSETUP_ON_RUN=0 in .env to opt out and manage the host yourself.
# Pass an image suffix (e.g. -ubi) to use that operator image variant.
run_hostsetup() {
  local suffix="${1:-}"
  if [[ "${OPENC3_HOSTSETUP_ON_RUN:-1}" != "1" ]]; then
    return 0
  fi
  if [[ -z "$OPENC3_MAX_MAP_COUNT" ]]; then
    echo "WARNING: OPENC3_MAX_MAP_COUNT is not set, skipping host setup. Define it in .env." >&2
    return 0
  fi

  local repo namespace tag image
  if [[ "$OPENC3_ENTERPRISE" -eq 1 ]]; then
    repo="${OPENC3_ENTERPRISE_REGISTRY:-repos.openc3.com}"
    namespace="${OPENC3_ENTERPRISE_NAMESPACE:-openc3}"
    tag="${OPENC3_ENTERPRISE_TAG:-latest}"
    image="$repo/$namespace/openc3-enterprise-operator$suffix:$tag"
  else
    repo="${OPENC3_REGISTRY:-docker.io}"
    namespace="${OPENC3_NAMESPACE:-openc3inc}"
    tag="${OPENC3_TAG:-latest}"
    image="$repo/$namespace/openc3-operator$suffix:$tag"
  fi

  # Unprivileged probe. vm.max_map_count (mmc) and transparent huge pages (thp)
  # are not namespaced, so any container reads the host's (or the Docker VM's) values.
  local probe mmc thp
  probe="$($CONTAINER_CMD run --rm --entrypoint='' "$image" sh -c 'cat /proc/sys/vm/max_map_count || exit 1; cat /sys/kernel/mm/transparent_hugepage/enabled 2>/dev/null || :' 2>/dev/null)" || return 0
  { IFS= read -r mmc; IFS= read -r thp || :; } <<<"$probe"  # thp stays empty if unreadable
  if [[ "$mmc" =~ ^[0-9]+$ ]] && [[ "$mmc" -ge "$OPENC3_MAX_MAP_COUNT" ]] && [[ "$thp" == *"[never]"* ]]; then
    return 0
  fi

  echo "Configuring host kernel settings (vm.max_map_count=$OPENC3_MAX_MAP_COUNT, transparent huge pages off)..."
  if ! "$(find_script openc3_util.sh)" hostsetup "$repo" "$namespace" "$tag" $suffix; then
    echo "WARNING: host setup failed, continuing without it. $COSMOS_NAME will still start," >&2
    echo "but the tsdb (QuestDB) may fail to open tables once its database grows past" >&2
    echo "vm.max_map_count=$mmc. Run '$0 util hostsetup $repo $namespace $tag $suffix' as a user" >&2
    echo "who can start privileged containers, or set OPENC3_HOSTSETUP_ON_RUN=0 in .env to" >&2
    echo "silence this and manage the host yourself." >&2
  fi
}

# Resolve OPENC3_TAG, reading from the env files if not already set.
# .env.local is checked first so its override wins over the .env default.
resolve_openc3_tag() {
  if [[ -n "$OPENC3_TAG" ]]; then
    return
  fi
  local dir
  dir="$(dirname -- "$0")"
  local env_file
  for env_file in "$dir/.env.local" "$dir/${ENV_FILE:-.env}"; do
    if [[ -f "$env_file" ]]; then
      OPENC3_TAG=$(grep -E '^OPENC3_TAG=' "$env_file" 2>/dev/null | head -1 | cut -d= -f2)
      if [[ -n "$OPENC3_TAG" ]]; then
        break
      fi
    fi
  done
  OPENC3_TAG="${OPENC3_TAG:-latest}"
}

# Build all core images from the sibling cosmos repo when OPENC3_TAG is "latest".
# This ensures enterprise developers get up-to-date core images without building
# the core repo separately.  When the core repo is not found, we fall back to
# whatever images are already tagged locally (e.g. pulled from a registry).
# Usage: build_core_images [BUILD_FLAGS...]
build_core_images() {
  resolve_openc3_tag
  if [[ "$OPENC3_TAG" != "latest" ]]; then
    return
  fi
  local core_dir
  core_dir="$(dirname -- "$0")/../cosmos"
  if [[ -f "$core_dir/compose-build.yaml" ]]; then
    echo "Building core images from $core_dir ..."
    # compose depends_on does not order builds, so build the base images
    # first or the remaining images may build FROM a stale openc3-base
    local image
    for image in openc3-ruby openc3-base openc3-node; do
      ${DOCKER_COMPOSE_COMMAND} --project-directory "$core_dir" \
        -f "$core_dir/compose.yaml" -f "$core_dir/compose-build.yaml" \
        build "$@" "$image" || return 1
    done
    ${DOCKER_COMPOSE_COMMAND} --project-directory "$core_dir" \
      -f "$core_dir/compose.yaml" -f "$core_dir/compose-build.yaml" \
      build "$@"
  else
    echo "Warning: Core repo not found at $core_dir — using existing latest tagged images"
  fi
}

case $1 in
  cli )
    if [[ "$2" == "--wrapper-help" ]] || [[ "$2" == "--help" ]] || [[ "$2" == "-h" ]]; then
      echo "Usage: $0 cli [COMMAND] [OPTIONS]"
      echo ""
      echo "Run $COSMOS_NAME CLI commands inside a Docker container as the default user."
      echo ""
      echo "What this wrapper does:"
      echo "  - Starts a temporary Docker container (removed after use)"
      echo "  - Mounts your current directory as /openc3/local inside the container"
      echo "  - Runs the Ruby CLI tool (/openc3/bin/openc3cli) with your arguments"
      echo "  - Uses interactive terminal mode (-it) for commands that need input"
      echo ""
      echo "Prerequisites:"
      echo "  - Containers must be built first: $0 build"
      echo "  - .env file must exist in the $COSMOS_NAME directory"
      echo ""
      echo "Common commands:"
      echo "  $0 cli help                           Show CLI command help"
      echo "  $0 cli validate plugin.gem            Validate a plugin"
      echo "  $0 cli load plugin.gem                Load a plugin"
      echo "  $0 cli generate plugin MyPlugin --ruby"
      echo "                                        Generate a new plugin"
      echo ""
      echo "For detailed CLI command help, run: $0 cli help"
      echo ""
      echo "Note: Use 'cliroot' instead of 'cli' to run as root user."
      echo ""
      echo "Environment variables:"
      echo "  ENV_FILE          Path to environment file (default: .env)"
      echo ""
      echo "Options:"
      echo "  -h, --help        Show this help message"
      echo "  --wrapper-help    (same as --help)"
      exit 0
    fi
    # Source the environment files (.env then .env.local) to setup
    # environment variables. Use ENV_FILE if set, otherwise default to .env
    source_env_files
    # Start (and remove when done --rm) the cmd-tlm-api container with the current working directory
    # mapped as volume (-v) /openc3/local and container working directory (-w) also set to /openc3/local.
    # This allows tools running in the container to have a consistent path to the current working directory.
    # Run the command "ruby /openc3/bin/openc3cli" with all parameters starting at 2 since the first is 'openc3'
    # Shift off the first argument (script name) to get CLI args
    shift
    warn_paths_outside_pwd "$@"
    # Most subcommands run in the cmd-tlm-api container, but a few only make
    # sense with the init container's environment. initsettings reads
    # OPENC3_SETTING_* variables, which are set on openc3-cosmos-init - running
    # it anywhere else reports "nothing to seed" no matter how it is configured.
    CLI_SERVICE=openc3-cosmos-cmd-tlm-api
    case "$1" in
      initsettings ) CLI_SERVICE=openc3-cosmos-init ;;
      # Every other subcommand (including an empty or unrecognized one, which
      # openc3cli itself reports on) runs in the cmd-tlm-api container
      * ) CLI_SERVICE=openc3-cosmos-cmd-tlm-api ;;
    esac
    if [[ "$OPENC3_ENTERPRISE" -eq 1 ]]; then
      ${CONTAINER_COMPOSE_CMD} "${COMPOSE_FILE_ARGS[@]}" run -it --rm -v "$PWD:/openc3/local:z" -w /openc3/local -e OPENC3_API_USER=$OPENC3_API_USER -e OPENC3_API_PASSWORD=$OPENC3_API_PASSWORD --no-deps $CLI_SERVICE ruby /openc3/bin/openc3cli "$@"
    else
      ${CONTAINER_COMPOSE_CMD} "${COMPOSE_FILE_ARGS[@]}" run -it --rm -v "$PWD:/openc3/local:z" -w /openc3/local -e OPENC3_API_PASSWORD=$OPENC3_API_PASSWORD --no-deps $CLI_SERVICE ruby /openc3/bin/openc3cli "$@"
    fi
    ;;
  cliroot )
    if [[ "$2" == "--wrapper-help" ]] || [[ "$2" == "--help" ]] || [[ "$2" == "-h" ]]; then
      echo "Usage: $0 cliroot [COMMAND] [OPTIONS]"
      echo ""
      echo "Run $COSMOS_NAME CLI commands inside a Docker container as root user."
      echo ""
      echo "This is the same as 'cli' but runs as root instead of the default user."
      echo "Use this when you need elevated privileges inside the container."
      echo ""
      echo "What this wrapper does:"
      echo "  - Starts a temporary Docker container (removed after use)"
      echo "  - Mounts your current directory as /openc3/local inside the container"
      echo "  - Runs the Ruby CLI tool (/openc3/bin/openc3cli) with your arguments"
      echo "  - Uses interactive terminal mode (-it) for commands that need input"
      echo "  - Runs as root user (--user=root)"
      echo ""
      echo "Prerequisites:"
      echo "  - Containers must be built first: $0 build"
      echo "  - .env file must exist in the $COSMOS_NAME directory"
      echo ""
      echo "Common commands:"
      echo "  $0 cliroot help                       Show CLI command help"
      echo "  $0 cliroot validate plugin.gem        Validate a plugin"
      echo "  $0 cliroot load plugin.gem            Load a plugin"
      echo ""
      echo "For detailed CLI command help, run: $0 cliroot help"
      echo ""
      echo "Environment variables:"
      echo "  ENV_FILE          Path to environment file (default: .env)"
      echo ""
      echo "Options:"
      echo "  -h, --help        Show this help message"
      echo "  --wrapper-help    (same as --help)"
      exit 0
    fi
    # Source the environment files (.env then .env.local) to setup
    # environment variables. Use ENV_FILE if set, otherwise default to .env
    source_env_files
    # Same as cli but run as root user
    # Note: The service name is always openc3-cosmos-cmd-tlm-api; compose.yaml pulls the correct image
    # (enterprise or non-enterprise) based on environment variables.
    # Shift off the first argument (script name) to get CLI args
    shift
    warn_paths_outside_pwd "$@"
    if [[ "$OPENC3_ENTERPRISE" -eq 1 ]]; then
      ${CONTAINER_COMPOSE_CMD} "${COMPOSE_FILE_ARGS[@]}" run -it --rm --user=root -v "$PWD:/openc3/local:z" -w /openc3/local -e OPENC3_API_USER=$OPENC3_API_USER -e OPENC3_API_PASSWORD=$OPENC3_API_PASSWORD --no-deps openc3-cosmos-cmd-tlm-api ruby /openc3/bin/openc3cli "$@"
    else
      ${CONTAINER_COMPOSE_CMD} "${COMPOSE_FILE_ARGS[@]}" run -it --rm --user=root -v "$PWD:/openc3/local:z" -w /openc3/local -e OPENC3_API_PASSWORD=$OPENC3_API_PASSWORD --no-deps openc3-cosmos-cmd-tlm-api ruby /openc3/bin/openc3cli "$@"
    fi
    ;;
  start )
    if [[ "$2" == "--help" ]] || [[ "$2" == "-h" ]]; then
      if [[ "$OPENC3_DEVEL" -eq 1 ]]; then
        echo "Usage: $0 start [BUILD_FLAGS...]"
        echo ""
        echo "Build and run $COSMOS_NAME containers."
        echo ""
        echo "This command:"
        echo "  1. Builds all $COSMOS_NAME containers (equivalent to 'openc3.sh build')"
        echo "  2. Starts all containers (equivalent to 'openc3.sh run')"
        echo ""
        echo "Starting also applies the host kernel settings $COSMOS_NAME needs"
        echo "(vm.max_map_count, transparent huge pages) when the host lacks them."
        echo "Set OPENC3_HOSTSETUP_ON_RUN=0 in .env to opt out."
        echo ""
        echo "Options:"
        echo "  -h, --help       Show this help message"
        echo "  BUILD_FLAGS      Additional flags to pass to docker compose build"
        echo "                   (e.g., --no-cache, --pull)"
      else
        echo "Usage: $0 start"
        echo ""
        echo "Start $COSMOS_NAME containers."
        echo ""
        echo "This is an alias for 'run' command in runtime-only installations."
        echo ""
        echo "Options:"
        echo "  -h, --help    Show this help message"
      fi
      exit 0
    fi
    if [[ "$OPENC3_DEVEL" -eq 1 ]]; then
      "$0" build "${@:2}"
      "$0" run
    else
      "$0" run
    fi
    ;;
  start-ubi )
    if [[ "$2" == "--help" ]] || [[ "$2" == "-h" ]]; then
      if [[ "$OPENC3_DEVEL" -eq 1 ]]; then
        echo "Usage: $0 start-ubi [BUILD_FLAGS...]"
        echo ""
        echo "Build and run $COSMOS_NAME UBI containers."
        echo ""
        echo "This command:"
        echo "  1. Builds all $COSMOS_NAME UBI containers (equivalent to 'openc3.sh build-ubi')"
        echo "  2. Starts all UBI containers (equivalent to 'openc3.sh run-ubi')"
        echo ""
        echo "Options:"
        echo "  -h, --help       Show this help message"
        echo "  BUILD_FLAGS      Additional flags to pass to docker compose build"
        echo "                   (e.g., --no-cache, --pull)"
      else
        echo "Usage: $0 start-ubi"
        echo ""
        echo "Run all $COSMOS_NAME UBI containers in detached mode."
        echo ""
        echo "This is an alias for 'run-ubi' command."
        echo ""
        echo "Options:"
        echo "  -h, --help    Show this help message"
      fi
      exit 0
    fi
    if [[ "$OPENC3_DEVEL" -eq 1 ]]; then
      "$0" build-ubi "${@:2}"
      "$0" run-ubi
    else
      "$0" run-ubi
    fi
    ;;
  stop )
    if [[ "$2" == "--help" ]] || [[ "$2" == "-h" ]]; then
      echo "Usage: $0 stop"
      echo ""
      echo "Stop all $COSMOS_NAME containers gracefully."
      echo ""
      if [[ "$OPENC3_ENTERPRISE" -eq 1 ]]; then
        echo "This command:"
        echo "  1. Stops operator, script-runner-api, cmd-tlm-api, and metrics containers"
        echo "  2. Waits 5 seconds"
        echo "  3. Runs docker compose down with 30 second timeout"
      else
        echo "This command:"
        echo "  1. Stops operator, script-runner-api, and cmd-tlm-api containers"
        echo "  2. Waits 5 seconds"
        echo "  3. Runs docker compose down with 30 second timeout"
      fi
      echo ""
      echo "Options:"
      echo "  -h, --help    Show this help message"
      exit 0
    fi
    ${CONTAINER_COMPOSE_CMD} "${COMPOSE_FILE_ARGS[@]}" stop openc3-operator
    ${CONTAINER_COMPOSE_CMD} "${COMPOSE_FILE_ARGS[@]}" stop openc3-cosmos-script-runner-api
    ${CONTAINER_COMPOSE_CMD} "${COMPOSE_FILE_ARGS[@]}" stop openc3-cosmos-cmd-tlm-api
    if [[ "$OPENC3_ENTERPRISE" -eq 1 ]]; then
      ${CONTAINER_COMPOSE_CMD} "${COMPOSE_FILE_ARGS[@]}" stop openc3-metrics
    fi
    sleep 5
    ${CONTAINER_COMPOSE_CMD} "${COMPOSE_FILE_ARGS[@]}" down -t 30
    ;;
  cleanup )
    if [[ "$2" == "--help" ]] || [[ "$2" == "-h" ]]; then
      echo "Usage: $0 cleanup [local] [force]"
      echo ""
      echo "Remove all $COSMOS_NAME docker volumes and data."
      echo ""
      echo "WARNING: This is a destructive operation that removes ALL $COSMOS_NAME data!"
      echo ""
      echo "Arguments:"
      echo "  local    Also remove local plugin files in plugins/DEFAULT/"
      echo "  force    Skip confirmation prompt"
      echo ""
      echo "Examples:"
      echo "  $0 cleanup              # Remove volumes (with confirmation)"
      echo "  $0 cleanup force        # Remove volumes (no confirmation)"
      echo "  $0 cleanup local        # Remove volumes and local plugins"
      echo "  $0 cleanup local force  # Remove volumes and local plugins (no confirmation)"
      echo ""
      echo "Options:"
      echo "  -h, --help    Show this help message"
      exit 0
    fi
    # They can specify 'cleanup force' or 'cleanup local force'
    if [[ "$2" == "force" ]] || [[ "$3" == "force" ]]
    then
      ${CONTAINER_COMPOSE_CMD} "${COMPOSE_FILE_ARGS[@]}" down -t 30 -v
    else
      echo "Are you sure? Cleanup removes ALL docker volumes and all $COSMOS_NAME data! (1-Yes / 2-No)"
      select yn in "Yes" "No"; do
        case $yn in
          Yes ) ${CONTAINER_COMPOSE_CMD} "${COMPOSE_FILE_ARGS[@]}" down -t 30 -v; break;;
          No ) exit;;
          * ) echo "Please select 1 for Yes or 2 for No.";;
        esac
      done
    fi
    if [[ "$2" == "local" ]]
    then
      (
        cd "$(dirname -- "$0")/plugins/DEFAULT" || exit 1
        for entry in *; do
          [[ "$entry" == "README.md" ]] && continue
          [[ -e "$entry" || -L "$entry" ]] || continue
          rm -r -- "$entry"
        done
      )
    fi
    ;;
  list )
    if [[ "$2" == "--help" ]] || [[ "$2" == "-h" ]]; then
      echo "Usage: $0 list"
      echo ""
      echo "List $COSMOS_NAME Docker images for this installation."
      echo ""
      echo "Only shows images belonging to the current installation"
      echo "(Core or Enterprise). Does not show images from other installations."
      echo ""
      echo "Options:"
      echo "  -h, --help    Show this help message"
      exit 0
    fi
    # Build the list of compose files to query
    COMPOSE_FILES="-f $(dirname -- "$0")/compose.yaml"
    if [[ "$OPENC3_DEVEL" -eq 1 ]] && [[ -f "$(dirname -- "$0")/compose-build.yaml" ]]; then
      COMPOSE_FILES="$COMPOSE_FILES -f $(dirname -- "$0")/compose-build.yaml"
    fi
    # Get the list of image repositories defined in the compose configuration
    # Strip the docker.io/ prefix that compose adds (docker CLI doesn't recognize it)
    # and strip the :tag suffix so we match all tags for each repository
    REPOS=$(${DOCKER_COMPOSE_COMMAND} "${COMPOSE_ENV_FILE_ARGS[@]}" $COMPOSE_FILES config --images 2>/dev/null | sed 's|^docker\.io/||; s|:.*||' | sort -u)
    if [[ -z "$REPOS" ]]; then
      echo "No $COSMOS_NAME images found in compose configuration."
      exit 0
    fi
    # Build filter args for each repository that has at least one local image
    FILTER_ARGS=""
    for repo in $REPOS; do
      if $CONTAINER_CMD images -q "$repo" 2>/dev/null | grep -q .; then
        FILTER_ARGS="$FILTER_ARGS --filter reference=$repo"
      fi
    done
    if [[ -z "$FILTER_ARGS" ]]; then
      echo "No $COSMOS_NAME images found locally."
      exit 0
    fi
    $CONTAINER_CMD images --format "table {{.Repository}}\t{{.Tag}}\t{{.ID}}\t{{.CreatedSince}}\t{{.Size}}" $FILTER_ARGS
    ;;
  status )
    if [[ "$2" == "--help" ]] || [[ "$2" == "-h" ]]; then
      echo "Usage: $0 status"
      echo ""
      echo "Show container status for this $COSMOS_NAME installation."
      echo ""
      echo "Displays the current state of all containers defined in the"
      echo "compose configuration (running, stopped, etc.)."
      echo ""
      echo "Options:"
      echo "  -h, --help    Show this help message"
      exit 0
    fi
    ${DOCKER_COMPOSE_COMMAND} "${COMPOSE_FILE_ARGS[@]}" ps
    ;;
  destroy )
    if [[ "$2" == "--help" ]] || [[ "$2" == "-h" ]]; then
      echo "Usage: $0 destroy [force]"
      echo ""
      echo "Remove all $COSMOS_NAME Docker images."
      echo ""
      echo "This removes only images belonging to the current $COSMOS_NAME installation."
      echo "If you are running Enterprise, only Enterprise images are removed."
      echo "If you are running Core, only Core images are removed."
      echo "This allows you to switch between Core and Enterprise without rebuilding."
      echo ""
      echo "After removing images, dangling images are pruned automatically."
      echo ""
      echo "Arguments:"
      echo "  force    Skip confirmation prompt"
      echo ""
      echo "Examples:"
      echo "  $0 destroy              # Remove images (with confirmation)"
      echo "  $0 destroy force        # Remove images (no confirmation)"
      echo ""
      echo "Options:"
      echo "  -h, --help    Show this help message"
      exit 0
    fi
    # Build the list of compose files to query
    COMPOSE_FILES="-f $(dirname -- "$0")/compose.yaml"
    if [[ "$OPENC3_DEVEL" -eq 1 ]] && [[ -f "$(dirname -- "$0")/compose-build.yaml" ]]; then
      COMPOSE_FILES="$COMPOSE_FILES -f $(dirname -- "$0")/compose-build.yaml"
    fi
    # Get the list of images defined in the compose configuration
    # Strip the docker.io/ prefix that compose adds, since docker CLI doesn't recognize it
    IMAGES=$(${DOCKER_COMPOSE_COMMAND} "${COMPOSE_ENV_FILE_ARGS[@]}" $COMPOSE_FILES config --images 2>/dev/null | sed 's|^docker\.io/||' | sort -u)
    if [[ -z "$IMAGES" ]]; then
      echo "No $COSMOS_NAME images found in compose configuration."
      exit 0
    fi
    # Filter to only images that actually exist locally
    EXISTING_IMAGES=""
    for img in $IMAGES; do
      if $CONTAINER_CMD image inspect "$img" &>/dev/null; then
        EXISTING_IMAGES="$EXISTING_IMAGES $img"
      fi
    done
    EXISTING_IMAGES=$(echo "$EXISTING_IMAGES" | xargs)
    if [[ -z "$EXISTING_IMAGES" ]]; then
      echo "No $COSMOS_NAME images found locally. Nothing to remove."
      exit 0
    fi
    echo "The following $COSMOS_NAME images will be removed:"
    echo ""
    for img in $EXISTING_IMAGES; do
      echo "  $img"
    done
    echo ""
    if [[ "$2" == "force" ]]; then
      $CONTAINER_CMD rmi $EXISTING_IMAGES
    else
      echo "Are you sure you want to remove these $COSMOS_NAME images? (1-Yes / 2-No)"
      select yn in "Yes" "No"; do
        case $yn in
          Yes ) $CONTAINER_CMD rmi $EXISTING_IMAGES; break;;
          No ) exit;;
          * ) echo "Please select 1 for Yes or 2 for No.";;
        esac
      done
    fi
    echo ""
    echo "Pruning dangling images..."
    $CONTAINER_CMD image prune -f
    ;;
  build )
    if [[ "$OPENC3_DEVEL" -eq 0 ]]; then
      echo "Error: 'build' command is only available in development environments"
      echo "This appears to be a runtime-only installation."
      exit 1
    fi
    if [[ "$2" == "--help" ]] || [[ "$2" == "-h" ]]; then
      echo "Usage: $0 build [BUILD_FLAGS...]"
      echo ""
      echo "Build all $COSMOS_NAME docker containers."
      echo ""
      if [[ "$OPENC3_ENTERPRISE" -eq 1 ]]; then
        echo "This command:"
        echo "  1. Runs setup to download certificates"
        echo "  2. Builds core images from ../cosmos when OPENC3_TAG=latest"
        echo "  3. Builds openc3-enterprise-gem image"
        echo "  4. Builds all remaining enterprise service containers"
      else
        echo "This command:"
        echo "  1. Runs setup to download certificates"
        echo "  2. Builds openc3-ruby base image"
        echo "  3. Builds openc3-base image"
        echo "  4. Builds openc3-node image"
        echo "  5. Builds all remaining service containers"
      fi
      echo ""
      echo "Options:"
      echo "  -h, --help       Show this help message"
      echo "  BUILD_FLAGS      Additional flags to pass to docker compose build"
      echo "                   (e.g., --no-cache, --pull, --progress=plain)"
      echo ""
      echo "Examples:"
      echo "  $0 build                 # Build with cache"
      echo "  $0 build --no-cache      # Build without using cache"
      echo "  $0 build --pull          # Always pull newer base images"
      exit 0
    fi
    # Change to cosmos directory since openc3_setup.sh uses relative paths
    cd "$(dirname -- "$0")"
    "$(find_script openc3_setup.sh)"
    # Handle restrictive umasks - Built files need to be world readable
    umask 0022
    chmod -R +r "$(dirname -- "$0")"
    # Collect any additional build flags from arguments (skip first arg which is "build")
    BUILD_FLAGS=("${@:2}")
    if [[ "$OPENC3_ENTERPRISE" -eq 1 ]]; then
      build_core_images "${BUILD_FLAGS[@]}"
      run_with_registry_check ${CONTAINER_COMPOSE_CMD} "${COMPOSE_FILE_ARGS[@]}" -f "$(dirname -- "$0")/compose-build.yaml" build "${BUILD_FLAGS[@]}" openc3-enterprise-gem
    else
      run_with_registry_check ${CONTAINER_COMPOSE_CMD} "${COMPOSE_FILE_ARGS[@]}" -f "$(dirname -- "$0")/compose-build.yaml" build "${BUILD_FLAGS[@]}" openc3-ruby
      run_with_registry_check ${CONTAINER_COMPOSE_CMD} "${COMPOSE_FILE_ARGS[@]}" -f "$(dirname -- "$0")/compose-build.yaml" build "${BUILD_FLAGS[@]}" openc3-base
      run_with_registry_check ${CONTAINER_COMPOSE_CMD} "${COMPOSE_FILE_ARGS[@]}" -f "$(dirname -- "$0")/compose-build.yaml" build "${BUILD_FLAGS[@]}" openc3-node
    fi
    run_with_registry_check ${CONTAINER_COMPOSE_CMD} "${COMPOSE_FILE_ARGS[@]}" -f "$(dirname -- "$0")/compose-build.yaml" build "${BUILD_FLAGS[@]}"
    ;;
  build-ubi )
    if [[ "$OPENC3_DEVEL" -eq 0 ]]; then
      echo "Error: 'build-ubi' command is only available in development environments"
      echo "This appears to be a runtime-only installation."
      exit 1
    fi
    if [[ "$2" == "--help" ]] || [[ "$2" == "-h" ]]; then
      echo "Usage: $0 build-ubi [BUILD_FLAGS...] [IMAGE_NAME...]"
      echo ""
      echo "Build $COSMOS_NAME UBI (Universal Base Image) containers."
      echo ""
      echo "This is used for enterprise deployments requiring Red Hat UBI base images,"
      echo "suitable for air-gapped and government environments."
      echo ""
      echo "Arguments:"
      echo "  BUILD_FLAGS   Additional flags to pass to docker build (e.g., --no-cache, --pull)"
      echo "  IMAGE_NAME    One or more image names to build (optional)"
      echo "                If no images are specified, all images will be built"
      echo ""
      echo "Required environment variables (set in env file):"
      echo "  OPENC3_UBI_REGISTRY      UBI registry URL"
      echo "  OPENC3_UBI_IMAGE         UBI image name"
      echo "  OPENC3_UBI_TAG           UBI image tag"
      echo "  OPENC3_REGISTRY          Target registry for built images"
      echo "  OPENC3_NAMESPACE         Target namespace"
      echo "  OPENC3_TAG               Tag for built images"
      echo ""
      echo "Optional environment variables:"
      echo "  ENV_FILE                 Path to environment file (default: .env)"
      echo "  RUBYGEMS_URL             RubyGems mirror URL (for air-gapped)"
      echo "  PYPI_URL                 PyPI mirror URL (for air-gapped)"
      echo "  NPM_URL                  NPM registry URL (for air-gapped)"
      echo ""
      echo "This command:"
      echo "  1. Sources environment file for configuration"
      echo "  2. Copies CA certificates if available"
      echo "  3. Runs openc3_setup.sh"
      echo "  4. Builds UBI-based containers"
      echo ""
      echo "Examples:"
      echo "  $0 build-ubi                              # Build all images"
      echo "  $0 build-ubi --no-cache                   # Build all images without cache"
      echo "  $0 build-ubi openc3-ruby-ubi              # Build one image"
      echo "  $0 build-ubi --no-cache openc3-ruby-ubi   # Build one image without cache"
      echo "  ENV_FILE=.env.prod $0 build-ubi           # Use different env file"
      echo ""
      echo "Options:"
      echo "  -h, --help    Show this help message"
      exit 0
    fi
    # Change to cosmos directory since scripts use relative paths
    cd "$(dirname -- "$0")"
    source_env_files
    if [[ -f /etc/ssl/certs/ca-bundle.crt ]]
    then
      cp /etc/ssl/certs/ca-bundle.crt "$(dirname -- "$0")/cacert.pem"
    fi
    "$(find_script openc3_setup.sh)"
    # Pass through any additional arguments (image names) to openc3_build_ubi.sh
    "$(find_script openc3_build_ubi.sh)" "${@:2}"
    ;;
  run )
    if [[ "$2" == "--help" ]] || [[ "$2" == "-h" ]]; then
      echo "Usage: $0 run"
      echo ""
      echo "Run all $COSMOS_NAME containers in detached mode."
      echo ""
      echo "Containers will start in the background using docker compose up -d."
      echo ""
      echo "After starting, check status with:"
      echo "  docker compose ps                   # Show running containers"
      echo "  docker compose logs -f              # Follow all logs"
      echo "  docker compose logs -f SERVICE      # Follow specific service logs"
      echo ""
      echo "Access $COSMOS_NAME:"
      echo "  http://localhost:2900               # $COSMOS_NAME web interface"
      echo ""
      echo "Common services:"
      echo "  openc3-operator                     Main orchestration service"
      echo "  openc3-cosmos-cmd-tlm-api          Command/Telemetry API"
      echo "  openc3-cosmos-script-runner-api    Script execution service"
      echo "  openc3-redis                        Redis database"
      echo "  openc3-buckets                           Object storage"
      echo ""
      echo "Options:"
      echo "  -h, --help    Show this help message"
      exit 0
    fi
    check_root
    source_env_files
    run_hostsetup
    run_with_registry_check ${CONTAINER_COMPOSE_CMD} "${COMPOSE_FILE_ARGS[@]}" up -d
    ;;
  run-ubi )
    if [[ "$2" == "--help" ]] || [[ "$2" == "-h" ]]; then
      echo "Usage: $0 run-ubi"
      echo ""
      echo "Run all $COSMOS_NAME UBI (Universal Base Image) containers in detached mode."
      echo ""
      echo "This uses UBI-based container images and sets UBI-specific configurations:"
      echo "  - Image suffix: -ubi"
      echo "  - Redis volume: /data"
      echo ""
      echo "Containers will start in the background using docker compose up -d."
      echo ""
      echo "After starting, check status with:"
      echo "  docker compose ps                   # Show running containers"
      echo "  docker compose logs -f              # Follow all logs"
      echo "  docker compose logs -f SERVICE      # Follow specific service logs"
      echo ""
      echo "Access $COSMOS_NAME:"
      echo "  http://localhost:2900               # $COSMOS_NAME web interface"
      echo ""
      echo "Common services:"
      echo "  openc3-operator                     Main orchestration service"
      echo "  openc3-cosmos-cmd-tlm-api          Command/Telemetry API"
      echo "  openc3-cosmos-script-runner-api    Script execution service"
      echo "  openc3-redis                        Redis database"
      echo "  openc3-buckets                           Object storage"
      echo ""
      echo "Options:"
      echo "  -h, --help    Show this help message"
      exit 0
    fi
    check_root
    source_env_files
    run_hostsetup -ubi
    # QuestDB RHEL images have a native arm64 variant; run tsdb natively on ARM
    # to avoid the x86-64-v3 QEMU emulation failure. All other services run as amd64.
    if [[ "$(uname -m)" == "arm64" ]]; then
      OPENC3_TSDB_PLATFORM=linux/arm64
    else
      OPENC3_TSDB_PLATFORM=linux/amd64
    fi
    run_with_registry_check env DOCKER_DEFAULT_PLATFORM=linux/amd64 OPENC3_IMAGE_SUFFIX=-ubi OPENC3_TSDB_PLATFORM=$OPENC3_TSDB_PLATFORM ${CONTAINER_COMPOSE_CMD} "${COMPOSE_FILE_ARGS[@]}" up -d
    ;;
  test )
    # Check for help at any position
    if [[ "$2" == "--help" ]] || [[ "$2" == "-h" ]] || [[ "$#" -eq 1 ]]; then
      echo "Usage: $0 test COMMAND [OPTIONS]"
      echo ""
      echo "Test $COSMOS_NAME. This builds $COSMOS_NAME and runs the specified test suite."
      echo ""
      echo "Available commands:"
      echo "  rspec                       Run RSpec tests against Ruby code"
      echo "  playwright [SUBCOMMAND]     Run Playwright end-to-end tests"
      echo "    install-playwright        Install playwright and dependencies"
      echo "    build-plugin              Build the plugin for tests"
      echo "    run-chromium              Run tests using Chrome"
      echo "    reset-storage-state       Clear cached data"
      echo "  hash                        Run comprehensive tests with coverage"
      echo ""
      echo "Run '$0 test COMMAND --help' for detailed help on each command."
      echo ""
      echo "Options:"
      echo "  -h, --help                  Show this help message"
      exit 0
    fi
    # If subcommand has --help or -h, skip setup/build and pass through directly
    for arg in "$@"; do
      if [[ "$arg" == "--help" ]] || [[ "$arg" == "-h" ]]; then
        "$(find_script openc3_test.sh)" "${@:2}"
        exit 0
      fi
    done
    # Change to cosmos directory since openc3_setup.sh uses relative paths
    cd "$(dirname -- "$0")"
    "$(find_script openc3_setup.sh)"
    ${CONTAINER_COMPOSE_CMD} "${COMPOSE_FILE_ARGS[@]}" -f "$(dirname -- "$0")/compose-build.yaml" build
    "$(find_script openc3_test.sh)" "${@:2}"
    ;;
  upgrade )
    if [[ "$OPENC3_DEVEL" -eq 1 ]]; then
      echo "Error: 'upgrade' command is only available in runtime environments"
      echo "This appears to be a development installation."
      exit 1
    fi
    "$(find_script openc3_upgrade.sh)" "${@:2}"
    ;;
  util )
    if [[ "$2" == "--help" ]] || [[ "$2" == "-h" ]] || [[ "$#" -eq 1 ]]; then
      echo "Usage: $0 util COMMAND [OPTIONS]"
      echo ""
      echo "Various $COSMOS_NAME utility commands."
      echo ""
      echo "Available commands:"
      echo "  encode STRING               Encode a string to base64"
      echo "  hash STRING                 Hash a string using SHA-256"
      echo "  save REPO NS TAG [SUFFIX]   Save docker images to tar files"
      echo "  load [TAG] [SUFFIX]         Load docker images from tar files"
      echo "  tag REPO1 REPO2 NS1 TAG1 [NS2] [TAG2] [SUFFIX]"
      echo "                              Tag images from one repo to another"
      echo "  push REPO NS TAG [SUFFIX]   Push images to docker repository"
      echo "  mirror REPO1 REPO2 NS1 TAG1 [NS2] [TAG2] [SUFFIX]"
      echo "                              Copy multi-arch images between registries"
      echo "  clean                       Remove node_modules, coverage, etc"
      echo "  hostsetup REPO NS TAG       Configure host kernel settings for redis and tsdb"
      echo "  hostenter                   Shell into VM host"
      echo ""
      echo "Run '$0 util COMMAND --help' for detailed help on each command."
      echo ""
      echo "Environment variables:"
      echo "  ENV_FILE                    Path to environment file (default: .env)"
      echo ""
      echo "Options:"
      echo "  -h, --help                  Show this help message"
      exit 0
    fi
    source_env_files
    "$(find_script openc3_util.sh)" "${@:2}"
    ;;
  * )
    usage $0
    ;;
esac
