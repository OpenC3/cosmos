---
title: Streaming API
description: Using the websocket streaming API to retrieve data
sidebar_custom_props:
  myEmoji: 📝
---

:::note[This documentation is for COSMOS Developers]
This information is just generally used behind the scenes in COSMOS tools
:::

The COSMOS Streaming Api is the primary interface to receive a stream of the telemetry packets and/or command packets that have passed through the COSMOS system, both logged and continuously in realtime. Either raw binary packets or decommutated JSON packets can be requested.

This API is implemented over Websockets using the Rails ActionCable framework. Actioncable client libraries are known to exist for at least Javascript, Ruby, and Python. Other languages may exist or could be created. Websockets allow for easy interaction with the new COSMOS Javascript based frontend.

The following interactions are all shown in Javascript, but would be very similar in any language.
Connecting to this API begins by initiating an ActionCable connection.

```
cable = ActionCable.createConsumer('/openc3-api/cable')
```

This call opens the HTTP connection to the given URL and upgrades it to a websocket connection. This connection can then be shared with multiple “subscriptions”.

A subscription describes a set of data that you want the API to stream to you. Creating a subscription looks like this:

```javascript
subscription = cable.subscriptions.create(
  {
    channel: "StreamingChannel",
    scope: "DEFAULT",
    token: token,
  },
  {
    received: (data) => {
      // Handle received data
    },
    connected: () => {
      // First chance to add what you want to stream here
    },
    disconnected: () => {
      // Handle the subscription being disconnected
    },
    rejected: () => {
      // Handle the subscription being rejected
    },
  },
);
```

Subscribing to the StreamingApi requires passing a channel name set to “StreamingChannel”, a scope which is typically “DEFAULT”, and an access token (a password in COSMOS Core). In Javascript you also pass a set of callback functions that run at various lifecycle points in the subscription. The most important of these are `connected` and `received`.

`connected` runs when the subscription is accepted by the StreamApi. This callback is the first opportunity to request specific data that you would like streamed. Data can also be added or removed at any time while the subscription is open.

Data can be added to the stream by requesting individual items from a packet or by requesting the entire packet.

Adding items to stream is done as follows:

```javascript
var items = [
  ["DECOM__TLM__INST__ADCS__Q1__RAW", "0"],
  ["DECOM__CMD__INST__COLLECT__DURATION__FORMATTED", "1"],
];
OpenC3Auth.updateToken(OpenC3Auth.defaultMinValidity).then(() => {
  this.subscription.perform("add", {
    scope: window.openc3Scope,
    token: localStorage.openc3Token,
    items: items,
    start_time: this.startDateTime,
    end_time: this.endDateTime,
  });
});
```

The values in the item name are separated by double underscores, e.g. `<MODE>__<CMD or TLM>__<TARGET NAME>__<PACKET NAME>__<ITEM NAME>__<VALUE TYPE>__<REDUCED TYPE>`. Mode is either RAW, DECOM, REDUCED_MINUTE, REDUCED_HOUR, or REDUCED_DAY. The next parameter is CMD or TLM followed by the target, packet and item names. The Value Type is one of RAW, CONVERTED or FORMATTED. The last parameter is optional if you want to use the reduced data types. Reduced Type is one of SAMPLE, MIN, MAX, AVG, or STDDEV.

Adding packets to stream is done as follows:

```javascript
var packets = [
  ["RAW__TLM__INST__ADCS", "0"],
  ["DECOM__TLM__INST__HEALTH_STATUS__FORMATTED", "1"],
];
OpenC3Auth.updateToken(OpenC3Auth.defaultMinValidity).then(() => {
  this.subscription.perform("add", {
    scope: window.openc3Scope,
    token: localStorage.openc3Token,
    packets: packets,
    start_time: this.startDateTime,
    end_time: this.endDateTime,
  });
});
```

The values in the packet name are separated by double underscores, e.g. `<MODE>__<CMD or TLM>__<TARGET NAME>__<PACKET NAME>__<VALUE TYPE>`. Mode is either RAW or DECOM. The next parameter is CMD or TLM followed by the target and packet names. The Value Type is one of RAW, CONVERTED or FORMATTED.

For Raw mode, VALUE TYPE should be set to RAW or omitted (e.g. TLM\_\_INST\_\_ADCS\_\_RAW or TLM\_\_INST\_\_ADCS).
start_time and end_time are standard COSMOS 64-bit integer timestamps in nanoseconds since the Unix Epoch (midnight January 1st, 1970). If start_time is null, that indicates to start streaming from the current time in realtime, indefinitely until items are removed, or the subscription is unsubscribed. end_time is ignored if start_time is null. If start_time is given and end_time is null, that indicates to playback from the given starttime and then continue indefinitely in realtime. If both start_time and end_time are given, then that indicates a temporary playback of historical data.

By default start_time and end_time select data by packet time (PACKET_TIMESECONDS). Pass `time_type: 'RECEIVED'` to select data by the time COSMOS received it (RECEIVED_TIMESECONDS) instead, for example when the packet time comes from a simulator running in the past or future. The selected time is also what is returned as `__time`. RECEIVED is not supported for historical RAW packets because the raw log files are organized by packet time.

Pass `include_times: true` to also get both timestamps in every result, whichever `time_type` is used: `__packet_time` and `__received_time`, in nanoseconds since the Unix Epoch. Data Viewer uses this to show both times. Once one request on a connection sets it, every result on that connection includes them. REDUCED results don't include them because they only have the time of their sample bucket.

Pass `sample_interval` with a start_time to get stored values sampled instead of every one of them, which is much faster for a graph of a long time range. It's the width in seconds (at least 0.001) of the slices the time range is cut into. `sample_type` says what is returned for each slice:

