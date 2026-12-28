# Ruby (openc3 gem)

```bash
cd openc3
bundle install
bundle exec rake build                       # Compile C extensions (required first time)
bundle exec rspec spec/path/to/spec.rb:42    # Run a file or a specific line
```

# Ruby style

- RuboCop, configured in `.rubocop.yml`.
- RuboCop must pass for any Ruby code you write, specs included, before you commit. Run it from the repo root on the files you touched:
  ```bash
  just lint-ruby <files>
  ```
  New files must pass with no offenses. In existing files, no line you added or changed may produce an offense. Offenses that were already there on lines you didn't touch don't block your change. `just lint-ruby-fix <files>` applies the safe corrections.

The same RuboCop rules apply to the Rails APIs (`openc3-cosmos-cmd-tlm-api`, `openc3-cosmos-script-runner-api`), specs in `openc3/spec`, and any other Ruby you write.

# Ruby and Python parity

When you change Ruby here, follow the `ruby-python-parity` skill (`.agents/skills/ruby-python-parity/SKILL.md`) to find and change the Python equivalent and its tests.

# Sharding

When touching code that reads or writes Redis, topics, or TSDB, follow the
`sharding` skill (`.agents/skills/sharding/SKILL.md`). `Store.instance`,
`EphemeralStore.instance`, and `QuestDBClient` methods default to
`db_shard: 0`, so pass `db_shard:` explicitly.

# Enterprise dependencies

Enterprise builds on this code; see Cross-Repo Changes in the root `AGENTS.md`. What it depends on here:

- **Optional enterprise hooks.** Core loads enterprise code with
  `begin; require 'openc3-enterprise/...'; rescue LoadError` (e.g. `RolesController`,
  `utilities/authorization.rb`, `api/api.rb`). Changing one of these files or its
  fallback means the enterprise version (`openc3-enterprise-gem/lib/openc3-enterprise/`)
  likely needs the same change. Find them with `grep -rn "openc3-enterprise" openc3/lib openc3-cosmos-*-api`.
- **Base classes and modules.** Enterprise subclasses `Model`, `Microservice`,
  `Operator`, `Migration`, `Bucket`, `Secrets`, `TargetFile`, and `ModelController`,
  and requires many `openc3/models`, `openc3/utilities`, and `openc3/topics` files.
  Renaming or changing the signature of anything public there can break enterprise.
