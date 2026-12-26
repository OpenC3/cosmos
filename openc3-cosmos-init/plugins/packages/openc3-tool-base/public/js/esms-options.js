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
;(function () {
  const SHARED = ['/js/', '/tools/base/']
  const sharedUrls = SHARED.map(
    (prefix) => new URL(prefix, document.baseURI).href,
  )
  const isShared = (url) => sharedUrls.some((prefix) => url.startsWith(prefix))

  window.esmsInitOptions = {
    // Shim mode supports external import maps (<script type="importmap-shim"
    // src="...">), which no browser supports natively, and loading modules
    // with importShim(). The shared-dependency map and the tool map from the
    // API are both external, and the CSP blocks inline import maps.
    shimMode: true,
    // Later import maps may replace entries from earlier ones. The map
    // import-map-overrides adds (devtools) has to win over the tool map.
    mapOverrides: true,
    // The shared libraries (js/: single-spa and js/runtime/) and tool-base load
    // natively: their imports are URLs (viteRuntimePlugin.mjs rewrites them), so
    // they need no import map and es-module-shims doesn't fetch, rewrite and
    // re-evaluate them, which in shim mode is most of the page's load time.
    // Only plugin code goes through es-module-shims, and its static imports of
    // these load the same native instances.
    skip: SHARED,
    // importShim() of a skipped URL, such as a plugin's import('vue'), doesn't
    // check skip and would evaluate a second copy. Give it a module re-exporting
    // the native one instead. default is undefined for a module without one.
    source: (url, fetchOpts, parent, defaultSourceHook) => {
      if (!isShared(url)) return defaultSourceHook(url, fetchOpts, parent)
      const specifier = JSON.stringify(url)
      return {
        url,
        type: 'js',
        source: `import*as m from${specifier};export*from${specifier};export default m.default;`,
      }
    },
  }
})()