- `RANGE` (default): The lowest and highest value of each item, in the order they happened. They're returned in two results with the times of the first and last packets in the slice, so a line drawn through them still shows every spike. The newest slice also returns its last values.
- `LAST`: The values of the last packet in the slice, for items which belong together such as a latitude and a longitude.

For example, `sample_interval: 0.3` returns about 2,000 results for 5 minutes of an item, however often its packet is received. Only DECOM items with numeric values are sampled. Text, arrays, array elements and formatted times are returned in full, and so are packets and the realtime data after the stored values. Sampled results don't include `__packet_time`, `__received_time` or `COSMOS_EXTRA`, and are in time order for each packet rather than across packets. Sampling isn't supported with `time_type: 'RECEIVED'`.

Data returned by the streaming API is handled by the received callback in Javascript. Data is returned as a JSON Array, with a JSON object in the array for each packet returned. Results are batched, and the current implementation will return up to 100 packets in each batch (the array will have 100 entries). 100 packets per batch is not guaranteed, and batches may take on varying sizes based on the size of the data returned, or other factors. An empty array indicates that all data has been sent for a purely historical query and can be used as an end of data indicator.

For decommutated items, each packet is represented as a JSON object with a 'time' field holding the COSMOS nanosecond timestamp of the packet, and then each of the requested item keys with their corresponding value from the packet.

```json
[
  {
    "time": 1234657585858,
    "TLM__INST__ADCS__Q1__RAW": 50.0,
    "TLM__INST__ADCS__Q2__RAW": 100.0
  },
  {
    "time": 1234657585859,
    "TLM__INST__ADCS__Q1__RAW": 60.0,
    "TLM__INST__ADCS__Q2__RAW": 110.0
  }
]
```

For raw packets, each packet is represented as a JSON object with a time field holding the COSMOS nanosecond timestamp of the packet, a packet field holding the topic the packet was read from in the form of SCOPE\_\_TELEMETRY\_\_TARGETNAME\_\_PACKETNAME, and a buffer field holding a BASE64 encoded copy of the packet data.

```json
[
  {
    "time": 1234657585858,
    "packet": "DEFAULT__TELEMETRY__INST__ADCS",
    "buffer": "SkdfjGodkdfjdfoekfsg"
  },
  {
    "time": 1234657585859,
    "packet": "DEFAULT__TELEMETRY__INST__ADCS",
    "buffer": "3i5n49dmnfg9fl32k3"
  }
]
```

## Examples

Below is a simple example for using the streaming API to retrieve telemetry data:

<Tabs groupId="script-language">
<TabItem value="python" label="Python">

```python
import os
from datetime import UTC, datetime, timedelta
from openc3.script.web_socket_api import StreamingWebSocketApi
from openc3.utilities.time import to_nsec_from_epoch

os.environ["OPENC3_SCOPE"] = "DEFAULT"
os.environ["OPENC3_API_HOSTNAME"] = "127.0.0.1"
os.environ["OPENC3_API_PORT"] = "2900"
os.environ["OPENC3_API_PASSWORD"] = "password"
# The following are needed for Enterprise (change user/pass as necessary)
# os.environ["OPENC3_API_USER"] = "operator"
# os.environ["OPENC3_API_PASSWORD"] = "operator"
# os.environ["OPENC3_KEYCLOAK_REALM"] = "openc3"
# os.environ["OPENC3_KEYCLOAK_URL"] = "http://127.0.0.1:2900/auth"

now = datetime.now(UTC)
# Open a file to write CSV data
with open("telemetry_data.csv", "w") as csv:
    # Connect to the streaming API
    with StreamingWebSocketApi() as api:
        # Add items to stream - request data from yesterday to 1 minute ago
        api.add(
            items=[
                "DECOM__TLM__INST__HEALTH_STATUS__TEMP1__CONVERTED",
                "DECOM__TLM__INST__HEALTH_STATUS__TEMP2__CONVERTED",
            ],
            start_time=to_nsec_from_epoch(now - timedelta(days=1)),  # 24 hours ago
            end_time=to_nsec_from_epoch(now - timedelta(seconds=60)),  # 1 minute ago
        )

        # Write CSV header
        csv.write("Time,TEMP1,TEMP2\n")

        # Read all data from the stream
        data = api.read()

        # Process each data point
        for item in data:
            temp1 = item["DECOM__TLM__INST__HEALTH_STATUS__TEMP1__CONVERTED"]
            temp2 = item["DECOM__TLM__INST__HEALTH_STATUS__TEMP2__CONVERTED"]
            csv.write(f"{item['__time'] / 1_000_000_000.0},{temp1},{temp2}\n")
```

</TabItem>
<TabItem value="ruby" label="Ruby">

```ruby
require 'openc3'
require 'openc3/script/web_socket_api'

$openc3_scope = 'DEFAULT'
ENV['OPENC3_API_HOSTNAME'] = '127.0.0.1'
ENV['OPENC3_API_PORT'] = '2900'
ENV['OPENC3_API_PASSWORD'] = 'password'
# The following are needed for Enterprise (change user/pass as necessary)
#ENV['OPENC3_API_USER'] = 'operator'
#ENV['OPENC3_API_PASSWORD'] = 'operator'
#ENV['OPENC3_KEYCLOAK_REALM'] = 'openc3'
#ENV['OPENC3_KEYCLOAK_URL'] = 'http://127.0.0.1:2900/auth'

# Open a file to write CSV data
csv = File.open('telemetry_data.csv', 'w')

# Connect to the streaming API
OpenC3::StreamingWebSocketApi.new() do |api|
  # Add items to stream - request data from yesterday to 1 minute ago
  api.add(items: [
    'DECOM__TLM__INST__HEALTH_STATUS__TEMP1__CONVERTED',
    'DECOM__TLM__INST__HEALTH_STATUS__TEMP2__CONVERTED'
  ],
  start_time: (Time.now - 86400).to_nsec_from_epoch,  # 24 hours ago
  end_time: (Time.now - 60).to_nsec_from_epoch)       # 1 minute ago

  # Write CSV header
  csv.puts "Time,TEMP1,TEMP2"

  # Read all data from the stream
  data = api.read

  # Process each data point
  data.each do |item|
    csv.puts "#{item['__time']/1_000_000_000.0},#{item['DECOM__TLM__INST__HEALTH_STATUS__TEMP1__CONVERTED']},#{item['DECOM__TLM__INST__HEALTH_STATUS__TEMP2__CONVERTED']}"
  end
end
csv.close()
```

