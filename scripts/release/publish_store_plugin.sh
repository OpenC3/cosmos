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

#!/bin/sh
# Submits openc3-cosmos-demo releases to the OpenC3 Store.
#
# Usage: publish_store_plugin.sh VERSION [VERSION...]
#
# For each version, uploads openc3-cosmos-demo-VERSION.gem from the current
# directory (the release workflow runs extract_gems.sh first). If the gem isn't
# there, downloads it from RubyGems, which is how to backfill older releases:
#
#   OPENC3_STORE_API_TOKEN=... ./publish_store_plugin.sh 7.0.0 7.0.1 7.1.1
#
# Each upload is pending until a store admin approves it. The store makes the
# highest approved version current, so the upload order doesn't matter.
#
# Pre-releases (any version that isn't only digits and dots) are skipped. A
# version the store already has is reported and skipped, so a rerun is safe.
#
# Environment:
#   OPENC3_STORE_API_TOKEN  API key of a store account that manages the
#                           openc3-cosmos-demo plugin (required). The store
#                           won't let the key's owner approve these uploads,
#                           so use a shared account, not your own.
#   OPENC3_STORE_URL        defaults to https://store.openc3.com
set -eu

PLUGIN=openc3-cosmos-demo
STORE_URL=${OPENC3_STORE_URL:-https://store.openc3.com}

if [ -z "${OPENC3_STORE_API_TOKEN:-}" ]; then
  echo "OPENC3_STORE_API_TOKEN is not set" >&2
  exit 1
fi
if [ "$#" -eq 0 ]; then
  echo "Usage: $0 VERSION [VERSION...]" >&2
  exit 1
fi

workdir=$(mktemp -d)
trap 'rm -rf "$workdir"' EXIT

failed=""
for version in "$@"; do
  case "$version" in
    '' | *[!0-9.]*)
      echo "Skipping $version: not a release version"
      continue
      ;;
    *) ;; # A plain X.Y.Z release: publish it
  esac

  gem="$PLUGIN-$version.gem"
  if [ ! -f "$gem" ]; then
    echo "Downloading $gem from RubyGems"
    if ! curl --silent --show-error --fail --location --output "$workdir/$gem" "https://rubygems.org/downloads/$gem"; then
      echo "Failed to download $gem" >&2
      failed="$failed $version"
      continue
    fi
    gem="$workdir/$gem"
  fi

  checksum=$(shasum -a 256 "$gem" | cut -d' ' -f1)
  echo "Submitting $gem ($checksum) to $STORE_URL"
  # The token goes to curl on stdin, not argv, so it never shows in a process list
  status=0
  response=$(printf 'Authorization: Bearer %s\n' "$OPENC3_STORE_API_TOKEN" |
    curl --silent --show-error --fail-with-body -X POST "$STORE_URL/api/v1.3/update_plugin" \
      -H @- -F "gem_file=@$gem" --form-string "checksum=$checksum") || status=$?
  echo "$response"
  if [ "$status" -ne 0 ]; then
    case "$response" in
      *"already exists"*) echo "$version is already in the store" ;;
      *) failed="$failed $version" ;;
    esac
  fi
done

if [ -n "$failed" ]; then
  echo "Failed to submit:$failed" >&2
  exit 1
fi
