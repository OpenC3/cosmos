# Rails API

This API loads the `openc3` gem from `../openc3` as a Bundler path gem, so build its C extensions first (`bundle exec rake build` in `openc3/`).

```bash
cd openc3-cosmos-script-runner-api && bundle install && bundle exec rspec
```

Ruby code you write here must pass RuboCop; see `openc3/lib/AGENTS.md`.

# Sharding

When touching code that reads or writes Redis, topics, or TSDB, follow the
`sharding` skill (`.agents/skills/sharding/SKILL.md`). `Store.instance`,
`EphemeralStore.instance`, and `QuestDBClient` methods default to
`db_shard: 0`, so pass `db_shard:` explicitly.

# Enterprise dependencies

Enterprise builds on this code; see Cross-Repo Changes in the root `AGENTS.md`.
Code here (e.g. `ScriptVersionController`) loads optional enterprise code with
`rescue LoadError`. Changing one means the enterprise version likely needs the
same change; see "Optional enterprise hooks" in `openc3/lib/AGENTS.md`.