</TabItem>
</Tabs>

## Wildcards and Globs

The streaming API can expand a single request key into many concrete keys, so you don't have to enumerate every target, packet, or item yourself. Packet keys support the `COSMOS_ALL` wildcard; item keys support shell-style globs. Expansion happens server-side when the `add` (or `remove`) request is processed, and keys you are not authorized for are silently skipped.

### COSMOS_ALL packet wildcard

<span class="badge badge--secondary since-right">Since 7.0.0</span>

Use `COSMOS_ALL` in a **packet** key (the `packets` array) in place of the target name, the packet name, or both:

| Key form                                          | Expands to                      |
| ------------------------------------------------- | ------------------------------- |
| `MODE__CMDORTLM__COSMOS_ALL[__VALUETYPE]`         | Every packet of every target    |
| `MODE__CMDORTLM__TARGET__COSMOS_ALL[__VALUETYPE]` | Every packet of a single target |

When the **target** is `COSMOS_ALL`, the value type takes the packet-name position, e.g. `DECOM__TLM__COSMOS_ALL__CONVERTED` means "all telemetry packets of all targets, converted values". Omit the trailing value type to receive all value types as stored.

Examples:

- `DECOM__CMD__COSMOS_ALL__CONVERTED` — every command packet of every target (decommutated, converted)
- `DECOM__TLM__COSMOS_ALL` — every telemetry packet of every target (all value types)
- `RAW__TLM__INST__COSMOS_ALL` — every raw telemetry packet of the `INST` target
- `DECOM__TLM__INST__COSMOS_ALL__CONVERTED` — every telemetry packet of `INST`, converted

Notes:

- The `UNKNOWN` target is skipped except in `RAW` mode.
- `COSMOS_ALL` is only expanded in **packet** keys, not item keys.

<Tabs groupId="script-language">
<TabItem value="python" label="Python">

```python
from openc3.script.web_socket_api import StreamingWebSocketApi

# Stream every command sent by any target, in realtime
with StreamingWebSocketApi() as api:
    api.add(packets=["DECOM__CMD__COSMOS_ALL__CONVERTED"])
    while True:
        for cmd in api.read():
            print(cmd)
```

</TabItem>
<TabItem value="ruby" label="Ruby">

```ruby
require 'openc3'
require 'openc3/script/web_socket_api'

# Stream every command sent by any target, in realtime
OpenC3::StreamingWebSocketApi.new do |api|
  api.add(packets: ['DECOM__CMD__COSMOS_ALL__CONVERTED'])
  while true
    api.read.each { |cmd| puts cmd }
  end
end
```

</TabItem>
</Tabs>

### Item globs

<span class="badge badge--secondary since-right">Since 7.1.0</span>

**Item** keys (the `items` array) may use shell-style glob patterns (`*`, `?`, `[...]`) in the packet-name and item-name positions. Matching is case-insensitive.

Examples:

- `DECOM__TLM__INST__HEALTH_STATUS__TEMP*__CONVERTED` — all items in `HEALTH_STATUS` whose name starts with `TEMP`
- `DECOM__TLM__INST__*__RECEIVED_COUNT__CONVERTED` — the `RECEIVED_COUNT` item from every `INST` packet that has one
- `DECOM__TLM__INST__LATEST__TEMP*__CONVERTED` — `LATEST` resolves each matching item to the packet that most recently updated it

Array subscripts are treated literally: `ARY[0]` matches the element `ARY[0]`, while a range like `ARY[1-3]` is still interpreted as a glob character class.

<Tabs groupId="script-language">
<TabItem value="python" label="Python">

```python
from openc3.script.web_socket_api import StreamingWebSocketApi

with StreamingWebSocketApi() as api:
    api.add(items=["DECOM__TLM__INST__HEALTH_STATUS__TEMP*__CONVERTED"])
    for _ in range(5):
        print(api.read())
```

</TabItem>
<TabItem value="ruby" label="Ruby">

```ruby
require 'openc3'
require 'openc3/script/web_socket_api'

OpenC3::StreamingWebSocketApi.new do |api|
  api.add(items: ['DECOM__TLM__INST__HEALTH_STATUS__TEMP*__CONVERTED'])
  5.times do
    puts api.read
  end
end
```

</TabItem>
</Tabs>

## StreamingApi Architecture

The Streaming API is a server-side subsystem within the `openc3-cosmos-cmd-tlm-api` Rails microservice that provides real-time and historical telemetry/command data streaming to web clients over WebSockets (ActionCable). It supports streaming individual telemetry items, whole packets, and aggregated (reduced) data from multiple data sources: Valkey (Redis) streams, QuestDB (time-series database), and S3-compatible bucket log files.

## Architecture Diagram

