# Topic db_shard Routing Integration Tests and Benchmarks

`Topic` reads and writes each topic on the db_shard its name routes to (see
`DbShardResolver` in `openc3/lib/openc3/utilities/db_shard_resolver.rb` and
`openc3/python/openc3/utilities/db_shard_resolver.py`):

| Topic                                     | db_shard                        |
| ----------------------------------------- | ------------------------------- |
| `SCOPE__TELEMETRY__{INST}__HEALTH_STATUS` | target `INST`                   |
| `SCOPE__DECOMINTERFACE__{INST}`           | target `INST`                   |
| `{SCOPE__CMD}TARGET__INST` (and `ACKCMD`) | target `INST`                   |
| `{SCOPE__CMD}INTERFACE__X` (and `ACKCMD`) | interface `X`                   |
| `{SCOPE__CMD}ROUTER__X` (and `ACKCMD`)    | router `X`                      |
| `MICROSERVICE__SCOPE__DECOM__INST`        | microservice                    |
| anything else                             | 0, or the `non_target_db_shard` |

The unit tests give each db_shard its own mock Redis, but the mocks don't
block in XREAD so the multi db_shard read timing is only covered here, against
two real Valkey servers acting as db_shard 0 and db_shard 1.

## Start the servers

```bash
cd openc3/test/integration/topics
docker compose -f docker-compose.test.yml up -d --wait
```

They listen on `127.0.0.1:6390` (db_shard 0) and `127.0.0.1:6391` (db_shard 1).
`OPENC3_TOPICS_SHARD0_PORT` and `OPENC3_TOPICS_SHARD1_PORT` change the ports.
Each server stands in for both the Redis and the ephemeral Redis of its
db_shard. Stop them with `docker compose -f docker-compose.test.yml down`.

## Tests

From the repository root:

```bash
(cd openc3 && bundle exec rspec test/integration/topics/ruby)
(cd openc3/python && uv run pytest ../test/integration/topics/python)
```

The tests that need `Topic` to route by name are skipped when run against an
older version (`OPENC3_TEST_LIB` / `OPENC3_TEST_PYTHON`, see below).

## Benchmarks

The benchmarks only time public APIs that exist before and after `Topic`
routed by name, so the same script measures both:

| Scenario                    | What it times                                                                                   |
| --------------------------- | ----------------------------------------------------------------------------------------------- |
| `target_lookup`             | `Store.db_shard_for_target` with a warm cache                                                   |
| `tlm_write`                 | `TelemetryTopic.write_packet` to a target on db_shard 1                                         |
| `tlm_write_queued`          | Queuing `TelemetryTopic.write_packet(queued: true)` (sent in the background)                    |
| `cmd_round_trip_one_shard`  | `CommandTopic.send_command` to an interface reading one db_shard (one XREAD)                    |
| `cmd_round_trip_two_shards` | The same with the interface's targets on both db_shards                                         |
| `multi_shard_poll`          | Non blocking reads of 20 topics on both db_shards the way each version's callers (`get_packets`) do it |

`cmd_round_trip_two_shards` is dominated by the split read timeout: each pass
blocks on the idle db_shard for its share (500ms) of the 1s timeout.

From the repository root:

```bash
(cd openc3 && bundle exec ruby test/integration/topics/ruby/benchmark_topic_routing.rb <label> [runs])
(cd openc3/python && uv run python ../test/integration/topics/python/benchmark_topic_routing.py <label> [runs])
```

`run_against.sh` runs both languages against another git ref (checked out
into a temporary worktree) and then against this checkout:

```bash
cd openc3/test/integration/topics
./run_against.sh main            # Ruby and Python, 3 runs each
./run_against.sh main ruby 5
uv run --project ../../../python python compare_bench.py --labels main,<branch>
```

Results are appended to `bench_results.jsonl` (gitignored).
`OPENC3_TOPICS_BENCH_SCALE` scales the iteration counts (e.g. `0.1` for a quick
run) and `OPENC3_TOPICS_BENCH_ONLY` picks scenarios
(e.g. `tlm_write,multi_shard_poll`).
