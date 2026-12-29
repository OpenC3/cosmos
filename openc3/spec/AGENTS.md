# Ruby specs

```bash
cd openc3
bundle exec rake build                       # Compile C extensions (required first time)
bundle exec rspec spec/path/to/spec.rb:42    # Run a file or a specific line
```

Specs you write must pass RuboCop; see `openc3/lib/AGENTS.md`.

When behavior changes, follow the `ruby-python-parity` skill (`.agents/skills/ruby-python-parity/SKILL.md`) to keep the matching pytest file in step.

When testing code that reads or writes Redis, topics, or TSDB, follow the `sharding` skill (`.agents/skills/sharding/SKILL.md`). `mock_redis` returns the same instance for every shard, so assert that the call used the right `db_shard:` rather than only checking that the data came back.