```
┌─────────────────────────────────────────────────────────────────────┐
│                        Web Client (Browser)                        │
│                    Vue.js Frontend (ActionCable JS)                 │
└───────────────────────────────┬─────────────────────────────────────┘
                                │ WebSocket (AnyCable)
                                ▼
┌─────────────────────────────────────────────────────────────────────┐
│                     StreamingChannel (ActionCable)                  │
│  app/channels/streaming_channel.rb                                 │
│  - subscribed() → creates StreamingApi instance                    │
│  - add(data) → delegates to StreamingApi#add                       │
│  - remove(data) → delegates to StreamingApi#remove                 │
│  - unsubscribed() → calls StreamingApi#kill                        │
└───────────────────────────────┬─────────────────────────────────────┘
                                │
                                ▼
┌─────────────────────────────────────────────────────────────────────┐
│                        StreamingApi                                 │
│  app/models/streaming_api.rb                                       │
│  - Orchestrates streaming threads                                  │
│  - Manages 0..1 RealtimeStreamingThread                            │
│  - Manages 0..N LoggedStreamingThread instances                    │
│  - Broadcasts results via ActionCable                              │
└───────────┬───────────────────┬─────────────────────────────────────┘
            │                   │
            ▼                   ▼
┌─────────────────────┐ ┌────────────────────────────────────────────┐
│ RealtimeStreaming-   │ │ LoggedStreamingThread                      │
│ Thread               │ │ app/models/logged_streaming_thread.rb      │
│ app/models/realtime_ │ │ - Reads from QuestDB (TSDB mode)           │
│ streaming_thread.rb  │ │ - Reads from Valkey (STREAM mode)          │
│ - Reads from Valkey  │ │ - Reads from S3 files (RAW packets)        │
│   streams in real-   │ │ - Hands off to realtime when caught up     │
│   time               │ │                                            │
└──────────┬──────────┘ └────┬──────────────┬───────────────────────┘
           │                 │              │
           ▼                 ▼              ▼
    ┌──────────┐   ┌──────────────┐  ┌──────────────────────┐
    │  Valkey   │   │   QuestDB    │  │ S3 Bucket Log Files  │
    │  Streams  │   │   (TSDB)     │  │ (via BucketFileCache │
    │           │   │              │  │  + PacketLogReader)  │
    └──────────┘   └──────────────┘  └──────────────────────┘
```

## File Reference

### Primary Files (cmd-tlm-api/app/models/)

| File                              | Class                       | Purpose                                                                                                                                         |
| --------------------------------- | --------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------- |
| `streaming_api.rb`                | `StreamingApi`              | Top-level orchestrator. Manages thread lifecycle, item collections, and result transmission.                                                    |
| `streaming_thread.rb`             | `StreamingThread`           | Abstract base class for streaming threads. Contains shared logic for Redis reading, message handling, batch transmission, and object lifecycle. |
| `realtime_streaming_thread.rb`    | `RealtimeStreamingThread`   | Subclass of `StreamingThread`. Continuously reads from Valkey streams for live data.                                                            |
| `logged_streaming_thread.rb`      | `LoggedStreamingThread`     | Subclass of `StreamingThread`. Reads historical data from QuestDB and/or Valkey, then hands off to realtime.                                    |
| `streaming_object.rb`             | `StreamingObject`           | Data class representing a single streaming subscription item (one item or one packet).                                                          |
| `streaming_object_collection.rb`  | `StreamingObjectCollection` | Thread-safe collection of `StreamingObject` instances, indexed by topic, id, and type.                                                          |
| `streaming_object_file_reader.rb` | `StreamingObjectFileReader` | Reads raw packet data from S3 bucket log files in time order across multiple files.                                                             |

### Channel Files (cmd-tlm-api/app/channels/)

| File                              | Class                          | Purpose                                                                           |
| --------------------------------- | ------------------------------ | --------------------------------------------------------------------------------- |
| `streaming_channel.rb`            | `StreamingChannel`             | ActionCable channel. Entry point for WebSocket streaming requests.                |
| `application_cable/connection.rb` | `ApplicationCable::Connection` | WebSocket connection authentication. Authorizes via token and assigns UUID/scope. |
| `application_cable/channel.rb`    | `ApplicationCable::Channel`    | Base ActionCable channel class.                                                   |

### Core Library Files (openc3/lib/openc3/)

| File                                 | Class                             | Purpose                                                                                                                  |
| ------------------------------------ | --------------------------------- | ------------------------------------------------------------------------------------------------------------------------ |
| `topics/topic.rb`                    | `OpenC3::Topic`                   | Delegates to `EphemeralStore` (Valkey). Provides `read_topics`, `get_oldest_message`, `get_last_offset`.                 |
| `utilities/questdb_client.rb`        | `OpenC3::QuestDBClient`           | QuestDB utility: value encoding/decoding, table/column name sanitization, timestamp formatting, sentinel value handling. |
| `utilities/bucket_file_cache.rb`     | `BucketFileCache` / `BucketFile`  | Singleton cache for S3 bucket files. Downloads, caches locally, manages disk usage and file lifecycle.                   |
| `logs/buffered_packet_log_reader.rb` | `OpenC3::BufferedPacketLogReader` | Reads packet log files with buffering to enable time-ordered reading across multiple files.                              |
| `packets/json_packet.rb`             | `OpenC3::JsonPacket`              | Represents a decommutated packet as JSON. Provides `read()` and `read_all()` for extracting item values.                 |
| `utilities/authorization.rb`         | `OpenC3::Authorization`           | Authorization mixin. Provides `authorize()` method for permission checks.                                                |
| `models/target_model.rb`             | `OpenC3::TargetModel`             | Target configuration model. Provides `get_item_to_packet_map()`, `packet()`, `packet_item()`.                            |
| `utilities/bucket_utilities.rb`      | `OpenC3::BucketUtilities`         | S3 bucket utilities. Provides `files_between_time()` for finding log files in time ranges.                               |

### Test File

| File                                | Purpose                                                                             |
| ----------------------------------- | ----------------------------------------------------------------------------------- |
| `spec/models/streaming_api_spec.rb` | RSpec tests covering realtime, logged, file-based, and reduced streaming scenarios. |

---

## Data Structures

### StreamingObject

Represents a single subscription to either a telemetry/command item or a whole packet.

