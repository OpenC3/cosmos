---
title: Frontend Architecture
description: How the COSMOS web UI loads tools, widgets and panels, the shared runtimes they build against, and how to upgrade COSMOS 7 frontend plugins
sidebar_custom_props:
  myEmoji: 🧱
---

# Frontend Architecture

COSMOS has a single web application. The tools, the Telemetry Viewer widgets and the Dashboards panels in it are separate JavaScript modules, installed by plugins and loaded by the browser when they're needed. This guide explains how those pieces fit together, what COSMOS provides to them, and how to upgrade a COSMOS 7 plugin that contains frontend code.

If you're building something new, start with [Custom Tools](custom-tools.md), [Custom Widgets](custom-widgets.md) or [Custom Panels](custom-panels.md). Come back here when you want to know why the build is set up the way it is.

## Overview

The COSMOS UI is built from four kinds of frontend code:

| Piece       | What it is                                                                                             | Installed by                                                   | Loaded from                       |
| ----------- | ------------------------------------------------------------------------------------------------------ | -------------------------------------------------------------- | --------------------------------- |
| **Shell**   | The page itself: navigation, login, and the shared libraries. Every other piece runs inside it.        | COSMOS (the `base` tool)                                       | `/`                               |
| **Tools**   | Full applications such as Command Sender or Script Runner, shown when you pick them in the navigation. | [`TOOL`](../configuration/plugins.md#tool) in `plugin.txt`     | `/tools/<tool>/main.js`           |
| **Widgets** | Telemetry Viewer screen widgets.                                                                       | [`WIDGET`](../configuration/plugins.md#widget) in `plugin.txt` | `/tools/widgets/<Name>/<Name>.js` |
| **Panels**  | Dashboards panel types.                                                                                | [`PANEL`](../configuration/plugins.md#panel) in `plugin.txt`   | `/tools/panels/<TYPE>/<TYPE>.js`  |

All of them are written in [Vue 3](https://vuejs.org/) with [Vuetify](https://vuetifyjs.com/), built with [Vite](https://vite.dev/), and delivered as standard **ES modules**. COSMOS's own UI uses Vuetify 4, and plugins can use Vuetify 3 or 4 (see [Runtimes](#runtimes)). Plugins install their built files into the COSMOS tools bucket, and the browser loads them from there.

Three pieces of technology tie this together:

- **[single-spa](https://single-spa.js.org/)** runs the shell. Each tool is a single-spa application that the shell mounts when the URL matches `/tools/<tool>` and unmounts when you leave.
- **Import maps** tell the browser where a bare import such as `import { ref } from 'vue'` comes from. COSMOS serves the shared libraries through an import map, so every tool, widget and panel uses the same copy of Vue, Vuetify and the COSMOS libraries instead of bundling its own.
- **[es-module-shims](https://github.com/guybedford/es-module-shims)** loads the modules and applies the import maps. It lets COSMOS keep its import maps in separate files (so the Content Security Policy doesn't have to allow inline scripts) and lets developers override entries while developing.

```
Browser
└── Shell (tool-base, served at /)
    ├── Import maps
    │   ├── /js/importmap.json      single-spa and the runtime: vue, vuetify, vue-router, pinia,
    │   │                           @openc3/js-common and @openc3/vue-common
    │   └── /openc3-api/map.json    one entry per installed tool, IMPORT_MAP_ITEMs, and a scope
    │                               for each plugin built against an older runtime
    ├── Tools      importShim('@openc3/tool-<tool>')          → /tools/<tool>/main.js
    │   └── Telemetry Viewer
    │       └── Widgets   importShim('/tools/widgets/<Name>/<Name>.js')
    │   └── Dashboards
    │       └── Panels    importShim('/tools/panels/<TYPE>/<TYPE>.js')
    └── Runtimes
        ├── /js/runtime/vue3/                vue, vue-router, pinia and js-common, part of every vue3 runtime
        ├── /js/runtime/vue3-vuetify4-v1/    vuetify 4 and its vue-common (the default)
        └── /js/runtime/vue3-vuetify3-v1/    vuetify 3 and its vue-common
```

## How the page loads

When you open COSMOS, the browser loads the shell's `index.html`. In order, it:

1. Links the global stylesheets: Roboto, the Material Design Icons font, Vuetify's CSS and the Astro web components' CSS.
2. Declares two import maps of type `importmap-shim`:
   - `/js/importmap.json`, which the shell's build writes. It maps `single-spa` and everything in the [runtime](#runtimes).
   - `/openc3-api/map.json`, which the COSMOS API builds from the installed plugins. Each tool with an `INLINE_URL` gets an entry `@openc3/tool-<tool>` pointing at `/tools/<tool>/<INLINE_URL>`, and each [`IMPORT_MAP_ITEM`](../configuration/plugins.md#import_map_item) a plugin declares is added as well. It also scopes each tool, widget and panel built against a runtime other than the default to that runtime (see [Which runtime a plugin uses](#which-runtime-a-plugin-uses)).
3. Preloads single-spa, Vue, Vuetify, vue-router and pinia so they download in parallel.
4. Loads `import-map-overrides` (see [Developing against a running COSMOS](#developing-against-a-running-cosmos)) and es-module-shims.
5. Imports `@openc3/tool-base`, the shell's own module.

The shell asks the API which tools are installed and registers each one with single-spa as `@openc3/tool-<tool>`, active on `/tools/<tool>`. When you navigate to a tool, single-spa calls `importShim('@openc3/tool-<tool>')`. The import map turns that name into the tool's `main.js`, and the module's `bootstrap`, `mount` and `unmount` exports take it from there. A tool mounts into the `#openc3-tool` element, so it appears inside the shell's navigation and app bar.

Widgets and panels aren't single-spa applications. They're components loaded by the tool that uses them:

- **Widgets:** when a Telemetry Viewer screen uses a widget name that isn't built in, Telemetry Viewer calls `importShim('/tools/widgets/<Name>/<Name>.js')` and renders the module's default export as a Vue component.
- **Panels:** when Dashboards opens, it lists the installed panel types, imports `/tools/panels/<TYPE>/<TYPE>.js` for each one, calls the module's default export with the panel SDK, and registers the panel type it returns.

Because all of these go through `importShim`, every `import 'vue'` inside them resolves through the same import map, to the same copy of Vue the shell uses. That's what lets a widget's component render inside Telemetry Viewer's Vue app.

### Tools, widgets and panels as built files

| Piece  | Vite build                                                                    | Output                                                                     |
| ------ | ----------------------------------------------------------------------------- | -------------------------------------------------------------------------- |
| Tool   | Application build with `format: 'es'` and `preserveEntrySignatures: 'strict'` | `main.js` plus chunks that are loaded on demand, and their CSS             |
| Widget | Library build with `formats: ['es']` and `codeSplitting: false`               | One file, `<Name>.js`, with its CSS injected by `vite-plugin-style-inject` |
| Panel  | Library build with `formats: ['es']` and `codeSplitting: false`               | One file, `<TYPE>.js`, with its CSS injected by `vite-plugin-style-inject` |

COSMOS installs every file under a tool's folder, so tools can split their code into chunks. Widgets and panels install only their one `.js` file, so they have to keep everything in it.

A tool has no `index.html` of its own, which is where Vite normally puts the `<link>` tags for CSS. `entryCssPlugin` from `@openc3/js-common/viteEntryCssPlugin` fills that gap: it adds a small loader to the tool's entry that links the CSS of the entry and everything it imports, and waits for it before the tool mounts. It also sets Vite's `base` to `'./'` (unless your config sets one), so chunks and CSS loaded on demand are fetched from the tool's folder instead of the site root.

## Runtimes

A **runtime** is the set of shared frontend libraries COSMOS provides to tools, widgets and panels through the import map. A plugin is built against a runtime: it marks the runtime's packages `external` in its Vite config, so its build leaves `import ... from 'vue'` as is and the browser resolves it to the runtime's copy.

COSMOS 8.0 serves two runtimes:

| Runtime            | Vuetify | Used by                                                          |
| ------------------ | ------- | ---------------------------------------------------------------- |
| `vue3-vuetify4-v1` | 4       | The COSMOS UI, and new plugins from the generators (the default) |
| `vue3-vuetify3-v1` | 3       | Plugins that haven't moved to Vuetify 4 yet                      |

Tools, widgets and panels built against either one work side by side on the same page. Both provide the same packages:

| Package              | Shared exports                                                     |
| -------------------- | ------------------------------------------------------------------ |
| `vue`                | All                                                                |
| `vuetify`            | All (the shell links each runtime's Vuetify CSS)                   |
| `vue-router`         | All                                                                |
| `pinia`              | All                                                                |
| `@openc3/js-common`  | `services`, `utils`                                                |
| `@openc3/vue-common` | `components`, `composables`, `icons`, `plugins`, `util`, `widgets` |

`single-spa` is also shared, but it belongs to the shell rather than a runtime.

### The plugin API

The `@openc3/js-common` and `@openc3/vue-common` exports in the table are the **plugin API**: the parts of the COSMOS libraries that plugins can rely on. The other exports of `@openc3/vue-common` (`tools/admin`, `tools/base`, `tools/calendar`, `tools/scriptrunner` and `tools/versionhistory`) belong to COSMOS's own tools and can change in any release. A plugin can still import them, but they aren't in the plugin's `external` list, so the plugin bundles its own copy.

The `external` list every plugin uses is:

```javascript
external: [
  'single-spa',
  'vue',
  'pinia',
  'vue-router',
  'vuetify',
  // The plugin API of js-common and vue-common, from the COSMOS runtime the
  // plugin is built against (the rest is bundled)
  /^@openc3\/(js-common\/(services|utils)|vue-common\/(components|composables|icons|plugins|util|widgets))$/,
],
```

Sharing these packages keeps plugins small. A typical widget is a few kilobytes, where a COSMOS 7 widget that bundled `@openc3/vue-common` was about 1.8 MB, and the browser downloads and caches the shared code once for the whole site.

### Compatibility rules

A runtime is a promise: **a plugin built against a runtime keeps working on every later COSMOS release that serves it.** So within a runtime, COSMOS only makes backwards compatible changes:

- Allowed: new exports, components, composables and props; bug fixes; minor and patch updates of Vue, Vuetify, vue-router and pinia.
- Not allowed: removing or renaming an export, removing or changing the meaning of a prop, event or slot, or changing a function's arguments in a way existing callers would break.

A change that would break plugins creates a new runtime instead. Runtime names follow the pattern `vue<major>-vuetify<major>-v<n>`:

- A new Vue or Vuetify major version starts a new name at `v1`, e.g. `vue3-vuetify4-v1`.
- Any other breaking change, such as a vue-router or pinia major version or a breaking change to the plugin API, increments the version, e.g. `vue3-vuetify3-v2`.

When COSMOS adds a new runtime, it keeps serving the older ones for the plugins built against them (see [Which runtime a plugin uses](#which-runtime-a-plugin-uses)).

### How long a runtime is supported

COSMOS serves a runtime for the whole major release that has it. Every COSMOS 8 release serves `vue3-vuetify3-v1` and `vue3-vuetify4-v1`, and a later one may add a runtime for Vuetify 5. A new major release can drop older runtimes, and COSMOS 9 will probably drop Vuetify 3. A plugin built against a dropped runtime doesn't install, and the error lists the runtimes that COSMOS supports.

The guarantee goes one way. A plugin built against a newer COSMOS may use exports that an older COSMOS with the same runtime doesn't have yet, so install a plugin on a COSMOS at least as new as the one whose packages you built it with.

### How COSMOS serves a runtime

Each runtime has its own folder in the shell, `/js/runtime/<runtime>/`. What the runtimes of one Vue major version have in common is in `/js/runtime/vue<major>/`, so there's a single copy of Vue on the page:

```
/js/runtime/
├── vue3/
│   ├── vue.runtime.esm-browser.prod-3.5.47.min.js
│   ├── vue-router.esm-4.6.5.min.js
│   ├── pinia.esm-4.1.0.min.js
│   └── openc3-js-common-<content hash>/
│       ├── services.js
│       ├── utils.js
│       └── ...chunks
├── vue3-vuetify4-v1/
│   ├── vuetify-labs.esm-4.4.2.min.js
│   └── openc3-vue-common-<content hash>/
│       ├── components.js
│       ├── widgets.js
│       └── ...chunks
└── vue3-vuetify3-v1/
    ├── vuetify-labs.esm-3.13.8.min.js
    └── openc3-vue-common-<content hash>/
        └── ...
```

- **Vendored libraries:** Vue, Vuetify, vue-router and pinia are the browser ES module builds from each project, with the version in the file name.
- **COSMOS libraries:** when the shell is built, `runtimePlugin` from `@openc3/js-common/viteRuntimePlugin` copies the ES builds of `@openc3/js-common` and each runtime's `@openc3/vue-common` into these folders. Each goes into a folder named after a hash of its contents, and the plugin adds an import map entry for each export.
- **Caching:** because every file name contains a version number or a content hash, browsers can cache runtime files indefinitely. A COSMOS upgrade that changes a library changes its URL.
- **CSS:** the shell's build rewrites each runtime's CSS so that it only applies inside elements marked with that runtime (see [CSS and runtimes](#css-and-runtimes)).
- **Scopes:** the import map also has a [scope](https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Elements/script/type/importmap#scopes) for `/js/runtime/<runtime>/`. Modules inside a runtime, such as `@openc3/vue-common` importing `vuetify`, always resolve to that runtime's own packages, even when the page serves more than one runtime.

### Which runtime a plugin uses

A plugin records the runtime it was built against, and COSMOS gives each plugin its own runtime:

1. **The build writes a manifest.** `runtimeManifestPlugin({ runtime: 'vue3-vuetify4-v1' })` from `@openc3/js-common/viteRuntimePlugin` writes `openc3-runtime.json` next to the built files of a tool, widget or panel:

   ```json
   {
     "runtime": "vue3-vuetify4-v1",
     "version": "8.0.0"
   }
   ```

   The `runtime` option is required. `version` is the version of the `@openc3/js-common` package the plugin is built with.

2. **COSMOS records it at install.** When it installs the plugin, COSMOS stores each tool's, widget's and panel's runtime. If the manifest is missing, or this COSMOS doesn't serve its runtime, the install fails with an error listing the supported runtimes, rather than installing something that can't load. `openc3cli validate` makes the same check, but without a running COSMOS it can only check that there is a manifest.

3. **The import map scopes the plugin's folder.** The top-level imports of the import map point at the **default runtime**, the one COSMOS's own tools are built with. For each tool, widget or panel built against a different runtime, `/openc3-api/map.json` adds a [scope](https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Elements/script/type/importmap#scopes) for its folder that maps the shared packages to that runtime's copies:

   ```json
   {
     "scopes": {
       "/tools/your-tool/": {
         "vue": "/js/runtime/vue3/vue.runtime.esm-browser.prod-3.5.47.min.js",
         "vuetify": "/js/runtime/vue3-vuetify3-v1/vuetify-labs.esm-3.13.8.min.js",
         "@openc3/vue-common/components": "/js/runtime/vue3-vuetify3-v1/openc3-vue-common-<hash>/components.js"
       },
       "/tools/widgets/BigWidget/": { "...": "..." }
     }
   }
   ```

   Scopes apply to every module whose URL starts with the folder, so the tool's lazily loaded chunks get the same runtime as its `main.js`.

A plugin built against the default runtime needs no scope.

### CSS and runtimes

Two versions of Vuetify use the same class names (`v-btn`, `v-card`) with different styles, so COSMOS keeps them apart. It marks each tool, widget and panel with its runtime, as well as the dialogs, menus and tooltips they open, and each runtime's CSS only applies inside its own mark. A Vuetify 3 widget on a Vuetify 4 screen keeps its Vuetify 3 look.

Your plugin's own CSS isn't rewritten, and applies to the whole page:

- Use `<style scoped>` in your components, or start your selectors with a class of your own.
- Don't write global rules for Vuetify's classes, such as `.v-btn { ... }`. They'd change the COSMOS UI and other plugins too.
- Leave out `import '@openc3/vue-common/styles'`. COSMOS already provides those styles in the runtime, and `runtimeManifestPlugin` drops the import from your build if you still have it.

### Rules for code in a runtime

Code in `@openc3/js-common` and `@openc3/vue-common` is built once and shared by every tool, widget and panel, so it can't depend on the tool that loads it:

- **No build-time values from the tool.** A tool's Vite `define` (such as `__BASE_URL__`) only applies to the tool's own code. Functions that need a value like this take it as an argument. For example, `prependBasePath(route, __BASE_URL__)` receives the base path from the tool.
- **Shared state is shared.** Module-level state in a runtime library, such as a Pinia store, is the same object for every tool on the page. Treat it as page-wide.

## Developing against a running COSMOS

The shell includes [import-map-overrides](https://github.com/single-spa/import-map-overrides), which lets you point an import map entry at a different URL in your browser only. To develop a tool:

1. Run `pnpm serve` in your plugin. It builds the tool in watch mode and serves it on the port in `server.port` (2999 in the generated config).
2. In your browser's console on COSMOS, run `localStorage.setItem('devtools', true)` and reload. A `{...}` button appears in the bottom right corner.
3. Click it, find `@openc3/tool-<tool>`, and override it with `http://localhost:2999/tools/<tool>/main.js`.

Reload, and COSMOS loads your local build of the tool. Your tool still imports Vue, Vuetify and the COSMOS libraries from the running COSMOS, so you're testing against the same runtime your users have. COSMOS reads the runtime from the `openc3-runtime.json` next to your local `main.js`. If it can't, it uses the default runtime and says so in the browser's console.

To go back to the installed tool, reset the override in the same panel.

## Upgrading COSMOS 7 plugins

COSMOS 7 loaded tools, widgets and panels with SystemJS. COSMOS 8 loads them as ES modules and no longer includes SystemJS, so **every COSMOS 7 plugin that contains a tool, widget or panel must be rebuilt** before it will load. Plugins without frontend code (targets, interfaces, microservices) don't need changes for this.

The changes are mostly in `package.json` and `vite.config.js`. The [Tool Generator](/docs/getting-started/generators#tool-generator), [Widget Generator](/docs/getting-started/generators#widget-generator) and [Panel Generator](/docs/getting-started/generators#panel-generator) produce COSMOS 8 configs; generating a new one and comparing it with yours is a good way to check your work.

### 1. Update dependencies

COSMOS 8 builds with Vite 8, which bundles with [Rolldown](https://rolldown.rs/) instead of Rollup. Vite 8 needs Node.js 20.19+ or 22.12+.

In `package.json`:

- Set `vite` to `^8.4.4` and `@vitejs/plugin-vue` to a version that supports Vite 8.
- Set `@openc3/js-common` and `@openc3/vue-common` to the COSMOS 8 version you're targeting. To stay on Vuetify 3, point `@openc3/vue-common` at its Vuetify 3 build, as shown in [Choose a runtime](#3-choose-a-runtime).
- Remove `vuex` if your plugin still uses it. COSMOS doesn't provide it; use `pinia`.
- Remove `rollup-plugin-sourcemaps2` (or `rollup-plugin-sourcemaps`) and any other Rollup-only plugins. They're not needed, and some don't work with Rolldown.

Then run `pnpm install`.

### 2. Update `vite.config.js`

For every kind of plugin:

- Rename `build.rollupOptions` to `build.rolldownOptions`.
- Replace `__dirname` with `import.meta.dirname`.
- Replace the `external` list with the [one in The plugin API](#the-plugin-api). If your COSMOS 7 config bundled `@openc3/vue-common` or `@openc3/js-common`, they now come from the runtime.
- Add `runtimeManifestPlugin({ runtime: '...' })` to `plugins` (`import { runtimeManifestPlugin } from '@openc3/js-common/viteRuntimePlugin'`) with the runtime you [choose](#3-choose-a-runtime). COSMOS doesn't install a tool, widget or panel without it. Widget and panel plugins need `@openc3/js-common` in their `devDependencies` for this.

Then the changes for each kind:

#### Tools

```javascript
import { entryCssPlugin } from "@openc3/js-common/viteEntryCssPlugin"; // new
import { runtimeManifestPlugin } from "@openc3/js-common/viteRuntimePlugin"; // new

export default defineConfig((options) => {
  return {
    build: {
      outDir: "tools/your-tool",
      emptyOutDir: true,
      rolldownOptions: {
        // was rollupOptions
        input: "src/main.js",
        output: {
          format: "es", // was 'systemjs'
          entryFileNames: "[name].js",
          chunkFileNames: "[name]-[hash:20].js",
          assetFileNames: "assets/[name]-[hash][extname]",
        },
        external: [/* see The plugin API */],
        preserveEntrySignatures: "strict",
      },
    },
    plugins: [
      vue(),
      entryCssPlugin(), // new
      runtimeManifestPlugin({ runtime: "vue3-vuetify3-v1" }), // new
      devServerPlugin(options),
    ],
    define: {
      __BASE_URL__: JSON.stringify("/tools/your-tool"),
    },
    // ...
  };
});
```

- `format: 'systemjs'` becomes `format: 'es'`.
- Add `entryCssPlugin()`. Without it, the CSS your tool imports isn't loaded, and chunks loaded on demand are requested from the site root and fail with 404 errors.
- If your config sets `base`, it must be `'./'` or your tool's folder (`/tools/<tool>/`). Otherwise, leave it out.

#### Widgets

```javascript
import { runtimeManifestPlugin } from "@openc3/js-common/viteRuntimePlugin"; // new

export default defineConfig({
  build: {
    outDir: "tools/widgets/YourcustomWidget",
    emptyOutDir: true,
    lib: {
      entry: "./src/YourcustomWidget.vue",
      fileName: () => "YourcustomWidget.js", // was the .umd.min.js name
      formats: ["es"], // was ['umd']
      // name: removed
    },
    rolldownOptions: {
      // was rollupOptions
      external: [/* see The plugin API */],
      output: { codeSplitting: false }, // new: build one file
    },
  },
  plugins: [
    vue(),
    VitePluginStyleInject(),
    runtimeManifestPlugin({ runtime: "vue3-vuetify3-v1" }), // new
  ],
});
```

- `formats: ['umd']` becomes `formats: ['es']`, and `name` is removed.
- The output file is `<Name>.js` instead of `<Name>.umd.min.js`. COSMOS loads `tools/widgets/<Name>/<Name>.js`.
- Add `output: { codeSplitting: false }`, because COSMOS installs only that one file.

#### Panels

- `formats: ['system']` becomes `formats: ['es']`.
- Add `output: { codeSplitting: false }` to `build.rolldownOptions`.

### 3. Choose a runtime

COSMOS 7 plugins are written for Vuetify 3. You can keep them there or move them to Vuetify 4.

**To stay on Vuetify 3**, make two changes. Your components don't need to change for Vuetify:

1. In `package.json`, use the Vuetify 3 build of `@openc3/vue-common`, and keep `vuetify` at version 3:

   ```json
   "@openc3/js-common": "^8.0.0",
   "@openc3/vue-common": "8.0.0-vuetify3-v1",
   "vuetify": "^3.13.8"
   ```

   Every COSMOS 8 release has a `-vuetify3-v1` version, named after the runtime, and the npm tag `vuetify3-v1` is the latest one. Use the exact version: `^8.0.0-vuetify3-v1` also matches `8.0.0`, which is the Vuetify 4 build. If the wrong build is installed, your plugin's build stops and tells you which version to use.

2. In `vite.config.js`, name the Vuetify 3 runtime:

   ```javascript
   runtimeManifestPlugin({ runtime: "vue3-vuetify3-v1" });
   ```

Your imports of `@openc3/vue-common/...` stay as they are. COSMOS supports this runtime for all of COSMOS 8 (see [How long a runtime is supported](#how-long-a-runtime-is-supported)).

**To move to Vuetify 4**, use `@openc3/vue-common` and `"vuetify": "^4.4.2"`, set the runtime to `vue3-vuetify4-v1`, and follow [Vuetify's upgrade guide](https://vuetifyjs.com/en/getting-started/upgrade-guide/). Do this by the time you support COSMOS 9. These are the changes that affected COSMOS's own tools the most:

- **Text classes are renamed.** An old class has no effect, and nothing reports it:

  | Vuetify 3                        | Vuetify 4             |
  | -------------------------------- | --------------------- |
  | `text-h3`                        | `text-display-medium` |
  | `text-h4`                        | `text-headline-large` |
  | `text-h5`                        | `text-headline-small` |
  | `text-h6`                        | `text-title-large`    |
  | `text-subtitle-1`, `text-body-1` | `text-body-large`     |
  | `text-subtitle-2`                | `text-title-small`    |
  | `text-body-2`                    | `text-body-medium`    |
  | `text-caption`                   | `text-body-small`     |
  | `text-overline`                  | `text-label-medium`   |

- **Rows and columns:** `v-row` spaces its columns with CSS `gap` instead of padding, so CSS that relied on a column's padding or a row's negative margins needs a change. The `align`, `justify` and `dense` props are deprecated: use classes such as `align-center` and `justify-end`, and `density="compact"`. In CSS selectors, `.v-col-6` is now `.v-col--cols-6`.
- **Item slots get your own item.** In the slots of `v-select`, `v-autocomplete` and `v-combobox`, replace `item.raw.name` with `item.name`. Vuetify's wrapper is now `internalItem`.
- **Vuetify's CSS is in cascade layers.** CSS outside a layer always wins over it, whatever the selectors. Rules of yours that used to lose to Vuetify now apply, so look for old overrides you can remove.
- **`v-select` has an extra hidden `<input>`** for its value. Tests and CSS that look for `input` in a dropdown find two.

### 4. Update your code

- **`System.import()`:** replace it with `importShim()`, so the module's imports resolve through the import map.
- **`prependBasePath`:** pass your tool's base path as the second argument: `routes.forEach((route) => prependBasePath(route, __BASE_URL__))`.
- **`window.Vue` and other globals:** COSMOS 7 put some libraries on `window` when SystemJS loaded them. Import them instead, e.g. `import { createApp } from 'vue'`.
- **Styles:** remove `import '@openc3/vue-common/styles'`, and scope your own CSS (see [CSS and runtimes](#css-and-runtimes)).
- **Internal imports:** if you import `@openc3/vue-common/tools/...`, it's now bundled into your plugin and can change between COSMOS releases. Prefer the plugin API where it has what you need.

### 5. Rebuild, reinstall and test

Build the plugin gem (`rake build VERSION=x.y.z`), install it on COSMOS 8 from the Admin Console, and reload the browser. Check the browser's developer console while you use each tool, widget and panel.

| Symptom in the browser console                                                              | Cause and fix                                                                                                                                                                  |
| ------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `System is not defined`, or the tool never loads                                            | The plugin is still a SystemJS or UMD build. Change the output format to ES and rebuild.                                                                                       |
| 404 errors for chunk or CSS files at the site root (`/<name>-<hash>.js`)                    | `entryCssPlugin()` is missing, or `base` is set to `'/'`.                                                                                                                      |
| The tool loads without its styles                                                           | `entryCssPlugin()` is missing.                                                                                                                                                 |
| `Failed to resolve module specifier` or `Unable to resolve specifier`                       | A package is in your `external` list but isn't in the runtime. Remove it from `external` so it's bundled.                                                                      |
| `does not provide an export named ...` for an `@openc3/...` import                          | The plugin uses an export that's newer than this COSMOS. Upgrade COSMOS, or build against the `@openc3` packages of the COSMOS you run.                                        |
| `__BASE_URL__ is not defined`                                                               | `prependBasePath` was called without the base path. Pass `__BASE_URL__` as the second argument.                                                                                |
| Installing the plugin fails with an error about its frontend runtime                        | The plugin has no `openc3-runtime.json`, or names a runtime this COSMOS doesn't serve. The error lists the supported runtimes. Set one in `runtimeManifestPlugin` and rebuild. |
| Vuetify components look or behave wrong in a plugin that uses Vuetify 3                     | The plugin names `vue3-vuetify4-v1`, or was built with the Vuetify 4 `@openc3/vue-common`. See [Choose a runtime](#3-choose-a-runtime).                                        |
| The build fails with `The runtime ... needs the @openc3/vue-common for Vuetify ...`         | The installed `@openc3/vue-common` is for the other Vuetify version. Set the exact version the message gives, without `^`. See [Choose a runtime](#3-choose-a-runtime).        |
| `Unknown widget: <Name>`                                                                    | The widget file isn't at `tools/widgets/<Name>/<Name>.js`. Check `fileName` and `outDir`.                                                                                      |
| Two copies of Vue (`inject() can only be used inside setup()`, components that don't react) | `vue`, `vuetify` or the plugin API is missing from `external`, so the plugin bundled its own copy.                                                                             |

See also [Migrating From COSMOS 7 to COSMOS 8](/docs/getting-started/upgrading#migrating-from-cosmos-7-to-cosmos-8) for the other changes in COSMOS 8.
