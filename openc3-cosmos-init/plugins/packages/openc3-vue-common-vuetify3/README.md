## OpenC3 Vue Common for Vuetify 3

The Vuetify 3 version of [`@openc3/vue-common`](../openc3-vue-common), copied
from it when COSMOS moved to Vuetify 4. COSMOS serves it to plugins built
against the `vue3-vuetify3-v1` runtime, so they keep working without changes.
Plugins import it as `@openc3/vue-common`, and the import map picks the version.

`@openc3/vue-common-vuetify3` is only its name in this workspace. On npm it's a
version of `@openc3/vue-common`, such as `8.0.0-vuetify3-v1`, with the
dist-tag `vuetify3-v1` (`vuetify3-v1-pre` for a COSMOS prerelease). The release packs it with
[`pack_old_runtimes.mjs`](../../pack_old_runtimes.mjs).

**Security and bug fixes only.** Don't add features, props or exports, and
don't remove or change any: a plugin already installed must keep working. When
you fix a bug in `openc3-vue-common`, check whether it's here too.

- `src/` - the components, as in `openc3-vue-common`
- `shell/` - COSMOS's own overrides of Vuetify 3's styles, which Vuetify 3
  plugins expect around them. It builds to `dist/shell.css`.

Both versions share `@openc3/js-common`, so its exports have to stay backwards
compatible.

## License

This OpenC3 plugin is released under the OpenC3 Builder License. See [LICENSE.md](LICENSE.md)