```ruby
class StreamingObject
  attr_reader :key            # Full key string, e.g. "DECOM__TLM__INST__ADCS__Q1__CONVERTED"
  attr_reader :stream_mode    # Symbol: :RAW, :DECOM, :REDUCED_MINUTE, :REDUCED_HOUR, :REDUCED_DAY
  attr_reader :cmd_or_tlm     # Symbol: :CMD or :TLM
  attr_reader :target_name    # String: target name, e.g. "INST"
  attr_reader :packet_name    # String: packet name, e.g. "ADCS"
  attr_reader :item_name      # String or nil: item name (nil for whole packets)
  attr_reader :value_type     # Symbol: :RAW, :CONVERTED, :FORMATTED, :PURE
  attr_reader :reduced_type   # Symbol or nil: :MIN, :MAX, :AVG, :STDDEV (reduced modes only)
  attr_accessor :start_time   # Integer or nil: nanoseconds from epoch
  attr_accessor :end_time     # Integer or nil: nanoseconds from epoch
  attr_accessor :offset       # String: Valkey stream offset, e.g. "1614890937274-0"
  attr_reader :topic          # String: Valkey topic, e.g. "DEFAULT__DECOM__{INST}__ADCS"
  attr_reader :id             # String: unique id, e.g. "ITEM__DECOM__TLM__INST__ADCS__Q1__CONVERTED"
  attr_reader :realtime       # Boolean: true if end_time is nil or in the future
  attr_reader :item_key       # String or nil: client-provided key for result mapping
  attr_reader :time_type      # Symbol: :PACKET or :RECEIVED, which timestamp start_time / end_time apply to
end
```

**Key Format (Items):**

```
MODE__CMDORTLM__TARGET__PACKET__ITEM__VALUETYPE[__REDUCEDTYPE]
```

Examples:

- `DECOM__TLM__INST__ADCS__Q1__CONVERTED`
- `REDUCED_MINUTE__TLM__INST__PARAMS__VALUE1__RAW__AVG`

**Key Format (Packets):**

```
MODE__CMDORTLM__TARGET__PACKET__VALUETYPE
```

Examples:

- `RAW__TLM__INST__PARAMS`
- `DECOM__TLM__INST__PARAMS__CONVERTED`

**Topic Format:**

```
SCOPE__TYPE__{TARGET}__PACKET
```

Where TYPE is: `TELEMETRY`, `COMMAND`, `DECOM`, `DECOMCMD`, `REDUCED_MINUTE`, `REDUCED_HOUR`, or `REDUCED_DAY`.

Example: `DEFAULT__DECOM__{INST}__ADCS`

**ID Format:**

- Items: `ITEM__<key>`
- Packets: `PACKET__<key>`

### StreamingObjectCollection

Thread-safe collection that indexes StreamingObjects for efficient lookup.

```ruby
class StreamingObjectCollection
  @objects                  # Array<StreamingObject> - all objects
  @objects_by_id            # Hash{String => StreamingObject} - lookup by object.id
  @topics_and_offsets       # Hash{String => String} - topic => latest offset
  @item_objects_by_topic    # Hash{String => Array<StreamingObject>} - items grouped by topic
  @packet_objects_by_topic  # Hash{String => Array<StreamingObject>} - packets grouped by topic
  @includes_realtime        # Boolean - true if any object has realtime == true
  @mutex                    # Mutex - protects all internal state
end
```

**Offset management:** Both `add()` and `topics_offsets_and_objects()` use max-offset-per-topic logic: when multiple objects share a topic, the highest offset is kept. This ensures `XREAD` starts from the most advanced position, avoiding re-reading messages already processed by all objects on that topic. The `topics_offsets_and_objects()` method rebuilds the offset map from scratch on each call to reflect the latest object offsets.

### Client Request Format (add)

```json
{
  "scope": "DEFAULT",
  "token": "<auth_token>",
  "start_time": 1614890937274290500,
  "end_time": 1614891537276524900,
  "time_type": "PACKET",
  "include_times": true,
  "items": [
    ["DECOM__TLM__INST__ADCS__Q1__CONVERTED", "optional_item_key"],
    ["DECOM__TLM__INST__ADCS__Q2__RAW", null]
  ],
  "packets": ["RAW__TLM__INST__PARAMS", "DECOM__TLM__INST__PARAMS__CONVERTED"]
}
```

- `start_time`: 64-bit nanoseconds from Unix epoch. Omit for realtime-only.
- `end_time`: 64-bit nanoseconds from Unix epoch. Omit to stream indefinitely.
- `time_type`: `PACKET` (default) or `RECEIVED`. Selects whether `start_time` and `end_time` apply to the packet time or the received time, and which of them is returned as `__time`. TSDB queries filter on that column, and with `RECEIVED` they also sort by it. A `RECEIVED` query first looks up the packet time range of the rows received in the range and adds it to the filter, so QuestDB can skip partitions outside it. `RECEIVED` is not supported for historical `RAW` packets.
  Subscribing to the same key with both time types creates two separate subscriptions. A `remove` request with a `time_type` only removes that one, and without one removes both.
- `include_times`: `true` to add `__packet_time` and `__received_time` (nanoseconds) to each non-REDUCED result. Applies to every result on the connection once set. Omit it to keep results smaller.
- `items`: Array of `[key, item_key]` pairs. `item_key` is used as the key in result JSON (defaults to key string if null).
- `packets`: Array of key strings for whole-packet streaming.

### Result Transmission Format

Results are broadcast as JSON arrays via ActionCable. Each entry is one of:

**Item Result:**

```json
{
  "__type": "ITEMS",
  "__time": 1614890937274290500,
  "COSMOS_EXTRA": "{...}",
  "item_key_1": 42.5,
  "item_key_2": "ENABLED"
}
```

**Packet Result (decom/raw):**

