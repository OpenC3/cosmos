---
sidebar_position: 4
title: Upgrading
description: How to upgrade and migrate COSMOS
sidebar_custom_props:
  myEmoji: ⬆️
---

## COSMOS Upgrades

OpenC3 releases new versions of COSMOS on a monthly or better cadence. This is done for several reasons: to incorporate new features, fix existing bugs, update dependencies, and close CVEs. We extensively test each release at both the unit level, API level, and system level using Playwright against a deployed COSMOS. Thus we recommend upgrading COSMOS as quickly as possible when new releases become available. While COSMOS itself is tested extensively, we obviously can not test against customer plugins and custom deployments. We recommend having another installation of COSMOS which you can upgrade with your own plugins and verify functionality before upgrading your production environment.

COSMOS is released as Docker containers. Since we're using Docker containers and volumes we can simply stop the existing COSMOS application, apply the upgrade, and run the new release.

:::info[Release Notes]
Always check the release notes associated with the release on the [releases](https://github.com/OpenC3/cosmos/releases) page. Sometimes there are migration notes. When upgrading older versions, be sure to upgrade first to 5.13.0, then to 6.0.0, and then to the latest 7.x release. See [Upgrade Migration Process](/docs/getting-started/upgrading#upgrade-migration-process) for more information.
:::

:::warning[Script control messages are now signed]
Script Runner control messages (stop, pause, debug, etc.) are now signed with a per-script key, and the wire format changed with no backward-compatibility shim. COSMOS Core users who stop and start COSMOS (`./openc3.sh stop` then `run`, or `docker compose down` then `up`) are unaffected. Helm users do a rolling upgrade, so make sure **no scripts are running during `helm upgrade`**. A script that is still running across the upgrade will not respond to stop, pause, or other control commands from the new version.
:::

This example assumes an existing COSMOS project at `cosmos-project`. This should first be performed on a non-production machine that has the same set of plugins as your production system.

1. Stop the current COSMOS application

<Tabs groupId="platform">
<TabItem value="linux" label="Linux">
  ```sh
  cosmos-project % ./openc3.sh stop
  ```
</TabItem>
<TabItem value="windows" label="Windows">
  ```batch
  C:\cosmos-project> openc3.bat stop
  ```
</TabItem>
</Tabs>

:::info[Upgrade is new since v6.7.0]
Before version 6.7.0 the COSMOS cli did not have an upgrade option. If you are on a version prior to COSMOS 6.10.1, simply check out the latest version of the upgrade script.

<Tabs groupId="platform">
<TabItem value="linux" label="Linux">
  ```sh
  cosmos-project % git checkout main -- openc3.sh scripts/linux/openc3_upgrade.sh
  ```
</TabItem>
<TabItem value="windows" label="Windows">
  ```batch
  C:\cosmos-project> git checkout main -- openc3.bat scripts/windows/openc3_upgrade.bat
  ```
</TabItem>
</Tabs>

You can also manually download the [`openc3_upgrade.sh`](https://github.com/OpenC3/cosmos-project/blob/main/scripts/linux/openc3_upgrade.sh) or [`openc3_upgrade.bat`](https://github.com/OpenC3/cosmos-project/blob/main/scripts/windows/openc3_upgrade.bat) script and put it in the `scripts/linux` or `scripts/windows` directory of your COSMOS project.

For step by step instructions see our [COSMOS Upgrade](https://youtu.be/Z3o1RACKE74?si=ngoo9tmrmB2O2OgC) video on our [YouTube Channel](https://www.youtube.com/@openc3).
:::

:::warning[Enterprise: one-time step when upgrading from before 7.7.0]
Upgrade scripts before 7.7.0 fetch Enterprise releases from a private GitHub repository instead of `repos.openc3.com`, so `git fetch cosmos` fails. This applies to Enterprise projects and to Core projects [upgrading to Enterprise](#upgrading-from-cosmos-core-to-cosmos-enterprise). Run this once in your project, then upgrade as usual:

```sh
git config url.https://repos.openc3.com/OpenC3/cosmos-enterprise-project.git.insteadOf https://github.com/OpenC3/cosmos-enterprise-project.git
```

The upgrade then fetches from `repos.openc3.com` and switches the `cosmos` remote to it, so later upgrades need nothing extra. From 7.7.0 the upgrade script keeps a `cosmos` remote you set yourself, such as a mirror, unless it is the official URL of the other edition. Upgrading from Core to Enterprise replaces it with `repos.openc3.com`, since a Core remote serves Core releases with the same tag names.

To fetch Enterprise from your own mirror instead, skip the command above: `insteadOf` rules don't chain, so the old URL would still go to `repos.openc3.com`. Replace `MIRROR_URL` with your mirror's URL and run both of these, which send the old GitHub URL and `repos.openc3.com` to your mirror:

```sh
git config --add url.MIRROR_URL.insteadOf https://github.com/OpenC3/cosmos-enterprise-project.git
git config --add url.MIRROR_URL.insteadOf https://repos.openc3.com/OpenC3/cosmos-enterprise-project.git
```

:::
&nbsp;
&nbsp;

2. Apply the upgrade to version vX.Y.Z (e.g. v6.10.3). Note the 'v' because this is a git tag.

<Tabs groupId="platform">
<TabItem value="linux" label="Linux">
  ```sh
  cosmos-project % ./openc3.sh upgrade vX.Y.Z
  ```
</TabItem>
<TabItem value="windows" label="Windows">
  ```batch
  C:\cosmos-project> openc3.bat upgrade vX.Y.Z
  ```
</TabItem>
</Tabs>

The upgrade runs the upgrade script from the version you're installing, then makes every COSMOS file in your project match that release. It leaves your own files alone: `plugins/`, `custom/`, `compose.override.yaml` and `.env.local`. Any edits you made to COSMOS files such as `compose.yaml`, `.env` or `compose.override.example.yaml` are replaced, which is why customizations belong in [`compose.override.yaml`](/docs/configuration/compose) and [`.env.local`](/docs/configuration/environment#envlocal). Add `--preview` to see the changes without applying them.

:::warning[Upgrading from 7.3.0 through 7.5.1 deletes compose.override.yaml]
Releases 7.3.0 through 7.5.1 shipped the example override as `compose.override.yaml` itself. Later releases ship it as `compose.override.example.yaml` so that `compose.override.yaml` is only ever yours. The upgrade script in those older releases doesn't skip `compose.override.yaml`, so the first upgrade past 7.5.1 deletes it. If you edited and committed it, restore it before committing the upgrade:

```sh
git checkout HEAD -- compose.override.yaml
```

If you never edited it, there's nothing to restore. Later upgrades leave the file alone.
:::

When a release moves a setting out of a file the upgrade replaces, the upgrade carries your value forward before replacing the file and prints anything you still need to do, marked `ACTION NEEDED`. With `--preview` it only reports. For example, COSMOS Enterprise 7.6.0 builds Grafana's `grafana.ini` and data source into its image: the upgrade moves a changed Grafana client secret into `.env.local` and prints other changed Grafana settings as lines for `compose.override.yaml`. Upgrade scripts from 7.5.1 and earlier don't run this step, so the first `openc3.sh run` after the upgrade runs it instead.

3. Run the new COSMOS version

<Tabs groupId="platform">
<TabItem value="linux" label="Linux">
  ```sh
  cosmos-project % ./openc3.sh run
  ```
</TabItem>
<TabItem value="windows" label="Windows">
  ```batch
  C:\cosmos-project> openc3.bat run
  ```
</TabItem>
</Tabs>

4. Test the new COSMOS version. Ensure your plugins start without errors. Verify you can graph or export data from before the upgrade. Perhaps run some of your scripts in disconnect mode.

5. Commit the changes to the project

<Tabs groupId="platform">
<TabItem value="linux" label="Linux">
  ```sh
  cosmos-project % git add .
  cosmos-project % git commit -m "Upgrade to vX.Y.Z"
  ```
</TabItem>
<TabItem value="windows" label="Windows">
  ```batch
  C:\cosmos-project> git add .
  C:\cosmos-project> git commit -m "Upgrade to vX.Y.Z"
  ```
</TabItem>
</Tabs>

6. Update the production system by stopping, pulling the new changes, and starting.

### Upgrade Migration Process

COSMOS doesn't use strict [semantic versioning](https://semver.org/) for our releases. Our major releases (5.0.0, 6.0.0, etc) are for major architectural changes and backward incompatibilities. Minor releases (6.1.0, 6.2.0, etc) add functionality but can also modify our configuration files. Thus certain minor releases are more important than others when skipping releases.

The following table identifies key release milestones which changed the COSMOS project configuration files (.env, compose.yaml, traefik, etc).

Versions 5.13.0 and 6.0.0 _REQUIRE_ a stop to evaluate the upgrade. Thus if you're currently at 5.9.0 you must first upgrade to 5.13.0, then 6.0.0, then to the latest.

| Version                                                             | Summary                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| :------------------------------------------------------------------ | :----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| \*[5.13.0](https://github.com/OpenC3/cosmos/releases/tag/v5.13.0)\* | Breaking change to non-root containers and renamed minio volume. Requires running the [Core migration shell script](https://github.com/OpenC3/cosmos-project/blob/v5.13.0.0/migrate_5_12_to_5_13.sh) / [Core migration batch file](https://github.com/OpenC3/cosmos-project/blob/v5.13.0.0/migrate_5_12_to_5_13.bat) or [Enterprise migration shell script](https://repos.openc3.com/OpenC3/cosmos-enterprise-project/src/tag/v5.13.0.0/migrate_5_12_to_5_13_enterprise.sh) / [Enterprise migration batch file](https://repos.openc3.com/OpenC3/cosmos-enterprise-project/src/tag/v5.13.0.0/migrate_5_12_to_5_13_enterprise.bat) to preserve previous data.<br/><br/>NOTE: Read the script! The You must set `GITHUB_PAT` in Enterprise or simply comment out the lines with `GITHUB_PAT`. |
| [5.15.0](https://github.com/OpenC3/cosmos/releases/tag/v5.15.0)     | The internal Traefik port was changed to 2900 to match our standard external port and to better support unprivileged runtime environments.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 |
| \*[6.0.0](https://github.com/OpenC3/cosmos/releases/tag/v6.0.0)\*   | Upgrade to Vue 3 and Vuetify 3 requires custom GUI tools to follow the [COSMOS 6 migration guide](upgrading#migrating-from-cosmos-5-to-cosmos-6).                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| [6.1.0](https://github.com/OpenC3/cosmos/releases/tag/v6.1.0)       | Changed from ActionCable to AnyCable. We also broke apart the COSMOS helm charts from a single chart to 3 charts.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| [7.0.0](https://github.com/OpenC3/cosmos/releases/tag/v7.0.0)       | Added a new time series database (TSDB) container. Switched from MINIO to versitygw and renamed the container from openc3-bucket to openc3-buckets. Running the migration script is required. See [MINIO to Versitygw Migration](/docs/getting-started/upgrading#minio-to-versitygw-migration). Once COSMOS 7 is running the [TSDB Migration](https://github.com/OpenC3/openc3-cosmos-tsdb-migration) plugin (also on the [OpenC3 Store](https://store.openc3.com/cosmos_plugins/21)) is required to move data from existing bin files to the new TSDB.<br/><br/>NOTE: Due to QuestDB issues in 7.0.0, upgrade directly to the latest 7.x release rather than stopping at 7.0.0. The migration applies to any 6.x to 7.x upgrade.                                                          |

:::warning[Downgrades]
Downgrades are not necessarily supported. When upgrading COSMOS we need to upgrade databases and sometimes migrate internal data structures. While we perform a full regression test on every release, we recommend upgrading an individual machine with your specific plugins and do local testing before rolling out the upgrade to your production system.

In general, patch releases (x.y.Z) can be downgraded, minor releases (x.Y.z) _might_ be able to be downgraded and major releases (X.y.z) are NOT able to be downgraded.
:::

## Upgrading from COSMOS Core to COSMOS Enterprise

Going from COSMOS Core (open source) to COSMOS Enterprise (OpenC3 customer) is a straight forward process that will preserve all your data collected by COSMOS Core.

First ensure you are on the latest version of the Core project by following the upgrade steps above. Next follow the [Enterprise Project README](https://repos.openc3.com/OpenC3/cosmos-enterprise-project/src/branch/main/README.md) to set up your Personal Access Token (this assumes you've already been given access to the project by the OpenC3 team). Finally simply run the upgrade script with the word `enterprise-` before the version.

For example:

1. You previously cloned `cosmos-project`

2. From your current `cosmos-project` directory, stop the current COSMOS application

```sh
openc3.sh stop
```

3. Upgrade to the latest version of COSMOS Core

```sh
git checkout main -- openc3.sh scripts/linux/openc3_upgrade.sh
openc3.sh upgrade v6.10.3
```

4. Start, test and verify functionality

```sh
openc3.sh run
```

5. Stop the current COSMOS application and commit your changes

```sh
openc3.sh stop
git add .
git commit -m "Upgrade to vX.Y.Z"
```

6. Upgrade to Enterprise (assumes PAT has been created)

If your Core project is on a version before 7.7.0, its upgrade script fetches Enterprise releases from a private GitHub repository, so first run the [one-time step](#cosmos-upgrades) above (or the mirror rules, if you use a mirror):

```sh
git config url.https://repos.openc3.com/OpenC3/cosmos-enterprise-project.git.insteadOf https://github.com/OpenC3/cosmos-enterprise-project.git
```

Then upgrade:

```sh
openc3.sh upgrade enterprise-v6.10.3
```

7. Start, test and verify functionality. Note your browser may cache COSMOS Core. If you're not seeing Enterprise tools wait a minute and refresh your browser.

```sh
openc3.sh run
```

8. Commit your changes

```sh
git add .
git commit -m "Upgrade to Enterprise vX.Y.Z"
```

## Migrating From COSMOS 7 to COSMOS 8

### Original COSMOS Naming Is Removed

COSMOS 8 removes the compatibility layer for the original COSMOS naming. Update custom plugins, targets, and scripts:

- `Cosmos::` constants (such as `Cosmos::TestSuite`) are now `OpenC3::`. Scripts that subclass `Cosmos::Suite` or `Cosmos::TestSuite` are no longer detected as suites.
- `require 'cosmos'` and `require 'cosmos/...'` are now `require 'openc3'` and `require 'openc3/...'`. The `cosmos.rb` and `cosmosc2.rb` files are removed.
- `ENV['COSMOS_SCOPE']` is removed. Use `ENV['OPENC3_SCOPE']`.

### Custom Tools, Widgets and Panels Are ES Modules

COSMOS 8 loads tools, widgets and Dashboards panels as native ES modules through [es-module-shims](https://github.com/guybedford/es-module-shims) instead of SystemJS. SystemJS is no longer on the page, so a plugin built for COSMOS 7 must be rebuilt before it will load. The shared packages (`vue`, `vuetify`, `vue-router`, `pinia` and `single-spa`) are still `external` and resolve through the COSMOS import map. `vuex` is no longer provided; use `pinia`.

COSMOS 8 also serves the plugin API of `@openc3/js-common` and `@openc3/vue-common` through the import map, as part of a versioned runtime with `vue` and `vuetify` (see [Runtimes](../guides/custom-tools.md#runtimes)). Plugins should list them as external instead of bundling a copy, which makes a widget a few kilobytes instead of about 1.8 MB. COSMOS keeps changes within a runtime backwards compatible, so a plugin built against it keeps working on later releases.

[Frontend Architecture](../guides/frontend-architecture.md#upgrading-cosmos-7-plugins) walks through the upgrade with example configs and a troubleshooting table. In short, update the `vite.config.js` of each plugin, then rebuild and reinstall it:

- **Vite 8:** COSMOS builds with Vite 8, which bundles with Rolldown instead of Rollup. Set `vite` to `^8.4.4` in `package.json` (Vite 8 needs Node.js 20.19+ or 22.12+) and rename `build.rollupOptions` to `build.rolldownOptions`.
- **Tools:** change `format: 'systemjs'` to `format: 'es'` in `build.rolldownOptions.output`, and add `entryCssPlugin()` to `plugins` (`import { entryCssPlugin } from '@openc3/js-common/viteEntryCssPlugin'`). Without it, CSS imported by your tool's entry is not loaded, and lazy-loaded chunks are requested from the site root and fail with 404 errors. If your config sets `base`, it must be your tool's folder (`/tools/<tool>/`) or `'./'`. See [Custom Tools](../guides/custom-tools.md#step-6-configure-your-build-output).
- **Widgets:** change `formats: ['umd']` to `formats: ['es']`, remove `name`, set `fileName: () => 'YourcustomWidget.js'`, and add `output: { codeSplitting: false }` to `build.rolldownOptions` so the widget builds to that one file. COSMOS now loads `tools/widgets/YourcustomWidget/YourcustomWidget.js` instead of `YourcustomWidget.umd.min.js`. See [Custom Widgets](../guides/custom-widgets.md#step-6-configure-your-build-output).
- **Panels:** change `formats: ['system']` to `formats: ['es']` and add `output: { codeSplitting: false }` to `build.rolldownOptions`.
- **All plugins:** add `/^@openc3\/(js-common\/(services|utils)|vue-common\/(components|composables|icons|plugins|util|widgets))$/` to `build.rolldownOptions.external`. Imports of anything else from these packages are still bundled, except `@openc3/vue-common/styles`, which COSMOS provides. Also add `runtimeManifestPlugin({ runtime: 'vue3-vuetify3-v1' })` to `plugins` (`import { runtimeManifestPlugin } from '@openc3/js-common/viteRuntimePlugin'`), which records the runtime the plugin is built against. **COSMOS 8 doesn't install a tool, widget or panel that has no runtime.**

#### Vuetify 3 and Vuetify 4

The COSMOS 8 UI uses Vuetify 4. Your plugins can stay on Vuetify 3, because COSMOS 8 serves both versions and keeps their styles apart:

- **To stay on Vuetify 3:** set `"@openc3/vue-common": "8.0.0-vuetify3-v1"` in `package.json` (an exact version, without `^`), name the `vue3-vuetify3-v1` runtime as above, and rebuild. Your components don't need to change for Vuetify.
- **To move to Vuetify 4:** name the `vue3-vuetify4-v1` runtime, set `vuetify` to `^4.4.2`, and follow [Vuetify's upgrade guide](https://vuetifyjs.com/en/getting-started/upgrade-guide/).

COSMOS supports both for all of COSMOS 8. COSMOS 9 will probably drop Vuetify 3. See [Choose a runtime](../guides/frontend-architecture.md#3-choose-a-runtime).

A plugin's own CSS applies to the whole page. Global rules for Vuetify's classes (such as `.v-btn`) that a COSMOS 7 plugin added can now also change the Vuetify 4 UI, so scope them to your plugin.

#### Other changes

Code that called `System.import()` should call `importShim()` instead, so the shared packages resolve through the import map. Import map overrides (`localStorage.setItem('devtools', true)`) work as before.

COSMOS no longer processes the JavaScript (`.js`) files of tools and widgets with [ERB](../configuration/format.md#erb) when a plugin is installed, because bundled libraries can contain text that looks like ERB tags. If your tool or widget used ERB in a `.js` file (for example `<%= tool_name %>`), move that value into a non-JavaScript file, such as `index.html` or a JSON file the tool loads. Other tool files are still processed with ERB unless you use [DISABLE_ERB](../configuration/plugins.md#disable_erb-2).

### Supported Browsers

COSMOS 8 needs Chrome or Edge 120, Firefox 121, or Safari 17.2, or later (all from December 2023). COSMOS shows a warning in older versions.

## Migrating From COSMOS 6 to COSMOS 7

We removed and deprecated a number of [API methods](../guides/scripting-api#migration-from-cosmos-v6-to-v7) in COSMOS 7.

### Passwords

If you are using COSMOS Enterprise, you can skip this section. COSOMS 7 Core introduces some security enhancements around the handling of the user password.

First, we have switched the password hashing algorithm from SHA-256 to the industry standard argon2id. Before you can log in using COSMOS 7, you need to migrate the stored password hash used for user authentication. To do this, with Redis running, set the `OPENC3_API_PASSWORD` environment variable to your current password and run `openc3.sh cli migratepassword`. You can do this at any point of the upgrade process while COSMOS is running (e.g. either before tearing down COSMOS 6 or after starting up COSMOS 7).

Second, the JSON API no longer accepts plaintext passwords. You must instead use a session token. Please see the note at the bottom of our [JSON API documentation](../development/json-api#further-debugging) for how to acquire a session token for the API.

### MINIO to Versitygw Migration

COSMOS 7 uses [Versity Gateway (versitygw)](https://github.com/versity/versitygw) as the S3-compatible storage backend. Versitygw uses a POSIX filesystem backend rather than MINIO's internal object format, so existing data must be migrated via the S3 API. A migration script is provided at [`scripts/linux/openc3_migrate_s3.sh`](https://github.com/OpenC3/cosmos/blob/main/scripts/linux/openc3_migrate_s3.sh) that handles this automatically. The script runs the MINIO client (`mc`) via Docker, so no local installation is required.

#### Migration Script Commands

| Command   | Description                                        |
| :-------- | :------------------------------------------------- |
| `start`   | Start temporary containers needed for migration    |
| `migrate` | Mirror data from MINIO to versitygw (idempotent)   |
| `status`  | Check migration status and compare bucket contents |
| `stop`    | Stop and remove temporary migration containers     |
| `help`    | Show usage information                             |

The script is **idempotent** — it uses `mc mirror --preserve` which only copies new or changed files, making it safe to run multiple times. This enables incremental syncing to minimize downtime.

#### Recommended Migration Workflow

**Option A: Pre-Migration (Recommended - Minimizes Downtime)**

Migrate your data while COSMOS 6 is still running, then upgrade:

```bash
# 1. While COSMOS 6 is running, pull the migration script from COSMOS 7
curl -O https://raw.githubusercontent.com/OpenC3/cosmos/main/scripts/linux/openc3_migrate_s3.sh
chmod +x openc3_migrate_s3.sh

# 2. Run the migration (COSMOS 6 MINIO -> temporary versitygw container)
./openc3_migrate_s3.sh migrate
./openc3_migrate_s3.sh status
./openc3_migrate_s3.sh stop

# 3. Stop COSMOS 6
./openc3.sh stop

# 4. Rerun the migration (only copies new files since the previous migration)
./openc3_migrate_s3.sh migrate
./openc3_migrate_s3.sh status
./openc3_migrate_s3.sh stop

# 5. Upgrade to COSMOS 7+ and start
./openc3.sh upgrade v7.x.y  # Use the latest COSMOS 7 release
./openc3.sh run
```

**Option B: Post-Migration**

Stop COSMOS 6 first, then migrate after upgrading:

```bash
# 1. Stop COSMOS 6
./openc3.sh stop

# 2. Upgrade to COSMOS 7+ and start (versitygw will be running)
./openc3.sh upgrade v7.x.y  # Use the latest COSMOS 7 release
./openc3.sh run

# 3. Pull the migration script from COSMOS 7
curl -O https://raw.githubusercontent.com/OpenC3/cosmos/main/scripts/linux/openc3_migrate_s3.sh
chmod +x openc3_migrate_s3.sh

# 4. Migrate all data from old COSMOS 6 MINIO volume to the running versitygw
./openc3_migrate_s3.sh migrate

# 5. Verify your data migrated correctly
./openc3_migrate_s3.sh status
./openc3_migrate_s3.sh stop
```

#### Custom Credentials

If you customized your bucket credentials in your `.env` file, pass them as environment variables:

```bash
# COSMOS 6 MINIO credentials (check your old .env file)
MINIO_ROOT_USER=your_user MINIO_ROOT_PASSWORD=your_pass ./scripts/linux/openc3_migrate_s3.sh migrate

# COSMOS 7 versitygw credentials (check your current .env file)
OPENC3_BUCKET_USERNAME=your_user OPENC3_BUCKET_PASSWORD=your_pass ./scripts/linux/openc3_migrate_s3.sh migrate
```

| Variable                 | Description                          | Default                                    |
| :----------------------- | :----------------------------------- | :----------------------------------------- |
| `OLD_VOLUME`             | Full source MINIO volume name        | auto-detected                              |
| `NEW_VOLUME`             | Full destination versitygw volume    | auto-detected                              |
| `MINIO_ROOT_USER`        | MINIO access key (COSMOS 6 source)   | `openc3minio`                              |
| `MINIO_ROOT_PASSWORD`    | MINIO secret key (COSMOS 6 source)   | `openc3miniopassword`                      |
| `OPENC3_BUCKET_USERNAME` | versitygw access key (COSMOS 7 dest) | `openc3bucket`                             |
| `OPENC3_BUCKET_PASSWORD` | versitygw secret key (COSMOS 7 dest) | `openc3bucketpassword`                     |
| `MC_IMAGE`               | COSMOS 6 init image used to run `mc` | `ghcr.io/openc3/openc3-cosmos-init:6.10.4` |

:::info[Offline / Air-Gapped Systems]
The script runs `mc` from a COSMOS 6 init image, which it pulls from `ghcr.io` by default. If your system can't reach `ghcr.io`, set `MC_IMAGE` to the COSMOS 6 init image you already have locally (Core `openc3-cosmos-init` or Enterprise `openc3-cosmos-enterprise-init`):

```bash
# Find the init image available locally
docker images | grep init

# Use it for the migration
MC_IMAGE=my-registry.example.com/openc3inc/openc3-cosmos-init:6.10.4 ./openc3_migrate_s3.sh migrate
```

On Windows, run `set MC_IMAGE=...` before running `openc3_migrate_s3.bat`.
:::

:::tip[Docker Compose Volume Prefixes]
The migration script automatically detects Docker Compose project prefixes. For example, if your volumes are named `cosmos_openc3-bucket-v` instead of `openc3-bucket-v`, the script handles this without additional configuration. If more than one matching volume exists, the script asks which one to use. You can also set the `OLD_VOLUME` and `NEW_VOLUME` environment variables. They must be set together, as full volume names (e.g. `OLD_VOLUME=cosmos_openc3-bucket-v NEW_VOLUME=cosmos_openc3-object-v`), and are used exactly as given.
:::

After verifying COSMOS 7 works correctly, you can remove the old COSMOS 6 MINIO volume:

```bash
docker volume ls | grep openc3-bucket  # Find the openc3-bucket volume
local     cosmos-enterprise-project_openc3-bucket-v
docker volume rm cosmos-enterprise-project_openc3-bucket-v
```

### Migrating COSMOS Decom Bin Files to TSDB

Now that you've migrated the binary files from Minio to Versitygw you need to ingest this data into the new Time Series Database (TSDB). Install the [TSDB Migration](https://github.com/OpenC3/openc3-cosmos-tsdb-migration) plugin from the OpenC3 Store by clicking Browse Plugins from the Admin Console and searching for TSDB. You can get more information about the configuration parameters from the TSDB Migration [README](https://github.com/OpenC3/openc3-cosmos-tsdb-migration).

You will notice CmdTlmServer log messages indicating that the Decom log files are being processed:

```json
{"time":"1774626658233033984","@timestamp":"2026-03-27T15:50:58.233034Z","level":"INFO","microservice_name":"DEFAULT__USER__TSDB-MIGRATION-MICROSERVICE","container_name":"47c6c5a1cc82","message":"Completed: DEFAULT/decom_logs/tlm/INST/20260327/20260327145450822594000__20260327150500322594000__DEFAULT__INST__ALL__rt__decom.bin.gz - 14754 packets (total: 28036 packets, 15 files)","type":"log"}
...
{"time":"1774626662373466880","@timestamp":"2026-03-27T15:51:02.373467Z","level":"INFO","microservice_name":"DEFAULT__USER__TSDB-MIGRATION-MICROSERVICE","container_name":"47c6c5a1cc82","message":"Migration complete! Files: 16, Packets: 42452, Errors: 0","type":"log"}
```

Each file is moved out of `decom_logs` as it completes: to `processed/decom_logs/` when it ingested cleanly, or to `error/decom_logs/` when any row was dropped. The final `Migration complete!` message reports how many files hit errors. A non-zero `Errors` count means the files under `error/` did not fully migrate, so check the log messages above it for the cause before deleting them. Since the migration only lists files still under `decom_logs`, moving a file back from `error/` to its original path lets it be retried after the underlying problem is fixed.

At this point you should be able to use any COSMOS applications that access the streaming API to ensure the data has been migrated. Open Telemetry Grapher or Data Extractor and either graph or extract historical data and verify the contents.

If you change a command or telemetry definition after migrating, see [Packet Structure Changes](/docs/guides/packet-structure-changes) for how COSMOS reconciles the TSDB table schema and what happens to the data already stored.

Once the data has been verified you can remove the imported data using Bucket Explorer. Navigate to the `logs` bucket and remove the `processed`, `error`, `reduced_minute_logs`, `reduced_hour_logs`, `reduced_day_logs` directories using the Trash icon.

![Bucket Explorer](/img/upgrading/bucket_explorer.png)

The migration microservice idles once it finishes so COSMOS doesn't restart it. After you've verified the data, uninstall the TSDB Migration plugin from the Admin Console since it has nothing left to do.

### COSMOS Configuration Changes

#### Removed

- **`rubysloc` CLI command** — The `./openc3.sh cli rubysloc` command has been removed. Use external tools for line counting if needed.
- **`LOG_RAW`** — Previously deprecated in favor of `LOG_STREAM`. Now fully removed. Replace any `LOG_RAW` usage with [`LOG_STREAM`](../configuration/plugins.md).
- **Reducer microservices** — All reduced data microservices (REDUCED_MINUTE, REDUCED_HOUR, REDUCED_DAY) have been removed. Reduced data is now handled by QuestDB using `SAMPLE BY` queries. You can safely delete all REDUCED_MINUTE, REDUCED_HOUR, and REDUCED_DAY data once you perform the TSDB Migration (see above).

#### Deprecated Keywords (Silently Ignored)

The following target configuration keywords are silently ignored during parsing and can be safely removed from your plugin configuration files:

| Deprecated Keyword               | Replacement              |
| :------------------------------- | :----------------------- |
| `CMD_DECOM_LOG_CYCLE_TIME`       | `CMD_DECOM_RETAIN_TIME`  |
| `CMD_DECOM_LOG_CYCLE_SIZE`       | `CMD_DECOM_RETAIN_TIME`  |
| `CMD_DECOM_LOG_RETAIN_TIME`      | `CMD_DECOM_RETAIN_TIME`  |
| `TLM_DECOM_LOG_CYCLE_TIME`       | `TLM_DECOM_RETAIN_TIME`  |
| `TLM_DECOM_LOG_CYCLE_SIZE`       | `TLM_DECOM_RETAIN_TIME`  |
| `TLM_DECOM_LOG_RETAIN_TIME`      | `TLM_DECOM_RETAIN_TIME`  |
| `REDUCED_MINUTE_LOG_RETAIN_TIME` | No replacement (removed) |
| `REDUCED_HOUR_LOG_RETAIN_TIME`   | No replacement (removed) |
| `REDUCED_DAY_LOG_RETAIN_TIME`    | No replacement (removed) |
| `REDUCED_LOG_RETAIN_TIME`        | No replacement (removed) |
| `REDUCER_DISABLE`                | No replacement (removed) |
| `REDUCER_DISABLED`               | No replacement (removed) |
| `REDUCER_MAX_CPU_UTILIZATION`    | No replacement (removed) |
| `REDUCED_MAX_CPU_UTILIZATION`    | No replacement (removed) |
| `OPTIMIZE_THROUGHPUT`            | `UPDATE_INTERVAL`        |

#### New Keywords

- **`CMD_DECOM_RETAIN_TIME`** — Sets the retention time for command decommutation data in QuestDB. Accepts a time value with a unit suffix: `h` (hours), `d` (days), `w` (weeks), `M` (months), or `y` (years). Example: `CMD_DECOM_RETAIN_TIME 30d`
- **`TLM_DECOM_RETAIN_TIME`** — Sets the retention time for telemetry decommutation data in QuestDB. Same format as above. Example: `TLM_DECOM_RETAIN_TIME 1y`

### COSMOS API Changes

#### Python `Secrets.getClient()` renamed to `Secrets.get_client()`

COSMOS 7.0 renamed the Python `Secrets.getClient()` class method to `Secrets.get_client()` without keeping the old name. In COSMOS 7.0 through 7.4, any Python plugin, interface, or microservice that calls `Secrets.getClient()` fails with an `AttributeError`. Releases starting with 7.5 restore `Secrets.getClient()` as a deprecated alias that logs a `DeprecationWarning`, matching the existing `Bucket.getClient()` alias.

Update Python code to call `Secrets.get_client()`. Ruby code is unaffected: `Secrets.getClient` and `Bucket.getClient` still work, and starting with 7.5 Ruby also accepts `Secrets.get_client` and `Bucket.get_client` so the same names work in both languages.

If you've updated your plugin but still see errors about `getClient`, an older copy of your plugin code is probably still being loaded. Check the Admin Console Plugins tab for a previous version of the plugin that is still installed, and check the `shared` Python packages in the Admin Console Packages tab for an old copy of your plugin's Python package that COSMOS 6 installed.

#### WebSocket token in the URL is deprecated

Clients older than COSMOS 7.2.0 authenticate their WebSocket connection (`/openc3-api/cable` and `/script-api/cable`) with an `authorization` query parameter. Since 7.2.0 the token is sent in each channel subscription instead, so it doesn't end up in proxy logs. The query parameter still works, but the API logs a deprecation warning each time a client uses it, and COSMOS 8 will remove it. Until those clients are upgraded, their token appears in the URL that the Traefik access log records.

If you see this warning, upgrade the `openc3` Ruby gem or Python package your scripts use to 7.2.0 or later, and rebuild any custom tool plugin against `@openc3/js-common` 7.2.0 or later.

### Troubleshooting

#### Init Container Failure

If the init container fails and after restarting COSMOS you still see the old version, you can force a reinstall by setting in `.env`:

```sh
OPENC3_FORCE_INSTALL=1
```

Then `openc3.sh start` COSMOS again and monitor the init container logs. You will see all the applications being installed. When the init container completes you should comment out this line to prevent re-install on every start.

#### Redis Fails to Start (Permission Denied)

If Redis is restarting and the Docker logs show:

```
1:M 28 Mar 2026 20:16:12.433 # Fatal error: can't open the RDB file dump.rdb for reading: Permission denied
1:M 28 Mar 2026 20:16:12.433 # Fatal error loading the DB, check server logs. Exiting.
```

This is caused by a UID mismatch between the container and the volume data. Check your host UID (this example is from Ubuntu):

```sh
id -u
# Example output: 1000
```

**Check the redis volume permissions** (Note the user and group):

```sh
docker run --rm -it -v openc3-redis-v:/data alpine sh
ls -la /data
```

**Fix the Redis volume permissions** (Change 1000:1000 based on your UID):

```sh
docker run --rm -it -v openc3-redis-v:/data alpine sh
ls -la /data
chown -R 1000:1000 /data
```

**Check the gems volume permissions** (Note the user and group):

```sh
docker run --rm -it -v openc3-gems-v:/data alpine sh
ls -la /data
```

**Also fix the gems volume permissions** (Change 1000:1000 based on your UID):

```sh
docker run --rm -it -v openc3-gems-v:/data alpine sh
ls -la /data
chown -R 1000:1000 /data
```

## Migrating From COSMOS 5 to COSMOS 6

We removed a few rarely used [API methods](../guides/scripting-api#migration-from-cosmos-v5-to-v6) in COSMOS 6.

Command parameters with states now enforce using defined states. If you need to send an arbitrary value for a command with states you will need to use cmd_no_range_check().

:::info[Developers Only]
If you haven't written any custom tools or widgets, there are no special changes required to upgrade from COSMOS 5 to COSMOS 6 other than updating your traefik configuration file. Simply follow the normal upgrade instructions above.
:::

COSMOS 6 introduces some breaking changes for custom tools regarding the Vue framework and our common library code. We've upgraded from Vue 2 (EOL December 31, 2023) to Vue 3. These versions of Vue are not compatible with each other, so any tools written with Vue 2 will need to be updated. Additionally, our `@openc3/tool-common` NPM package has been deprecated with its functionality reorganized into two packages: `@openc3/js-common` and `@openc3/vue-common`. This is to provide a better experience for developers who are building COSMOS tools without the Vue framework.

### Updating Vue

_If your tool was not built with Vue (e.g. it was built without a frontend framework, or it was built with React, Angular, etc.), then you can skip this section._

#### The quick and dirty way

Tools that are relatively simple can probably be upgraded in one shot by just updating the dependencies and fixing any build errors that arise, and then fixing any runtime errors you find from testing and using your tool. If you're confident in this upgrade path, you can reference [this pull request](https://github.com/OpenC3/cosmos/pull/1747) to see what will need to change. Otherwise, the rest of this guide will walk you through a more in-depth and complete migration process.

#### Step 1: Vue compat mode

The Vue team provided a compatibility mode to help with migrating from Vue 2 to Vue 3. This will let you get your tool up and running to make it easier to find the necessary changes.

##### (1.a) Update dependencies

Use your package manager or edit the package.json file to update the following dependencies (ignore any packages marked "Update" that you aren't using)

- **Remove:** `vue-template-compiler`
- **Add:** `@vue/compat` >= 3.5 ([npmjs.com](https://www.npmjs.com/package/@vue/compat))
- **Add:** `@vue/compiler-sfc` >= 3.5 ([npmjs.com](https://www.npmjs.com/package/@vue/compiler-sfc))
- **Update:** `@vue/test-utils` >= 2.4 ([npmjs.com](https://www.npmjs.com/package/@vue/compiler-sfc))
- **Update:** `vue` >= 3.5 ([npmjs.com](https://www.npmjs.com/package/vue))
- **Update:** `vuex` >= 4.1 ([npmjs.com](https://www.npmjs.com/package/vuex))
- **Update:** `vue-router` >= 4.4 ([npmjs.com](https://www.npmjs.com/package/vue-router))
- **Update:** `vuetify` >= 3.7 ([npmjs.com](https://www.npmjs.com/package/vuetify))
- **Update:** `single-spa-vue` >= 3.0 ([npmjs.com](https://www.npmjs.com/package/single-spa-vue))

Eslint will help call out changes you'll need to make to your code for the migration, so it's recommended to include eslint in your project if you haven't already. There are plenty of guides online that will explain how to do that. If you're using eslint, then make the additional changes to your tool's dependencies:

- **Add:** `eslint-plugin-vuetify` >= 2.5 ([npmjs.com](https://www.npmjs.com/package/eslint-plugin-vuetify))
- **Add:** `vue-eslint-parser` >= 9.4 ([npmjs.com](https://www.npmjs.com/package/vue-eslint-parser))

If you modified your package.json file manually, don't forget to `pnpm install` at your project's root to apply the changes.

##### (1.b) Update the Vue config file (`vue.config.js`)

You likely have a `chainWebpack` property in the object that's exported by this file which looks something like this (though your contents might vary)

```js
chainWebpack: (config) => {
  config.module
    .rule('vue')
    .use('vue-loader')
    .tap((options) => {
      return {
        prettify: false,
      }
    })
},
```

Add a resolution alias for `@vue/compat` to the top of this block and set the compiler to use the Vue 2 compat mode:

```js
chainWebpack: (config) => {
  config.resolve.alias.set('vue', '@vue/compat') // Add this line
  config.module
    .rule('vue')
    .use('vue-loader')
    .tap((options) => {
      return {
        prettify: false,
        compilerOptions: { // Add this block
          compatConfig: {  //
            MODE: 2,       //
          },               //
        },                 // to here
      }
    })
},
```

##### (1.c) Update the eslint config file (`.eslintrc`)

Find the string `'plugin:vue/essential'` in your `extends` block and change it to `'plugin:vue/vue3-essential'`. If you don't have that plugin in your `extends` block, or you're missing that block entirely, then add this. It will help find breaking changes in how your code is using the Vue API.

```js
extends: [
  'plugin:vue/vue3-essential', // change this from plugin:vue/essential
  'plugin:prettier/recommended',
  '@vue/prettier',
],
```

##### (1.d) Fix build and runtime warnings and errors

Run your linting and build scripts (e.g. `pnpm lint` and `pnpm build`). The eslint plugin and Vue's compat mode will find the first set of code changes you need to address. Fix these lint/build errors until your project builds successfully.

Once it builds, run your project like you would for development. It's recommended to serve it from a local dev server with `pnpm serve` and add it to the import map overrides in the browser. Test the functionality of your tool and address any Vue errors and warnings that get printed to the browser console in the dev tools. _(NOTE: On `MODE: 2` - your first pass through this section - it's ok if your tool doesn't completely work yet. Just address the warnings and errors that are logged to the browser console. You'll get your tool completely working in the next step.)_

From our experience migrating the COSMOS first-party tools, you'll most likely have to make changes to your `main.js` and `router.js` files at a minimum. You can reference the PR mentioned above in the "The quick and dirty way" section above to see what we changed, or search the internet for Vue 2 -> Vue 3 migration guides if you need help addressing any warnings or errors.

#### Step 2: Bump compat mode from 2 to 3

Change the `compatConfig` you added to your vue config file (`vue.config.js`) from `MODE: 2` to `MODE: 3`. This will tell Vue's compat mode that you've addressed the changes in the previous step, and it will find the next set of issues (since this is a multi-step process). Repeat the "(1.d) Fix build and runtime warnings and errors" step.

#### Step 3: Update Vuetify

_If you're not using Vuetify, you can skip this step._

Modify your eslint config (`.eslintrc`) again to add the Vuetify plugin:

```js
extends: [
  'plugin:vue/vue3-essential',
  'plugin:vuetify/base', // Add this line
  'plugin:prettier/recommended',
  '@vue/prettier',
],
```

**Note:** The Vuetify eslint plugin is only designed for migrating projects from Vuetify 2 to Vuetify 3 and can cause linting performance issues, so it should be removed once your tool migration is complete.

Again in `.eslintrc`, find your `parserOptions` block and add the `parser` property above it:

```js
parser: 'vue-eslint-parser', // Add this line
parserOptions: {
  ...
},
```

Now when you run eslint, it can tell you about any changes you'll need to address regarding how your code is using the Vuetify API. To find these changes, run eslint on your Vue files (e.g. `pnpm eslint . --ext .vue`). You can address these manually, or if you trust eslint or have good version control, you can have the plugin fix most of them automatically with `pnpm eslint . --ext .vue --fix`

Lastly, if you are using the Astro UXDS icons via Vuetify from COSMOS - or any custom icon packs for that matter - then you'll need to change their pack alias format from `$packName-` to `packName:`. Here's an example for the `antenna-transmit` Astro icon:

```html
<!-- Vue 2 / Vuetify 2 (old) -->
<v-icon> $astro-antenna-transmit </v-icon>

<!-- Vue 3 / Vuetify 3 (new) -->
<v-icon> astro:antenna-transmit </v-icon>
```

#### Step 4: Clean up

- Remove the `@vue/compat` and `eslint-plugin-vuetify` dependencies you added in step 1.a
- Remove the `compatConfig` you added in step 1.b
- Remove the `'plugin:vuetify/base'` you added in step 3

### Migrating to the new OpenC3 common packages

As mentioned in the first paragraph of this guide, we've deprecated the `@openc3/tool-common` NPM package. All of its functionality has remained the same, but everything is organized differently, so you'll have to update your dependencies and imports.

#### Step 1: Update dependencies

Use your package manager or edit the package.json file to update the following dependencies

- **Remove:** `@openc3/tool-common`
- **Add:** `@openc3/js-common` >= 6.0 ([npmjs.com](https://www.npmjs.com/package/@openc3/js-common))
- **Add:** `@openc3/vue-common` >= 6.0 ([npmjs.com](https://www.npmjs.com/package/@openc3/vue-common))
  - This is only needed if you are using our Vue stuff (components, plugins, etc.)

#### Step 2: Update imports in your code

In COSMOS 5, things were imported directly from `@openc3/tool-common`'s `src` directory and subsequently built into your tool by your build process. Everything in COSMOS 6 is now exported through several top-level exports in our new common packages. In general, the pattern is as follows:

- COSMOS 5: `import bar from '@openc3/tool-common/src/foo/bar'`
- COSMOS 6: `import { bar } from '@openc3/vue-common/foo'`

This pattern also lets you combine multiple import statements into one (e.g. `import { bar, baz } from '@openc3/vue-common/foo'`).

There are three exceptions to this pattern:

- Widgets are no longer under the `components` directory but instead get their own top-level export
  - Old: `import foo from '@openc3/tool-common/src/components/widgets/Foo`
  - New: `import { foo } from '@openc3/vue-common/widgets`
- Icons got the same treatment
  - Old: `import bar from '@openc3/tool-common/src/components/icons/Bar`
  - New: `import { bar } from '@openc3/vue-common/icons`
- The `TimeFilters` mixin was moved from `tools/base` to `util`
  - Old: `import TimeFilters from '@openc3/tool-common/src/tools/base/util/timeFilters`
  - New: `import { TimeFilters } from '@openc3/vue-common/util`

#### `@openc3/js-common`

This package contains things previously under `@openc3/tool-common/src/services`. Anything not from that path will be in the `vue-common` package discussed below.

Update any of your imports from that path accordingly. Here's an example:

```js
// COSMOS 5 (old)
import Api from "@openc3/tool-common/src/services/api";
import Cable from "@openc3/tool-common/src/services/cable";
import { OpenC3Api } from "@openc3/tool-common/src/services/openc3Api";

// COSMOS 6 (new)
import { Api, Cable, OpenC3Api } from "@openc3/js-common/services";
```

This package also provides a couple more top-level imports which you likely will not need, but they might be useful, so I'll call them out here:

- `import { prependBasePath } from '@openc3/js-common/utils` provides a function that will prepend the base path (e.g. localhost:2900) to Vue Router `route` objects and their children. Since COSMOS 8 it takes the tool's base path as its second argument, usually the `__BASE_URL__` your `vite.config.js` defines: `routes.forEach((route) => prependBasePath(route, __BASE_URL__))`. This can be useful if you run into certain quirks with single-spa and vue-router 4's routing logic where you need the full path. You can see how we use it [here](https://github.com/OpenC3/cosmos/blob/f0193f4146e28e1cd383732763a9d27d84b5ca71/openc3-cosmos-init/plugins/packages/openc3-cosmos-tool-cmdtlmserver/src/router.js#L76).

- `import { devServerPlugin } from '@openc3/js-common/viteDevServerPlugin`. This Vite plugin is a temporary hack to run a local dev server for tools when migrating from webpack/vue-cli. It should be replaced with Vite's built-in `vite dev` dev server, but that's currently not working - at least in our first-party COSMOS tools. You can see how we use it [here](https://github.com/OpenC3/cosmos/blob/f0193f4146e28e1cd383732763a9d27d84b5ca71/openc3-cosmos-init/plugins/packages/openc3-cosmos-tool-cmdtlmserver/vite.config.js#L37).

#### `@openc3/vue-common`

This package provides all the shared Vue components we use to build our first-party tools. The main top-level exports are `components`, `icons`, `plugins`, `util`, and `widgets`. There are also some tool-specific exports that we built for code sharing with COSMOS Enterprise, which you might find useful: `tool/base`, `tool/admin`, and `tool/calendar`. Here's an example, but again, reference the pattern mentioned above.

```js
// COSMOS 5 (old)
import DetailsDialog from "@openc3/tool-common/src/components/DetailsDialog";
import Graph from "@openc3/tool-common/src/components/Graph";
import Notify from "@openc3/tool-common/src/plugins/notify";
import TimeFilters from "@openc3/tool-common/src/tools/base/util/timeFilters";
import VWidget from "@openc3/tool-common/src/components/widgets/VWidget";

// COSMOS 6 (new)
import { DetailsDialog, Graph } from "@openc3/vue-common/components";
import { Notify } from "@openc3/vue-common/plugins";
import { TimeFilters } from "@openc3/vue-common/util";
import { VWidget } from "@openc3/vue-common/widgets";
```

## Migrating From COSMOS 4 to COSMOS 5

:::info[All COSMOS Users]
All COSMOS 4 users must upgrade their configuration to 5. However, the command, telemetry and screen definitions (keywords and syntax) have remained the same.
:::

COSMOS 5 is a new architecture and treats targets as independent [plugins](../configuration/plugins.md). Thus the primary effort in porting from COSMOS 4 to COSMOS 5 is converting targets to plugins. We recommend creating plugins for each independent target (with its own interface) but targets which share an interface will need to be part of the same plugin. The reason for independent plugins is it allows the plugin to be versioned separately and more easily shared outside your specific project. If you have very project specific targets (e.g. custom hardware) those can potentially be combined for ease of deployment.

We also removed and renamed a number of [API methods](../guides/scripting-api#migration-from-cosmos-v4-to-v5) in COSMOS 5.

### Configuration Migration Tool

COSMOS 5 (but not COSMOS 6) includes a migration tool for converting an existing COSMOS 4 configuration into a COSMOS 5 plugin. This example assumes an existing COSMOS 4 configuration at C:\COSMOS and a new COSMOS 5 installation at C:\cosmos-project. Linux users can adjust paths and change from .bat to .sh to follow along.

1. Change to the existing COSMOS 4 configuration directory. You should see the config, lib, procedures, outputs directory. You can then run the migration tool by specifying the absolute path to the COSMOS 5 installation.

   ```batch
   C:\COSMOS> C:\cosmos-project\openc3.bat cli migrate -a demo
   ```

   This creates a new COSMOS 5 plugin called openc3-cosmos-demo with a target named DEMO containing the existing lib and procedures files as well as all the existing targets.

   ```batch
   C:\COSMOS> C:\cosmos-project\openc3.bat cli migrate demo-part INST
   ```

   This would create a new COSMOS 5 plugin called openc3-cosmos-demo-part with a target named DEMO_PART containing the existing lib and procedures files as well as the INST target (but no others).

1. Open the new COSMOS 5 plugin and ensure the [plugin.txt](../configuration/plugins.md#plugintxt-configuration-file) file is correctly configured. The migration tool doesn't create VARIABLEs or MICROSERVICEs or handle target substitution so those features will have to added manually.

1. Follow the [building your plugin](gettingstarted.md#building-your-plugin) part of the Getting Started tutorial to build your new plugin and upload it to COSMOS 5.

### Upgrading Custom Tools

COSMOS 4 was a Qt Desktop based application. COSMOS 5 is a completely new architecture which runs natively in the browser using [Vue.js](https://vuejs.org/) as the Javascript framework and [Vuetify](https://vuetifyjs.com/en/) as the GUI library. We utilize [single-spa](https://single-spa.js.org/) to allow you to write COSMOS tool plugins in any language and provide a [template](https://github.com/OpenC3/cosmos/tree/main/openc3/templates/tool_vue) for Vue.js (older Angular, React and Svelte templates are archived in [tool_templates](https://github.com/OpenC3/tool_templates)). Any COSMOS 4 custom tools will have to be completely re-written to run in COSMOS 5. We recommend using the native COSMOS [tools](https://github.com/OpenC3/cosmos/tree/main/openc3-cosmos-init/plugins/packages) and finding GUI concepts and functionality that best match the tool you're trying to re-create.

If you need custom development get in touch at [sales@openc3.com](mailto:sales@openc3.com).
