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

# A tool, a widget and a panel from the stock generators, moved to the Vuetify 3
# runtime with only the steps the upgrade docs give plugin authors. The packages
# come from this checkout, since the matching versions may not be published yet.
set -e
packages="$PWD/../openc3-cosmos-init/plugins"
(
    cd "$packages"
    pnpm install --frozen-lockfile --ignore-scripts
    pnpm -F @openc3/js-common -F @openc3/vue-common-vuetify3 build
)
rm -rf openc3-cosmos-pw-vuetify3
../openc3.sh cli generate plugin PW_VUETIFY3 --ruby
cd openc3-cosmos-pw-vuetify3
../../openc3.sh cli generate widget Pwvuetify3Widget --ruby
# The tool generator writes its own vite.config.js
mv vite.config.js vite-widget.config.js
../../openc3.sh cli generate tool_vue 'PW Vuetify3' --ruby
../../openc3.sh cli generate panel Pwvuetify3Panel --ruby
cp ../fixtures/pw-vuetify3/package.json package.json
(cd "$packages/packages/openc3-js-common" && pnpm pack --pack-destination "$OLDPWD")
node "$packages/pack_old_runtimes.mjs"
cp "$packages"/old-runtimes/*.tgz .
{
    echo "overrides:"
    echo "  '@openc3/js-common': file:$(ls openc3-js-common-*.tgz)"
    echo "  '@openc3/vue-common': file:$(ls openc3-vue-common-*-vuetify3-v1.tgz)"
} >> pnpm-workspace.yaml
sed -i.bak -E "s/runtimeManifestPlugin\([^)]*\)/runtimeManifestPlugin({ runtime: 'vue3-vuetify3-v1' })/" vite*.config.js
rm -f vite*.config.js.bak
pnpm install --ignore-scripts
pnpm run build
# The COSMOS image has no pnpm, so only package what was just built. Both
# Rakefiles the generators write would run pnpm again.
printf "task :build do\n  sh 'gem build openc3-cosmos-pw-vuetify3'\nend\n" > Rakefile
../../openc3.sh cli rake build VERSION=1.0.0
../../openc3.sh cli validate openc3-cosmos-pw-vuetify3-1.0.0.gem