```json
{
  "__type": "PACKET",
  "__packet": "RAW__TLM__INST__PARAMS",
  "__time": 1614890937274290500,
  "buffer": "<base64_encoded>"
}
```

**Stream Complete Marker:**

```json
[]
```

An empty array signals that all streaming threads have completed.

---

## Thread Model

### Thread Hierarchy

```
ActionCable WebSocket Connection (managed by AnyCable/Rails)
  └── StreamingApi instance (1 per WebSocket subscription)
        ├── RealtimeStreamingThread (0 or 1, singleton per StreamingApi)
        │     └── Ruby Thread: runs redis_thread_body() in a loop
        └── LoggedStreamingThread[] (0..N, one per add() call with start_time)
              └── Ruby Thread: runs thread_body() in a loop
                    (cycles through SETUP → TSDB → STREAM modes)
```

### Thread 1: RealtimeStreamingThread

**File:** `realtime_streaming_thread.rb` (extends `streaming_thread.rb`)

**Lifecycle:**

1. Created when `add()` is called with no `start_time`, or when `end_time` is in the future.
2. At most one instance exists per `StreamingApi`. New add requests merge into the existing thread's collection.
3. Runs `redis_thread_body()` in an infinite loop.
4. Stops when all objects are removed or `kill()` is called.

**Behavior:**

- Calls `OpenC3::Topic.read_topics()` (Valkey XREAD) with a 500ms timeout.
- Skips stored packets (`msg_hash["stored"] == true`).
- Processes items and packets from each message.
- Batches results up to `@max_batch_size` (default 100) before transmitting.
- Calls `check_for_completed_objects()` when no data is received (to detect wall-clock end-time expiry).

### Thread 2: LoggedStreamingThread

**File:** `logged_streaming_thread.rb` (extends `streaming_thread.rb`)

**Lifecycle:**

1. Created when `add()` is called with a `start_time`.
2. Multiple instances can exist simultaneously (one per `add()` call with `start_time`).
3. Progresses through three modes: `SETUP` → `TSDB` or `STREAM` → `STREAM`.
4. After catching up, hands off objects to the `RealtimeStreamingThread` (if the objects have no `end_time` or `end_time` is in the future).
5. Stops when all objects expire or handoff completes.

**Mode: SETUP** (`setup_thread_body`)

- Validates that `start_time` is not more than 1 minute in the future.
- Queries Valkey for the oldest message on the first object's topic.
- Decision logic:
  - The oldest time is the packet time, or the received time when `time_type` is `RECEIVED`.
  - If `start_time < oldest_time_in_valkey` → switch to **TSDB** mode (data is too old for Valkey).
  - If `start_time >= oldest_time_in_valkey` → switch to **STREAM** mode (data is in Valkey). Calculates a Valkey stream offset by interpolating between Redis time and packet time.
  - If no data in Valkey → switch to **TSDB** mode.

**Mode: TSDB** (`tsdb_thread_body`)

- Separates objects into regular items, reduced items, and packets.
- Regular items: Queries QuestDB with `SELECT` + `ASOF JOIN` across tables, type-aware decoding via `QuestDBClient.decode_value()`.
- Reduced items: Queries QuestDB with `SAMPLE BY` aggregation (min, max, avg, stddev) at minute/hour/day intervals.
- Packets:
  - RAW packets → reads from S3 log files via `StreamingObjectFileReader`.
  - DECOM packets → queries QuestDB with `SELECT *`.
  - REDUCED packets → queries QuestDB with `SAMPLE BY`.
- Uses paginated queries (`LIMIT min, max`) with batch size of 600.
- Retries on `IOError` or `PG::Error` up to 5 times with connection reset.
- Tracks the latest packet timestamp per topic in `@last_tsdb_times` (Hash{topic => nanoseconds}).
- After completion, calls `bridge_tsdb_to_stream()` to calculate Valkey stream offsets, then switches to **STREAM** mode.

**TSDB→STREAM Bridge** (`bridge_tsdb_to_stream`)

The offset interpolation between TSDB packet timestamps and Valkey stream IDs is approximate (Valkey IDs are wall-clock insertion times, while packet times are generation times). To prevent gaps:

1. For each topic with recorded TSDB data, queries `OpenC3::Topic.get_oldest_message(topic)` to get the reference mapping between Valkey stream ID and packet timestamp.
2. Applies the same linear interpolation formula as `setup_thread_body`: `offset = ((last_tsdb_time - TSDB_STREAM_OVERLAP_NSEC + delta) / 1_000_000).to_s + '-0'`.
3. Subtracts a 2-second overlap buffer (`TSDB_STREAM_OVERLAP_NSEC`) to ensure the Valkey read starts before where TSDB left off. The overlap filtering in `redis_thread_body` deduplicates.
4. Sets each object's offset to the calculated value for its topic. Topics without TSDB data retain their existing offsets.

**Mode: STREAM** (`redis_thread_body` overridden from `StreamingThread`)

- On the first iteration after TSDB→STREAM transition, filters overlap per topic: messages with `time <= @last_tsdb_times[topic]` are skipped (offsets still advance). Once a message passes the filter for a topic, that topic's filter is cleared.
- After all per-topic filters are cleared, delegates to the parent `redis_thread_body` (same as RealtimeStreamingThread).
- After each iteration, calls `attempt_handoff_to_realtime()` to transfer objects.

### Thread 3: BucketFileCache Thread

**File:** `openc3/lib/openc3/utilities/bucket_file_cache.rb`

**Lifecycle:** Singleton background thread, created on first access. Lives for the duration of the process.

**Behavior:**

- Dequeues files from `@queued_bucket_files` and downloads them from S3 to local temp directory.
- Manages disk usage up to `MAX_DISK_USAGE` (default 20GB, configurable via `OPENC3_BUCKET_FILE_CACHE_SIZE`).
- Periodically age-checks files (every 3600 seconds) and deletes unreserved files older than 4 hours.

