// ES module bootstrap for the OpenC3 single-spa shell.
// Externalized from index.html so the Content-Security-Policy script-src
// doesn't need 'unsafe-inline'. The shared dependencies (vue, vuetify, ...)
// are ES modules resolved through the import maps in index.html, so loading
// the base tool loads them too.
;(function () {
  importShim('@openc3/tool-base')
})()
