---
name: sharding
description: Rules for code that reads or writes Redis, ephemeral Redis, QuestDB/TSDB, or topics in COSMOS, so it uses the right db_shard in multi-shard Enterprise deployments. Use when touching Store, EphemeralStore, StoreQueued, Topic, QuestDBClient, DbShardResolver, or models that hold per-target, interface, router, or microservice data.
---

# Sharding

Sharding bugs are easy to miss because nothing fails locally: the default
`.env` and `compose.yaml` have one Redis, one ephemeral Redis, and one TSDB
(no `SHARDNUM` in the hostnames). `mock_redis` (in `spec_helper.rb` and
`test_helper.py`) gives each db_shard its own mock, but a test whose data is all
on shard 0 still can't catch code that reads shard 0 instead of the target's
shard. That code only breaks in multi-shard Enterprise deployments. Two separate
concepts:

- **`db_shard`** - which Redis / ephemeral Redis / QuestDB instance holds a
  target's data. Set per target, interface, router, and microservice with
  `DB_SHARD`. Hostnames come from `OPENC3_REDIS_HOSTNAME`,
  `OPENC3_REDIS_EPHEMERAL_HOSTNAME`, and `OPENC3_TSDB_HOSTNAME` with `SHARDNUM`
  replaced by the shard number.
- **`shard`** - which operator runs a microservice (`SHARD` keyword,
  `OPENC3_SHARD` env var, filtered in `microservice_operator.rb`).

When touching code that reads or writes Redis, topics, or TSDB:

- **Target data lives on the target's db_shard; everything else is on db_shard 0.**
  Packet definitions (`openc3tlm`/`openc3cmd`), CVT, packet counts, and the
  `COMMAND`/`DECOMCMD`/`TELEMETRY`/`DECOM` topics are per target. Interface and
  router command topics are on the interface's or router's db_shard, and a
  microservice's `MICROSERVICE__` topic is on its db_shard. Model configs like
  `TargetModel` itself are on 0. `DbShardResolver` (`utilities/db_shard_resolver`)
  is the one place that maps a target, interface, router, microservice, or
  topic to its db_shard. `Store.db_shard_for_target`,
  `QuestDBClient.db_shard_for_target`, and `TargetModel.store_for_target` use it.
- **`Topic` routes by topic name.** `Topic` methods default to `db_shard: nil`,
  which uses `DbShardResolver.for_topic`, so don't look up a db_shard just to
  pass it to `Topic`. Pass `db_shard:` only when the name can't say where the
  topic lives or the lookup can't work: a microservice reading with its own
  configured db_shard, `TargetModel` deploy before the model is in Redis, or
  topics written to every db_shard (system and limits events).
- **Pass `db_shard:` explicitly everywhere else.** `Store.instance`,
  `EphemeralStore.instance`, and `QuestDBClient` methods default to
  `db_shard: 0`, so a missing argument silently uses the wrong instance.
- **Reading many topics:** pass them all to one `Topic.read_topics` call. It
  groups them by db_shard and reads each one. A reader that owns its non-target
  topics (an interface or router reading its own command topic and system
  events) passes `non_target_db_shard:` so they skip the model lookup.
- **Listing or aggregating:** status and metric models (`InterfaceStatusModel`,
  `MicroserviceStatusModel`, `MetricModel`) include `DbShardedModel`, which
  iterates all active shards. New per-interface or per-microservice data should
  do the same, and queries that merge results across TSDB shards need care.
- **Per-shard state:** `StoreQueued` and `EphemeralStoreQueued` keep one instance
  per shard, and some are created lazily after startup. Settings like update
  interval, and shutdown or cleanup, must apply to every instance, including
  ones created later.
- **Ruby and Python must match.** Most of this logic exists in both
  `openc3/lib` and `openc3/python/openc3`; past bugs were fixed in one and not
  the other.
- **Tests:** a test that only uses db_shard 0 proves nothing about sharding. Put
  the target on a nonzero db_shard (`set_target_db_shard` in `spec_helper.rb` and
  `test_helper.py`) and check that the data is on that shard, e.g. with
  `Store.instance(db_shard: 1)`. `mock_redis` keeps a separate mock per db_shard,
  so a wrong-shard read or write misses. It doesn't cover `QuestDBClient`; there,
  assert that the call used the right `db_shard:`.
