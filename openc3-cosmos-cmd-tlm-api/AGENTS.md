# Rails API

This API loads the `openc3` gem from `../openc3` as a Bundler path gem, so build its C extensions first (`bundle exec rake build` in `openc3/`).

```bash
cd openc3-cosmos-cmd-tlm-api && bundle install && bundle exec rspec
```

Ruby code you write here must pass RuboCop; see `openc3/lib/AGENTS.md`.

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
