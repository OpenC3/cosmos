---
title: Custom Tools
description: How to build custom tools as standalone UI plugins
sidebar_custom_props:
  myEmoji: 🛠️
---

# Custom Tools

<div style={{ textAlign: 'center' }}>
  <iframe
    width="560"
    height="315"
    src="https://www.youtube.com/embed/8xilz5cSxyA"
    title="How to Make a Tool in COSMOS"
    frameBorder="0"
    allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share"
    allowFullScreen
  ></iframe>
</div>


This guide will walk you through the process of building custom tools for use in COSMOS. While you can use any JavaScript framework, we'll use Vue.js since COSMOS is built with it. Before starting, you may want to check out the [Tool Generator](/docs/getting-started/generators#tool-generator) guide to create the initial scaffolding.

## Step 1: Generate a Tool with the Tool Generator

Follow the guide in [Tool Generator](/docs/getting-started/generators#tool-generator) to generate the scaffolding for your Tool.

Ensure your plugin has the correct directory structure:

```
your-plugin/
├── LICENSE.md
├── your-plugin.gemspec
├── package.json
├── plugin.txt
├── Rakefile
├── README.md
├── src/
│   └── App.vue
│   └── main.js
│   └── router.js
│   └── tools/your-plugin/your-plugin.vue
└── vite.config.js
```

## Step 2: Declare Your Tool in plugin.txt

In your plugin's `plugin.txt` file, declare the custom tool:

```cosmos
TOOL YOURCUSTOM "Your Custom Tool Title"
  INLINE_URL main.js
  ICON mdi-YOURCUSTOM
```

The ICON can use MDI icons defined by the [Material Design Icon Library](https://pictogrammers.com/library/mdi/).

## Step 3: Configure Your Build Process

### Set Up package.json

Ensure your `package.json` includes the necessary build script:

```json
{
  "scripts": {
    "build": "vite build"
  },
  "dependencies": {
    "@openc3/vue-common": "latest"
  },
  "devDependencies": {
    "vite": "latest"
  }
}
```

### Update Your Rakefile

Ensure your `Rakefile` is configured to run the build script in its `:build` task:

_(This should happen automatically if you use our code generators mentioned above.)_

```ruby
task :build do
  # ...

  # Build the tool and gem using sh built into Rake:
  # https://rubydoc.info/gems/rake/FileUtils#sh-instance_method
  sh('pnpm', 'run', 'build')

  # ...
end
```

## Step 4: Create Your Tool

If it doesn't exist already, create a Vue component file in the `src` directory, following the naming convention: `src/tools/your-plugin/your-plugin.vue`.

```html
<template>
  <!-- Your tool's HTML structure goes here -->
</template>

<script>
  export default {
    data() {
      return {
        // Reactive data items
      };
    },
  };
</script>
<style scoped>
  /* Tool-specific styles */
</style>
```

## Step 5: Develop Your Tool

This is where you'll design the actual layout and functionality of your tool. Follow [Vue.js documentation](https://vuejs.org/guide/introduction) for best practices on Front-End development for Vue.js development.

### Set the Title and Menus

Call `useToolHeader` in `setup()` or `created()` with your tool's title and menus. COSMOS draws them for you, either at the top of the window or above your tool when there's more than one on the page. Each option can be a value, a ref, or a function that returns the current value.

```javascript
import { useToolHeader } from "@openc3/vue-common/composables";

export default {
  data() {
    return {
      title: "My Tool",
      menus: [
        {
          label: "File",
          items: [
            {
              label: "Reset",
              icon: "mdi-refresh",
              command: () => this.reset(),
            },
          ],
        },
      ],
    };
  },
  created() {
    useToolHeader({ title: () => this.title, menus: () => this.menus });
  },
};
```

The `<top-bar>` component from `@openc3/vue-common/components` still works and does the same thing.

### Sharing the Page With Other Tools

Users can show [several tools side by side](../tools/multiple-tools.md). To let yours share the page, create its lifecycles with `createToolLifecycles` and export a function from `router.js` that creates the router:

```javascript
// src/main.js
import App from "./App.vue";
import createRouter from "./router";
import { createToolLifecycles } from "@openc3/vue-common/plugins";

export const { bootstrap, mount, unmount } = createToolLifecycles({
  component: App,
  createRouter,
});
```

```javascript
// src/router.js
import { createRouter } from "vue-router";

const routes = [
  // Your tool's routes
];

export default function createToolRouter(history) {
  return createRouter({ history, routes });
}
```

A tool that doesn't do this still works, but COSMOS loads it in a frame when it's opened next to another tool.

Your tool can be on the page twice, and other tools can be next to it, so:

- Find elements with template refs instead of `document.getElementById` or `document.querySelector`.
- Size your tool with `var(--openc3-tool-height, calc(100vh - 150px))` instead of `100vh` alone. COSMOS sets `--openc3-tool-height` when your tool is in a pane. It also sends the window a `resize` event when the pane changes size.
- In keyboard handlers on `window` or `document`, return early unless `useToolPane().isActive()` is true. `useToolPane` is in `@openc3/vue-common/composables`, and is also called in `setup()` or `created()`.

## Step 6: Configure Your Build Output

Ensure your `vite.config.js` file is configured to properly build your tool. COSMOS loads tools as ES modules, so the output `format` must be `'es'`. The packages COSMOS shares between tools are `external` and resolve through the COSMOS import map, so your tool uses the copy COSMOS loads instead of bundling its own: `single-spa`, and the COSMOS runtime your tool is built against (see [Runtimes](#runtimes)): `vue`, `vuetify`, `vue-router`, `pinia`, and the plugin API of `@openc3/js-common` (`services`, `utils`) and `@openc3/vue-common` (`components`, `composables`, `icons`, `plugins`, `util`, `widgets`). Anything else you import from them, such as `@openc3/vue-common/styles`, is bundled into your tool. `entryCssPlugin` loads the CSS your tool imports, since a tool has no `index.html` of its own. It also sets Vite's `base` to `'./'` (unless you set one), so the chunks and CSS your tool loads on demand are fetched from your tool's folder rather than the site root. `runtimeManifestPlugin` records the runtime your tool is built against, so COSMOS keeps serving it that runtime ([Which runtime a plugin uses](frontend-architecture.md#which-runtime-a-plugin-uses)):

```javascript
import { defineConfig } from "vite";
import vue from "@vitejs/plugin-vue";
import { devServerPlugin } from '@openc3/js-common/viteDevServerPlugin'
import { entryCssPlugin } from '@openc3/js-common/viteEntryCssPlugin'
import { runtimeManifestPlugin } from '@openc3/js-common/viteRuntimePlugin'

const DEFAULT_EXTENSIONS = [".mjs", ".js", ".ts", ".jsx", ".tsx", ".json"];

export default defineConfig((options) => {
  return {
    build: {
      outDir: 'tools/your-tool',
      emptyOutDir: true,
      rolldownOptions: {
        input: 'src/main.js',
        output: {
          format: 'es',
          ...
        },
        external: [
          'single-spa',
          'vue',
          'pinia',
          'vue-router',
          'vuetify',
          /^@openc3\/(js-common\/(services|utils)|vue-common\/(components|composables|icons|plugins|util|widgets))$/,
        ],
        preserveEntrySignatures: 'strict',
      },
    },
    server: {
      port: 2999,
    },
    plugins: [
      ...
      entryCssPlugin(),
      runtimeManifestPlugin(),
      devServerPlugin(options),
    ],
    resolve: {
     ...
    },
    define: {
      __BASE_URL__: JSON.stringify('/tools/severeweather'),
    }
  }
})
```

### Runtimes

The shared packages COSMOS serves to tools and widgets form a runtime, named `vue<major>-vuetify<major>-v<n>` for the Vue and Vuetify major versions it holds and its version (COSMOS 8.0 serves `vue3-vuetify3-v1`). Within a runtime, COSMOS only makes backwards compatible changes: new exports, components, props and fixes. A breaking change creates a new runtime, so a tool built against a runtime keeps working on later versions of COSMOS that serve it. A new Vue or Vuetify major starts a new name (`vue3-vuetify4-v1`). Any other breaking change, such as removing or changing something a plugin can use from `@openc3/js-common` or `@openc3/vue-common`, increments the version (`vue3-vuetify3-v2`).

Only the plugin API listed above is part of the runtime. The other `@openc3/vue-common` exports (`tools/admin`, `tools/base`, `tools/calendar`, `tools/scriptrunner` and `tools/versionhistory`) are internal to COSMOS's own tools and can change in any release, so a plugin that imports them bundles its own copy.

A tool built against a newer COSMOS can use exports an older COSMOS with the same runtime doesn't have yet. Install it on a COSMOS at least as new as the one you built it with.

See [Frontend Architecture](frontend-architecture.md) for how COSMOS loads tools and serves runtimes.

## Step 7: Build and Deploy Your Plugin

In order to build a tool, a container containing `node` and `pnpm` is necessary.

<Tabs groupId="platform">
<TabItem value="linux" label="Linux / macOS">

```bash
% docker run -it -v `pwd`:/openc3/local:z -w /openc3/local openc3inc/openc3-node sh
/openc3/local $ pnpm install
/openc3/local $ rake build
```

</TabItem>

<TabItem value="windows" label="Windows">

```bash
docker run -it -v %cd%:/openc3/local -w /openc3/local openc3inc/openc3-node sh
/openc3/local $ pnpm install
/openc3/local $ rake build
```

</TabItem>
</Tabs>

Notes:

- The `openc3-node` container is currently missing the `openc3` gem, so the gem validation will fail. This does not impact tool development.
- The `openc3-node` container may need to be run as `root` so that `pnpm` has the permissions to create `node_modules` in the host tool directory.
- If you are behind a firewall/proxy, the `NODE_EXTRA_CA_CERTS` in the container may need to be set for `pnpm` to work. The `Error: self-signed certificate in certificate chain error` signifies the need for this env variable.

## Step 8: Install your Tool to COSMOS

From the Admin Console, browse for the newly creating `.gem` file containing your Tool plugin, and install it. After installation and refresh, you should see your tool appear on the left side navigation bar as a new Tool within COSMOS.

## Step 9: Enable Hot-Reloads for Fast Development

1.  Install the tool's dependencies from your plugin directory (skip this if you already ran `pnpm install` in Step 7)

```bash
your-plugin % pnpm install
```

1.  Serve your tool locally from your plugin directory

```bash
your-plugin % pnpm serve
```

1.  Set the [single SPA](https://single-spa.js.org/) override for the application

    Visit localhost:2900 and Right-click 'Inspect'<br/>
    In the console paste:

```javascript
localStorage.setItem("devtools", true);
```

    Refresh and you should see `{...}` in the bottom right<br/>
    Click the Default button next to the application (@openc3/tool-your-plugin)<br/>
    Paste in the development path which is dependent on the port that is defined in the `vite.config.js` under `server.port`:

        http://localhost:2999/tools/your-plugin/main.js

1.  Refresh the page and you should see your local copy of the application. If you dynamically add code (like `console.log`) the pnpm window should re-compile and the browser should refresh displaying your new code. It is highly recommended to get familiar with your browser's [development tools](https://developer.chrome.com/docs/devtools/overview/) if you plan to do frontend development.

The possibilities with custom tools are limitless!