`StreamingObjectFileReader` and `MessageFileReader` merge log files in start time order and only open (reserve) a file once the merge reaches its start time, so a request keeps only the files that overlap the current read time open. Each reader queues only the next `OPENC3_STREAMING_PREFETCH_FILES` files (default 10, negative values are treated as 0) for background download rather than every file in the range. Once every listed file has been opened, the next read lists the bucket one more time to pick up files uploaded since the stream started, and queues those for download too.

### Thread Synchronization

| Mutex                                | Scope                                     | Protects                                                                                                  |
| ------------------------------------ | ----------------------------------------- | --------------------------------------------------------------------------------------------------------- |
| `StreamingApi#@mutex`                | Per StreamingApi instance                 | `@realtime_thread`, `@logged_threads` array, handoff operations                                           |
| `StreamingObjectCollection#@mutex`   | Per collection                            | `@objects`, `@objects_by_id`, `@topics_and_offsets`, `@item_objects_by_topic`, `@packet_objects_by_topic` |
| `LoggedStreamingThread.@@conn_mutex` | Class-level (shared across all instances) | `@@conn` - shared PG::Connection to QuestDB                                                               |
| `BucketFileCache.@@mutex`            | Singleton                                 | `@queued_bucket_files`, `@bucket_file_hash`, `@current_disk_usage`                                        |
| `BucketFile#@mutex`                  | Per file                                  | `@reservation_count`, `@local_path`, file retrieval                                                       |

### Thread Shutdown (`kill`)

1. Calls `stop()` on the realtime thread and all logged threads (sets `@cancel_thread = true`).
2. Waits up to ~1.1 seconds for each thread to exit (polling at 10ms intervals).
3. Clears references: `@realtime_thread = nil`, `@logged_threads = []`.
4. Threads self-cleanup via `ensure` block calling `@streaming_api.complete_thread(self)`.

---

## Data Flow

### Realtime Streaming (no start_time)

```
Client add(data) →
  StreamingApi#add →
    Build StreamingObjectCollection →
    Create/reuse RealtimeStreamingThread →
      Loop:
        OpenC3::Topic.read_topics (Valkey XREAD, 500ms timeout) →
        For each message:
          Skip if stored == true
          handle_message() → handle_json_packet() or handle_raw_packet() →
          Batch results up to max_batch_size →
        transmit_results() →
          ActionCable.server.broadcast(subscription_key, results)
```

### Historical → Realtime Streaming (with start_time, no end_time)

```
Client add(data) →
  StreamingApi#add →
    Build StreamingObjectCollection →
    Create LoggedStreamingThread →
      SETUP: Check Valkey for oldest message →
        If data too old → TSDB mode:
          Query QuestDB (items, packets, reduced) →
          Track @last_tsdb_times per topic →
          Transmit batched results →
          bridge_tsdb_to_stream():
            For each topic with TSDB data:
              Look up oldest Valkey message for that topic →
              Interpolate offset with 2s overlap buffer →
              Set object offsets for that topic →
          Switch to STREAM mode
        If data in Valkey → STREAM mode:
          Calculate start offset →
      STREAM mode:
        redis_thread_body() reads from Valkey →
          If @last_tsdb_times has entries for this topic:
            Skip messages with time <= last_tsdb_time (advance offsets) →
            Clear filter once past overlap →
          Process and transmit batched results →
      attempt_handoff_to_realtime() →
        StreamingApi#handoff_to_realtime() →
          Transfer objects to RealtimeStreamingThread →
          LoggedStreamingThread exits
```

### Historical Only (with start_time and past end_time)

```
Client add(data) →
  StreamingApi#add →
    Build StreamingObjectCollection →
    Create LoggedStreamingThread →
      SETUP → TSDB/STREAM →
        Stream data within time range →
        objects_active?() detects end_time exceeded →
        finish() removes completed objects →
        Thread exits →
        complete_thread() →
          transmit_results([], force: true)  (empty array = stream complete)
```

### LATEST Item Resolution

When an item key contains `LATEST` as the packet name (e.g., `DECOM__TLM__INST__LATEST__TEMP1__CONVERTED`), the `build_item_collection()` method resolves it:

1. Calls `OpenC3::TargetModel.get_item_to_packet_map(target_name)` to find all packets containing that item.
2. Creates one `StreamingObject` per packet, each sharing the same `item_key` for result mapping.
3. The client receives whichever packet updates first (all map to the same output key).

### Handoff: Logged → Realtime

The handoff mechanism in `StreamingThread#handoff()` compares offsets between the logged thread's collection and the realtime thread's collection:

1. For each topic in the logged collection (indexed by `index`):
   - Looks up the topic's position in the realtime collection (`my_index = my_topics.index(topic)`).
   - If the realtime thread has the same topic and the logged offset (`offsets[index]`) >= realtime offset (`my_offsets[my_index]`) → **caught up**, transfer objects.
   - If the realtime thread doesn't have this topic → **new topic**, transfer objects.
   - If the logged offset < realtime offset → **not caught up**, keep in logged thread.
2. Objects are moved from the logged collection to the realtime collection.
3. If all objects are transferred, the logged thread cancels itself.

**Note:** The offset comparison uses `my_index` (the topic's position in the realtime collection) to look up `my_offsets`, not `index` (the logged collection's position). These differ when the two collections have topics in different orders.

---

## Data Sources

### 1. Valkey (Redis) Streams

