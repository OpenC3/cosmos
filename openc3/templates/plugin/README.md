# OpenC3 COSMOS Plugin

See the [OpenC3](https://openc3.com) documentation for all things OpenC3.

Update this comment with your own description.

## Getting Started

1. Edit the .gemspec file fields: name, summary, description, authors, email, and homepage
1. Update the LICENSE.md file with your company name
<% if @@language == 'py' -%>
1. Install [uv](https://docs.astral.sh/uv/getting-started/installation/) to manage the plugin's Python dependencies

## Python dependencies with uv

The plugin's Python dependencies are declared in `pyproject.toml` and locked in `uv.lock`.
Both files are packaged into the gem automatically, and COSMOS reads them when the plugin is installed.

### Adding dependencies

```sh
uv add requests                 # runtime dependency, installed into COSMOS with the plugin
uv add --group dev pytest-mock  # development only, never installed into COSMOS
```

`uv add` updates both `pyproject.toml` and `uv.lock`. Commit both files.

`uv lock` resolves `pyproject.toml` and writes `uv.lock` without installing anything. `uv sync` does the
same when the lock is stale, then installs into `.venv`. Either works after editing `pyproject.toml` by hand;
commit the updated `uv.lock`.

COSMOS installs a locked plugin with `uv sync --frozen`, which installs exactly what `uv.lock` records and never
relocks, so a stale lock ships stale dependencies. `uv lock --check` fails if the lock is out of date.

### How COSMOS installs them

- **With `uv.lock`** (recommended): COSMOS runs `uv sync --frozen --no-dev`. Every install gets the same
  versions, downloaded from the URLs recorded in the lock.
- **Without `uv.lock`**: COSMOS resolves the dependencies at install time against the PyPI URL set in
  Admin Console -> Settings, so versions can change from one install to the next.

The `dev` dependency group is never installed into COSMOS.

### Air-gapped deployments

If COSMOS cannot reach PyPI or a mirror, bundle the dependencies into the gem. Set this in `pyproject.toml`:

```toml
[tool.openc3]
offline_install = true
```

`rake build` then checks that `uv.lock` is up to date, downloads every locked wheel into `python_wheels/`, verifies
each one against the hash in `uv.lock`, and packages them into the gem. COSMOS installs from those wheels only and
reports any missing or incompatible package instead of going online.

The build stops if `uv.lock` is missing or out of date with `pyproject.toml`. Lock and build again in one step,
with no local uv needed:

```sh
openc3.sh cli lock --build 1.0.1                             # after editing pyproject.toml
openc3.sh cli lock --upgrade-package requests --build 1.0.1  # to move a dependency to a newer version
```

Building outside the COSMOS image (a local `rake build` rather than `openc3.sh cli rake build`) needs `uv` and
`python3` 3.11 or newer on `PATH`.

Wheels with compiled code are specific to an OS, CPU architecture, and Python version. The bundle targets the
machine running the build, so build with `openc3.sh cli rake build` to match the COSMOS image. To build elsewhere or
for several architectures, set `python_platforms` and `python_version` in `[tool.openc3]` (see `pyproject.toml`).

### Developing locally

```sh
uv sync --group dev           # create .venv with runtime and dev dependencies
uv run --group dev pytest     # run tests; lib/ is on the import path
uv run --group dev ruff check # lint
uv run --group dev ruff format
uv run --group dev ty check   # type check
```

A plain `uv sync` installs only the runtime dependencies, matching what COSMOS installs.

The plugin itself is not installed into `.venv`: COSMOS puts `lib/` on the Python path instead, and pytest and ty
are configured to do the same. Anything else needs `lib/` on the path to import `<%= package_name %>`:

```
PYTHONPATH=lib uv run python my_script.py
```

`cli generate` writes a `.python-version` file pinning the Python version of the COSMOS image it ran in, so
uv develops against the same Python COSMOS runs. If you upgrade to a COSMOS release with a newer Python, update
it with `uv python pin <version>`. Without that file uv picks any installed Python that satisfies
`requires-python`.

The `openc3` dev dependency provides the COSMOS Python API for your editor, tests and `ty`. Pin it to the
COSMOS version you deploy to so they see the same API, e.g. `uv add --group dev "openc3==X.Y.Z"`.

### Where to put Python code

Put Python code shared across the plugin in `lib/<%= package_name %>/`, never directly in `lib/`.

COSMOS adds the `lib/` directory of every installed plugin to the Python path. If two plugins both ship
`lib/helpers.py`, `import helpers` loads whichever one Python finds first, and the other can't be imported
at all. A module directly in `lib/` can also hide an installed package of the same name, such as `requests`.
The `<%= package_name %>` package is named after this plugin, so its modules can't collide.

Import from the package:

```python
from <%= package_name %>.helpers import Helper
```

Reference its files by path in plugin configuration, e.g. `INTERFACE MY_INT <%= package_name %>/my_interface.py`.

### Updating dependencies

```
uv lock --upgrade-package requests  # upgrade one package
uv lock --upgrade                   # upgrade everything
```

### Private package indexes

See the comments in the `[tool.uv]` section of `pyproject.toml`. If the COSMOS PyPI URL setting points at
anything other than public PyPI, COSMOS ignores the plugin's own index settings when it resolves, so a
package published only to your private index must also be served by that index, or be locked in `uv.lock`.
<% end -%>

## Versioning

The plugin version lives in `PLUGIN_VERSION` at the top of the `Rakefile`, and the gem is built at that version.
Change it with `rake version` rather than by hand:

```sh
openc3.sh cli rake version VERSION=1.2.0
```

A version is `X.Y.Z`, optionally followed by a [PEP 440](https://peps.python.org/pep-0440/) prerelease: `1.2.0a1`,
`1.2.0b1` or `1.2.0rc1`. That is the spelling Python tooling writes, and every plugin uses it so that RubyGems sorts
prereleases correctly: it would store a semver `1.2.0-beta.1` as `1.2.0.pre.beta.1`, which sorts after `1.2.0b2`.
<% if @@language == 'py' -%>

`rake version` runs `uv version`, which writes the new version into `pyproject.toml` and `uv.lock`, and then
copies it into the `Rakefile`, so all three always agree. Instead of a version, give `BUMP` with `major`, `minor`,
`patch`, `stable`, `alpha`, `beta` or `rc`, comma separated to combine them:

```sh
openc3.sh cli rake version BUMP=beta        # 0.0.1b0 -> 0.0.1b1
openc3.sh cli rake version BUMP=patch,beta  # 0.0.1b1 -> 0.0.2b1
openc3.sh cli rake version BUMP=stable      # 0.0.2b1 -> 0.0.2
```

uv also accepts a semver `VERSION=1.2.0-beta.1` and writes it as `1.2.0b1`. `post` and `dev` versions are
rejected, because RubyGems would sort them in a different order than Python does.
<% end -%>

Commit the change, then release. The Release workflow builds the version in the `Rakefile` when you leave its
version empty, and stops if you give a version that doesn't match it.

## Building non-tool / widget plugins

1. <Path to COSMOS installation>/openc3.sh cli rake build (or openc3.bat for Windows)
   - The gem is built at the `Rakefile`'s `PLUGIN_VERSION`
   - `rake build VERSION=X.Y.Z` builds a different version once, without changing any file
   - gem file will be built locally

With [just](https://just.systems) installed, `just build` runs the same command, and `just version 1.2.0` runs
`rake version`. Run `just` to list the other recipes in `justfile`. They expect `openc3.sh` one directory up; set
`OPENC3_SH` to point elsewhere.

## Building tool / widget plugins using a local Ruby/Node/pnpm/Rake Environment

1. pnpm install --frozen-lockfile --ignore-scripts
1. rake build

## Building tool / widget plugins using Docker and the openc3-node container

If you don’t have a local node environment, you can use our openc3-node container to build custom tools and custom widgets

Mac / Linux:

```sh
docker run -it -v `pwd`:/openc3/local:z -w /openc3/local docker.io/openc3inc/openc3-node sh
```

Windows:

```sh
docker run -it -v %cd%:/openc3/local -w /openc3/local docker.io/openc3inc/openc3-node sh
```

1. pnpm install --frozen-lockfile --ignore-scripts
1. rake build

## Continuous integration

`.github/workflows/` ships three GitHub Actions workflows that work as soon as
you push this plugin to GitHub. They call shared workflows from `OpenC3/.github`,
so the steps stay current without you updating anything here.

- **Unit Tests** - on every push and pull request. Runs Python tests in `tests/`
  or `test/` and Ruby specs in `spec/` or `specs/`. Whichever you don't have is
  skipped, so just add a test file.
- **Playwright** - on every push and pull request, plus weekly. Builds the gem,
  starts the latest COSMOS release in Docker, and installs the plugin through the
  Admin tool, which catches a `plugin.txt` that doesn't parse, a target that
  doesn't build, or a microservice that won't start. The weekly run is what tells
  you a new COSMOS release broke this plugin. Once you add targets, list them in
  `expected_targets` so the install is verified against them.
- **Release** - manual, from the Actions tab. Builds the gem at the `Rakefile`'s
  `PLUGIN_VERSION` (see [Versioning](#versioning)), tags the commit and creates a
  GitHub release. Publishing to the OpenC3 App Store and to RubyGems is
  off until you add the matching secret and tick the box.

Adding a tool or a widget needs no change to any of these. All three build a
frontend with pnpm as soon as the plugin has a `package.json`.

## Installing into OpenC3 COSMOS

1. Go to the OpenC3 Admin Tool, Plugins Tab
1. Click the install button and choose your plugin.gem file
1. Fill out plugin parameters
1. Click Install

## Contributing

We encourage you to contribute to OpenC3!

Contributing is easy.

1. Fork the project
2. Create a feature branch
3. Make your changes
4. Submit a pull request

Before any contributions can be incorporated we do require all contributors to agree to a Contributor License Agreement

This protects both you and us and you retain full rights to any code you write.

## License

This OpenC3 plugin is released under the MIT License. See [LICENSE.md](LICENSE.md)
