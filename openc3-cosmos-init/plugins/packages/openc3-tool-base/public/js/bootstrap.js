// ES module bootstrap for the OpenC3 single-spa shell.
// Externalized from index.html so the Content-Security-Policy script-src
// doesn't need 'unsafe-inline'. The shared dependencies (vue, vuetify, ...)
// are ES modules resolved through the import maps in index.html, so loading
// the base tool loads them too.
//
// A plugin under development is served from the author's machine through an
// import map override, so the scope that gives its installed folder its runtime
// (/openc3-api/map.json) doesn't cover it. Add one for the override's folder,
// from the openc3-runtime.json that the build writes there.
;(function () {
  const TIMEOUT_MS = 2000

  async function fetchJson(url) {
    const response = await fetch(url, {
      signal: AbortSignal.timeout(TIMEOUT_MS),
    })
    if (!response.ok) throw new Error(`${url} returned ${response.status}`)
    return response.json()
  }

  async function addScope(name, url, scopes) {
    try {
      const folder = new URL('.', url).href
      const { runtime } = await fetchJson(`${folder}openc3-runtime.json`)
      const imports = scopes[`/js/runtime/${runtime}/`]
      if (!imports) throw new Error(`COSMOS has no runtime ${runtime}`)
      importShim.addImportMap({ scopes: { [folder]: imports } })
    } catch (error) {
      console.warn(
        `The override of ${name} uses COSMOS's default frontend runtime:`,
        error,
      )
    }
  }

  async function addOverrideScopes() {
    const { imports } = window.importMapOverrides.getOverrideMap()
    // Tools go by name, and widgets and panels by path or full URL
    const isPlugin = (name) =>
      name.startsWith('@openc3/tool-')
        ? name !== '@openc3/tool-base'
        : new URL(name, location.origin).href.startsWith(
            `${location.origin}/tools/`,
          )
    const overrides = Object.entries(imports).filter(([name]) => isPlugin(name))
    if (overrides.length === 0) return
    const { scopes } = await fetchJson('/js/importmap.json')
    await Promise.all(
      overrides.map(([name, url]) =>
        addScope(name, new URL(url, location.href), scopes),
      ),
    )
  }

  // First, since an import resolves once
  addOverrideScopes()
    .catch((error) => console.warn(error))
    .then(() => importShim('@openc3/tool-base'))
})()
