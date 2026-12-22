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

Most of the core library exists in both languages, and users can write targets,
interfaces, and scripts in either. When you change Ruby here, find the Python
equivalent and change it too, including its tests (a regression test goes in
both the spec and the pytest file):

- `openc3/lib/openc3/<dir>/<name>.rb` ↔ `openc3/python/openc3/<dir>/<name>.py`
- Class and method names usually match (`CamelCase` classes, `snake_case`
  methods), so grep the Python tree for the name. Ruby keyword arguments
  (`scope:`, `db_shard:`) are Python keyword arguments (`scope=`, `db_shard=`).
- Some Ruby areas have no Python equivalent (`operators/`, `migrations/`,
  `core_ext/`, `win32/`); a missing match there is expected. If you can't find
  an equivalent elsewhere, say so instead of skipping it silently.

# Sharding

Sharding bugs pass every local test: the default config has one Redis, one
ephemeral Redis, and one TSDB, and the test mocks return the same instance for
every shard. Code that reads db_shard 0 instead of the target's `db_shard`
only breaks in multi-shard Enterprise deployments.

Target data lives on the target's `db_shard`; everything else is on db_shard 0.
`Store.instance`, `EphemeralStore.instance`, and `QuestDBClient` methods default
to `db_shard: 0`, so pass `db_shard:` explicitly. When touching code that reads
or writes Redis, topics, or TSDB, follow the `sharding` skill
(`.agents/skills/sharding/SKILL.md`).