- **Used by:** `RealtimeStreamingThread`, `LoggedStreamingThread` (STREAM mode)
- **Access:** `OpenC3::Topic.read_topics()` (wraps `EphemeralStore.read_topics` / Valkey XREAD)
- **Topics:** `SCOPE__TYPE__{TARGET}__PACKET` (e.g., `DEFAULT__DECOM__{INST}__ADCS`)
- **Message Fields:**
  - `time` - packet timestamp (nanoseconds)
  - `stored` - boolean, true for non-realtime packets
  - `buffer` - raw binary data (RAW mode)
  - `json_data` - JSON string of decommutated values (DECOM mode)
  - `extra` - optional JSON metadata (COSMOS_EXTRA)

### 2. QuestDB (Time-Series Database)

- **Used by:** `LoggedStreamingThread` (TSDB mode)
- **Access:** `PG::Connection` via PostgreSQL wire protocol
- **Connection:** Shared class-level `@@conn` protected by `@@conn_mutex`
- **Environment Variables:**
  - `OPENC3_TSDB_HOSTNAME` - QuestDB host
  - `OPENC3_TSDB_QUERY_PORT` - PostgreSQL query port
  - `OPENC3_TSDB_USERNAME` / `OPENC3_TSDB_PASSWORD` - credentials
- **Table Names:** `CMDORTLM__TARGET__PACKET` (sanitized), e.g., `TLM__INST__PARAMS`
- **Query Patterns:**
  - Items: `SELECT col1, col2, ... FROM T0 [ASOF JOIN T1 ...] WHERE T0.PACKET_TIMESECONDS >= X LIMIT min, max`
  - Packets: `SELECT * FROM table WHERE PACKET_TIMESECONDS >= X LIMIT min, max`
  - Reduced: `SELECT min(col), max(col), avg(col), stddev(col) FROM table WHERE ... SAMPLE BY 1m|1h|1d ALIGN TO CALENDAR ORDER BY PACKET_TIMESECONDS LIMIT min, max`
- **Type Mapping:** Uses `PG::BasicTypeMapForResults` for automatic type conversion, plus `QuestDBClient.decode_value()` for COSMOS-specific types (arrays, blocks, 64-bit integers, sentinel float values).
- **Retry Logic:** Up to 5 retries on `IOError` or `PG::Error`, with connection reset between retries.

### 3. S3 Bucket Log Files

- **Used by:** `LoggedStreamingThread` → `StreamingObjectFileReader` (RAW packet mode only)
- **Access:** `BucketFileCache` (singleton) → `OpenC3::Bucket` (S3 client)
- **File Format:** Compressed binary log files (`.bin.gz`) in bucket paths like:
  ```
  SCOPE/stream_mode_logs/cmd_or_tlm/TARGET/YYYYMMDD/TIMESTAMP__TIMESTAMP__SCOPE__TARGET__PACKET__rt__mode.bin.gz
  ```
- **Reading:** `BufferedPacketLogReader` with a buffer depth of 10 packets for time-ordered merging across multiple files.
- **File Discovery:** `OpenC3::BucketUtilities.files_between_time()` lists files whose time ranges overlap the requested period.

---

## Configuration

| Environment Variable            | Default              | Purpose                                      |
| ------------------------------- | -------------------- | -------------------------------------------- |
| `OPENC3_LOGS_BUCKET`            | -                    | S3 bucket name for log files                 |
| `OPENC3_TSDB_HOSTNAME`          | -                    | QuestDB hostname                             |
| `OPENC3_TSDB_QUERY_PORT`        | -                    | QuestDB PostgreSQL wire protocol port        |
| `OPENC3_TSDB_USERNAME`          | -                    | QuestDB username                             |
| `OPENC3_TSDB_PASSWORD`          | -                    | QuestDB password                             |
| `OPENC3_BUCKET_FILE_CACHE_SIZE` | `20000000000` (20GB) | Max local disk usage for cached bucket files |

| Constant                               | Value              | Location                  | Purpose                                                                                                         |
| -------------------------------------- | ------------------ | ------------------------- | --------------------------------------------------------------------------------------------------------------- |
| `ALLOWABLE_START_TIME_OFFSET_NSEC`     | 60 seconds (in ns) | `LoggedStreamingThread`   | Max allowed start_time in the future                                                                            |
| `TSDB_STREAM_OVERLAP_NSEC`             | 2 seconds (in ns)  | `LoggedStreamingThread`   | Overlap buffer when bridging from TSDB to Valkey stream. Ensures no gaps from offset interpolation imprecision. |
| `max_batch_size` (realtime)            | 100                | `StreamingThread`         | Max results per ActionCable broadcast (realtime)                                                                |
| `max_batch_size` (logged)              | 600                | `LoggedStreamingThread`   | Max results per ActionCable broadcast (historical)                                                              |
| `BucketFile::MAX_AGE_SECONDS`          | 14400 (4 hours)    | `BucketFileCache`         | Max age for unreserved cached files                                                                             |
| `BucketFileCache::CHECK_TIME_SECONDS`  | 3600 (1 hour)      | `BucketFileCache`         | Interval for age-checking cached files                                                                          |
| `BufferedPacketLogReader buffer_depth` | 10                 | `BufferedPacketLogReader` | Number of packets buffered for time-ordered reading                                                             |

---

## Error Handling

- **Authorization errors** (`OpenC3::AuthError`, `OpenC3::ForbiddenError`): Caught in `StreamingChannel`, transmit `{"error": "unauthorized"}` and reject the subscription.
- **General errors in `StreamingChannel`**: Transmit `{"error": "ClassName:message"}` and reject the subscription.
- **Thread crashes**: Caught by `rescue => e` in `StreamingThread#start`. Logs error and calls `complete_thread(self)` via `ensure` block.
- **QuestDB connection errors** (`IOError`, `PG::Error`): Retry up to 5 times with connection reset. Raise after 5th retry.
- **S3 retrieval errors**: `BucketFile#retrieve` retries up to 3 times with 1-second sleep between attempts.
- **Start time too far in future**: `LoggedStreamingThread` finishes objects and cancels if `start_time` exceeds current time by more than 60 seconds.
