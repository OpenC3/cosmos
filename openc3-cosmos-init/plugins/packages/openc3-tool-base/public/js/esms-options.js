/*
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
*/

// es-module-shims options. Must load before es-module-shims itself.
// Externalized from index.html so the Content-Security-Policy script-src
// doesn't need 'unsafe-inline'.
window.esmsInitOptions = {
  // Shim mode supports external import maps (<script type="importmap-shim"
  // src="...">), which no browser supports natively, and loading modules
  // with importShim(). The shared-dependency map and the tool map from the
  // API are both external, and the CSP blocks inline import maps.
  shimMode: true,
  // Later import maps may replace entries from earlier ones. The map
  // import-map-overrides adds (devtools) has to win over the tool map.
  mapOverrides: true,
}
