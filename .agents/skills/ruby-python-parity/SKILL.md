---
name: ruby-python-parity
description: Keep the Ruby and Python implementations of COSMOS in step when changing either one. Use when editing code under openc3/lib, openc3/python/openc3, openc3/ext, openc3/spec, or openc3/python/test, and you need to find and change the counterpart in the other language, including its tests.
---

# Ruby and Python parity

Most of the core library exists in both languages, and users can write targets,
interfaces, and scripts in either. When you change one language, find the
equivalent in the other and change it too, including its tests. A regression
test goes in both the spec and the pytest file.

## Finding the counterpart

- Source: `openc3/lib/openc3/<dir>/<name>.rb` ↔ `openc3/python/openc3/<dir>/<name>.py`
- Tests: `openc3/spec/<dir>/<name>_spec.rb` ↔ `openc3/python/test/<dir>/test_<name>.py`
- Class and method names usually match (`CamelCase` classes, `snake_case`
  methods), so grep the other tree for the name.
- Ruby keyword arguments (`scope:`, `db_shard:`) are Python keyword arguments
  (`scope=`, `db_shard=`).
- Some Python modules have a `.pyi` stub next to them (`store_queued`,
  `store_implementation`, `logger`). Update the stub when the signature changes.
- Some Python modules replace Ruby C extensions, which live under `openc3/ext/`
  (e.g. `openc3/ext/openc3/ext/structure` ↔ `openc3/python/openc3/packets/structure.py`).
  The Python side is plain Python, so change both when behavior changes.

## When there is no counterpart

Some Ruby areas have no Python equivalent (`operators/`, `migrations/`,
`core_ext/`, `win32/`); a missing match there is expected. If you can't find an
equivalent anywhere else, say so instead of skipping it silently.

## Auditing for drift

To audit the scripting API for existing drift, use `/parity-review`. For
duplicated logic and drift inside one language tree, use `/reuse-review`.
