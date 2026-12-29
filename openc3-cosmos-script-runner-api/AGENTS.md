# Rails API

This API loads the `openc3` gem from `../openc3` as a Bundler path gem, so build its C extensions first (`bundle exec rake build` in `openc3/`).

```bash
cd openc3-cosmos-script-runner-api && bundle install && bundle exec rspec
```

Ruby code you write here must pass RuboCop; see `openc3/lib/AGENTS.md`.

# Sharding

When touching code that reads or writes Redis, topics, or TSDB, follow the
`sharding` skill (`.agents/skills/sharding/SKILL.md`).
