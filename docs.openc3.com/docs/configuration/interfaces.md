---
sidebar_position: 6
title: Interfaces
description: Built-in COSMOS interfaces including how to create one
sidebar_custom_props:
  myEmoji: 💡
---

## Overview

Interfaces are the connection to the external embedded systems called [targets](target). Interfaces are defined by the top level [INTERFACE](plugins.md#interface-1) keyword in the plugin.txt file.

Interface classes provide the code that COSMOS uses to receive real-time telemetry from targets and to send commands to targets. The interface that a target uses could be anything (TCP/IP, serial, MQTT, SNMP, etc.), therefore it is important that this is a customizable portion of any reusable Command and Telemetry System. Fortunately the most common form of interfaces are over TCP/IP sockets, and COSMOS provides interface solutions for these. This guide will discuss how to use these interface classes, and how to create your own. Note that in most cases you can extend interfaces with [Protocols](protocols.md) rather than implementing a new interface.

:::info[Interface and Routers Are Very Similar]
Note that Interfaces and Routers are very similar and share the same configuration parameters. Routers are simply Interfaces which route an existing Interface's telemetry data out to the connected target and routes the connected target's commands back to the original Interface's target.
:::

### Protocols

Protocols define the behaviour of an Interface, including differentiating packet boundaries and modifying data as necessary. See [Protocols](protocols) for more information.

### Accessors

Accessors are responsible for reading and writing the buffer which is transmitted by the interface to the target. See [Accessors](accessors) for more information.

For more information about how Interfaces fit with Protocols and Accessors see [Interoperability Without Standards](https://www.openc3.com/news/interoperability-without-standards).

## Mapping Targets to Interfaces

Targets and interfaces have a **many-to-many** relationship. A single interface can serve many targets, and a single target can be mapped to more than one interface (for example one interface for commands and a different interface for telemetry). Mappings are established with the MAP keywords placed beneath an [INTERFACE](plugins.md#interface-1) (or [ROUTER](plugins.md#router-1)) definition:

- [MAP_TARGET](plugins.md#map_target) - map a target for both commands and telemetry
- [MAP_CMD_TARGET](plugins.md#map_cmd_target) - map a target for commands only
- [MAP_TLM_TARGET](plugins.md#map_tlm_target) - map a target for telemetry only

Each MAP keyword accepts an optional second parameter, `ENABLED` or `DISABLED`, which sets the initial state of the target (the default is `ENABLED`). Mapping a target as `DISABLED` keeps the association in place but stops commands from being sent and telemetry from being received over that interface until the mapping is enabled. This is useful when a target should be mapped to multiple interfaces but only active on one of them at a time.

<Tabs groupId="script-language">
<TabItem value="python" label="Python">

```cosmos
INTERFACE PRIMARY_INT openc3/interfaces/tcpip_client_interface.py host.docker.internal 8080 8081 10.0 nil BURST
  MAP_TARGET INST            # INST is active on PRIMARY_INT for cmd and tlm
  MAP_TARGET INST2 DISABLED  # INST2 is mapped but inactive until enabled
INTERFACE BACKUP_INT openc3/interfaces/tcpip_client_interface.py host.docker.internal 9080 9081 10.0 nil BURST
  MAP_TARGET INST2 DISABLED  # INST2 is also mapped here, enable one when needed
```

</TabItem>
<TabItem value="ruby" label="Ruby">

```cosmos
INTERFACE PRIMARY_INT tcpip_client_interface.rb host.docker.internal 8080 8081 10.0 nil BURST
  MAP_TARGET INST            # INST is active on PRIMARY_INT for cmd and tlm
  MAP_TARGET INST2 DISABLED  # INST2 is mapped but inactive until enabled
INTERFACE BACKUP_INT tcpip_client_interface.rb host.docker.internal 9080 9081 10.0 nil BURST
  MAP_TARGET INST2 DISABLED  # INST2 is also mapped here, enable one when needed
```

</TabItem>
</Tabs>

The enabled state can be changed at runtime from a script using [interface_target_enable](../guides/scripting-api#interface_target_enable) and [interface_target_disable](../guides/scripting-api#interface_target_disable). To move a target to a different interface entirely, use [map_target_to_interface](../guides/scripting-api#map_target_to_interface).

## Provided Interfaces

COSMOS provides the following interfaces: TCP/IP Client, TCP/IP Server, UDP, HTTP Client, HTTP Server, MQTT, Serial and HID. The interface to use is defined by the [INTERFACE](plugins.md#interface) and [ROUTER](plugins.md#router) keywords.

:::note[Interface Keywords]
See [Interface Modifiers](plugins.md#interface-modifiers) for a description of the keywords which can follow the INTERFACE keyword.
:::

COSMOS Enterprise provides the following interfaces: SNMP, SNMP Trap, gRPC, InfluxDB.

### All Interface Options

The following options apply to all interfaces. Options are added directly beneath the interface definition as shown in the example.

#### PERIODIC_CMD

Command to send at periodic intervals. Takes 3 parameters: LOG/DONT_LOG, the interval in seconds, and the actual command to send as a string.

<Tabs groupId="script-language">
<TabItem value="python" label="Python">

```cosmos
INTERFACE INTERFACE_NAME openc3/interfaces/tcpip_client_interface.py host.docker.internal 8080 8080 10.0 10.0
  # Send the 'INST2 COLLECT with TYPE NORMAL' command every 10s and output to the CmdTlmServer messages
  OPTION PERIODIC_CMD DONT_LOG 10.0 "INST2 COLLECT with TYPE NORMAL"
```

</TabItem>
<TabItem value="ruby" label="Ruby">

```cosmos
INTERFACE INTERFACE_NAME tcpip_client_interface.rb host.docker.internal 8080 8080 10.0 10.0
  # Send the 'INST ABORT' command every 5s and don't log in the CmdTlmServer messages
  # Note that all commands are logged in the binary logs
  OPTION PERIODIC_CMD DONT_LOG 5.0 "INST ABORT"
```

</TabItem>
</Tabs>

#### CONNECT_CMD

Command to send when the interface connects. Takes 2 parameters: LOG/DONT_LOG and the actual command to send as a string.

<Tabs groupId="script-language">
<TabItem value="python" label="Python">

```cosmos
INTERFACE INTERFACE_NAME openc3/interfaces/tcpip_client_interface.py host.docker.internal 8080 8080 10.0 10.0
  # Send the 'INST2 COLLECT with TYPE NORMAL' on connection and output to the CmdTlmServer messages
  OPTION CONNECT_CMD LOG "INST2 COLLECT with TYPE NORMAL"
```

</TabItem>
<TabItem value="ruby" label="Ruby">

```cosmos
INTERFACE INTERFACE_NAME tcpip_client_interface.rb host.docker.internal 8080 8080 10.0 10.0
  # Send the 'INST ABORT' command on connection and don't log in the CmdTlmServer messages
  # Note that all commands are logged in the binary logs
  OPTION CONNECT_CMD DONT_LOG "INST ABORT"
```

</TabItem>
</Tabs>

#### UPDATE_INTERVAL

Number of seconds to wait before writing packets to Redis. Interfaces queue the raw packet stream writes they make to Redis and flush them in a single pipelined batch every 0.1 seconds by default. Decommutated telemetry and the Current Value Table (CVT) are written separately by the decom microservice, which queues its writes the same way. Use the [DECOM_UPDATE_INTERVAL](plugins#decom_update_interval) target modifier to configure it. Raising this value reduces processor utilization for high rate data at the cost of slower updates. Lowering it gives faster updates but increases processor utilization. Setting it to 0 disables raw packet stream queuing and writes every packet to Redis immediately, which is the slowest option for high rate data. This option was previously known as `OPTIMIZE_THROUGHPUT`.

<Tabs groupId="script-language">
<TabItem value="python" label="Python">

```cosmos
INTERFACE INTERFACE_NAME openc3/interfaces/tcpip_client_interface.py host.docker.internal 8080 8080 10.0 10.0
  # Wait 0.5 second before writing packets
  OPTION UPDATE_INTERVAL 0.5
```

</TabItem>
<TabItem value="ruby" label="Ruby">

```cosmos
INTERFACE INTERFACE_NAME tcpip_client_interface.rb host.docker.internal 8080 8080 10.0 10.0
  # Wait 0.5 second before writing packets
  OPTION UPDATE_INTERVAL 0.5
```

</TabItem>
</Tabs>

#### SYNC_PACKET_COUNT_DELAY_SECONDS

Amount of time to wait before syncing packet counts across interfaces. This only applies to targets mapped to multiple interfaces like the UNKNOWN packet which is mapped to all interfaces. By default this is set to 1 second. Note that it can be set to 0 to force immediate synchronization in Redis but this results in additional Redis calls and slows the interface.

<Tabs groupId="script-language">
<TabItem value="python" label="Python">

```cosmos
INTERFACE INTERFACE_NAME openc3/interfaces/tcpip_client_interface.py host.docker.internal 8080 8080 10.0 10.0
  # Immediately sync the packet counts mapped to INTERFACE_NAME (slower)
  OPTION SYNC_PACKET_COUNT_DELAY_SECONDS 0
```

</TabItem>
<TabItem value="ruby" label="Ruby">

```cosmos
INTERFACE INTERFACE_NAME tcpip_client_interface.rb host.docker.internal 8080 8080 10.0 10.0
  # Immediately sync the packet counts mapped to INTERFACE_NAME (slower)
  OPTION SYNC_PACKET_COUNT_DELAY_SECONDS 0
```

</TabItem>
</Tabs>

#### READ_QUEUE_MAX_SIZE

Maximum number of bytes buffered on the interface read queue. The stream and UDP interfaces read their socket in a dedicated thread and push the data onto a queue so the operating system receive buffers keep getting drained (and data isn't dropped) while the packet reading thread is busy processing protocols and writing to Redis. By default up to 20MB is buffered before the read thread blocks and lets the operating system do the buffering instead. Raise this for bursty high rate data, lower it to limit how much memory the interface can hold. Each queued read is charged its own length plus a small fixed overhead for the memory the buffer itself costs, so the budget tracks memory actually held rather than just payload bytes. A single read larger than the entire budget is still queued on its own, otherwise it would never fit. Set it to 0 to disable the read thread entirely so the socket is read inline by the packet reading thread, which is how interfaces read before the read queue was added. The bytes on the queue are reported as the `interface_read_queue_bytes` metric and the number of reads holding them is reported as the interface RX Size. For the TCP/IP server interface each client connection has its own queue (each limited to READ_QUEUE_MAX_SIZE), the metric reports their total, and RX Size remains the number of packets waiting to be processed.

:::note Buffering changes flow control
Because the read thread keeps draining the socket, a sender is no longer slowed by TCP flow control until the queue is full. If the interface can't keep up, telemetry can fall behind by up to READ_QUEUE_MAX_SIZE bytes before the sender is throttled. Lower READ_QUEUE_MAX_SIZE if you'd rather the sender block sooner.
:::

Packets read through the queue are timestamped with the time their data was read from the socket, not the time they were processed, so the received time stays accurate while the queue is backed up.

:::note Sizing memory
READ_QUEUE_MAX_SIZE applies to each queue, so the memory an interface can hold is READ_QUEUE_MAX_SIZE times the number of queues. The TCP/IP server interface has one queue per connected client, so 10 clients at the default 20MB can buffer up to 200MB. All the interfaces in a microservice container share its memory, so lower READ_QUEUE_MAX_SIZE when running many interfaces or TCP/IP server interfaces that accept many clients.
:::

:::note Disconnecting
When the interface disconnects it closes the stream, which unblocks the read thread, and then waits up to 2 seconds for the thread to exit. The built in interfaces wake up their pending read when they disconnect. A custom stream whose `disconnect` doesn't unblock a pending `read` delays each disconnect by those 2 seconds. In Ruby the thread is then killed and a warning is logged. In Python the thread can't be killed, so it is left blocked until its read returns and then exits without using the data. Make sure `disconnect` wakes up any blocked `read` (for example by closing the socket or writing to a wake up pipe).
:::

:::note Custom interfaces which read the stream directly
While the read thread is running the stream's (or UDP read socket's) `read` method is redirected to the read queue. Custom interfaces and protocols which read the stream themselves, for example reading a handshake response in `connect` or an acknowledgement in `write_interface`, keep working unchanged and receive the data in the order it arrived. The read thread is the only thing reading the underlying socket. Code which bypasses `read` and accesses the underlying socket directly (for example with `select` or `recvfrom`) still competes with the read thread, so set `OPTION READ_QUEUE_MAX_SIZE 0` for those interfaces to restore the previous inline reads.
:::

<Tabs groupId="script-language">
<TabItem value="python" label="Python">

```cosmos
INTERFACE INTERFACE_NAME openc3/interfaces/tcpip_client_interface.py host.docker.internal 8080 8080 10.0 10.0
  # Buffer up to 256MB
  OPTION READ_QUEUE_MAX_SIZE 268435456
  # Or disable the read thread and read inline
  # OPTION READ_QUEUE_MAX_SIZE 0
```

</TabItem>
<TabItem value="ruby" label="Ruby">

```cosmos
INTERFACE INTERFACE_NAME tcpip_client_interface.rb host.docker.internal 8080 8080 10.0 10.0
  # Buffer up to 256MB
  OPTION READ_QUEUE_MAX_SIZE 268435456
  # Or disable the read thread and read inline
  # OPTION READ_QUEUE_MAX_SIZE 0
```

</TabItem>
</Tabs>

### TCP/IP Client Interface

The TCP/IP client interface connects to a TCP/IP socket to send commands and receive telemetry. This interface is used for targets which open a socket and wait for a connection. This is the most common type of interface.

| Parameter          | Description                                                                                                    | Required |
| ------------------ | -------------------------------------------------------------------------------------------------------------- | -------- |
| Host               | Machine name to connect to                                                                                     | Yes      |
| Write Port         | Port to write commands to (can be the same as read port). Pass nil / None to make the interface read only.     | Yes      |
| Read Port          | Port to read telemetry from (can be the same as write port). Pass nil / None to make the interface write only. | Yes      |
| Write Timeout      | Number of seconds to wait before aborting the write                                                            | Yes      |
| Read Timeout       | Number of seconds to wait before aborting the read. Pass nil / None to block on read.                          | Yes      |
| Protocol Type      | See Protocols.                                                                                                 | No       |
| Protocol Arguments | See Protocols for the arguments each stream protocol takes.                                                    | No       |

<Tabs groupId="script-language">
<TabItem value="python" label="Python">

```cosmos
INTERFACE INTERFACE_NAME openc3/interfaces/tcpip_client_interface.py host.docker.internal 8080 8081 10.0 None LENGTH 0 16 0 1 BIG_ENDIAN 4 0xBA5EBA11
INTERFACE INTERFACE_NAME openc3/interfaces/tcpip_client_interface.py host.docker.internal 8080 8080 10.0 None BURST 4 0xDEADBEEF
INTERFACE INTERFACE_NAME openc3/interfaces/tcpip_client_interface.py host.docker.internal 8080 8080 10.0 None FIXED 6 0 None true
INTERFACE INTERFACE_NAME openc3/interfaces/tcpip_client_interface.py host.docker.internal 8080 8080 10.0 10.0 TERMINATED 0x0D0A 0x0D0A true 0 0xF005BA11
INTERFACE INTERFACE_NAME openc3/interfaces/tcpip_client_interface.py host.docker.internal 8080 8080 10.0 10.0 TEMPLATE 0xA 0xA
INTERFACE INTERFACE_NAME openc3/interfaces/tcpip_client_interface.py host.docker.internal 8080 8080 10.0 None PREIDENTIFIED 0xCAFEBABE
INTERFACE INTERFACE_NAME openc3/interfaces/tcpip_client_interface.py host.docker.internal 8080 8080 10.0 10.0 # no built-in protocol
```

</TabItem>
<TabItem value="ruby" label="Ruby">

```cosmos
INTERFACE INTERFACE_NAME tcpip_client_interface.rb host.docker.internal 8080 8081 10.0 nil LENGTH 0 16 0 1 BIG_ENDIAN 4 0xBA5EBA11
INTERFACE INTERFACE_NAME tcpip_client_interface.rb host.docker.internal 8080 8080 10.0 nil BURST 4 0xDEADBEEF
INTERFACE INTERFACE_NAME tcpip_client_interface.rb host.docker.internal 8080 8080 10.0 nil FIXED 6 0 nil true
INTERFACE INTERFACE_NAME tcpip_client_interface.rb host.docker.internal 8080 8080 10.0 10.0 TERMINATED 0x0D0A 0x0D0A true 0 0xF005BA11
INTERFACE INTERFACE_NAME tcpip_client_interface.rb host.docker.internal 8080 8080 10.0 10.0 TEMPLATE 0xA 0xA
INTERFACE INTERFACE_NAME tcpip_client_interface.rb host.docker.internal 8080 8080 10.0 nil PREIDENTIFIED 0xCAFEBABE
INTERFACE INTERFACE_NAME tcpip_client_interface.rb host.docker.internal 8080 8080 10.0 10.0 # no built-in protocol
```

</TabItem>
</Tabs>

### TCP/IP Server Interface

The TCP/IP server interface creates a TCP/IP server which listens for incoming connections and dynamically creates sockets which communicate with the target. This interface is used for targets which open a socket and try to connect to a server.

NOTE: To receive connections from outside the internal docker network you need to expose the TCP port in the compose.yaml file. For example, to allow connections on port 8080 find the openc3-operator section and modify like the following example:

```yaml
openc3-operator:
  ports:
    - "127.0.0.1:8080:8080" # Open tcp port 8080
```

| Parameter          | Description                                                                           | Required |
| ------------------ | ------------------------------------------------------------------------------------- | -------- |
| Write Port         | Port to write commands to (can be the same as read port)                              | Yes      |
| Read Port          | Port to read telemetry from (can be the same as write port)                           | Yes      |
| Write Timeout      | Number of seconds to wait before aborting the write                                   | Yes      |
| Read Timeout       | Number of seconds to wait before aborting the read. Pass nil / None to block on read. | Yes      |
| Protocol Type      | See Protocols.                                                                        | No       |
| Protocol Arguments | See Protocols for the arguments each stream protocol takes.                           | No       |

Each client connected to the write port has its own queue and thread, so a client which reads slowly (or not at all) doesn't delay the other clients or new connections. A client is disconnected if its socket can't accept any data within the Write Timeout, or if it spends more than the Write Timeout blocked on socket writes while data waits in its queue. Only time spent writing to the socket counts, so protocols that wait for a response (like CMD_RESPONSE) don't cause a disconnect. A Write Timeout of nil / None uses 10 seconds.

#### LISTEN_ADDRESS

IP address to accept connections on. Default: `0.0.0.0`.

<Tabs groupId="script-language">
<TabItem value="python" label="Python">

```cosmos
INTERFACE INTERFACE_NAME openc3/interfaces/tcpip_server_interface.py 8080 8081 10.0 None LENGTH 0 16 0 1 BIG_ENDIAN 4 0xBA5EBA11
INTERFACE INTERFACE_NAME openc3/interfaces/tcpip_server_interface.py 8080 8080 10.0 None BURST 4 0xDEADBEEF
INTERFACE INTERFACE_NAME openc3/interfaces/tcpip_server_interface.py 8080 8080 10.0 None FIXED 6 0 None true
INTERFACE INTERFACE_NAME openc3/interfaces/tcpip_server_interface.py 8080 8080 10.0 10.0 TERMINATED 0x0D0A 0x0D0A true 0 0xF005BA11
INTERFACE INTERFACE_NAME openc3/interfaces/tcpip_server_interface.py 8080 8080 10.0 10.0 TEMPLATE 0xA 0xA
INTERFACE INTERFACE_NAME openc3/interfaces/tcpip_server_interface.py 8080 8080 10.0 None PREIDENTIFIED 0xCAFEBABE
INTERFACE INTERFACE_NAME openc3/interfaces/tcpip_server_interface.py 8080 8080 10.0 10.0 # no built-in protocol
```

</TabItem>
<TabItem value="ruby" label="Ruby">

```cosmos
INTERFACE INTERFACE_NAME tcpip_server_interface.rb 8080 8081 10.0 nil LENGTH 0 16 0 1 BIG_ENDIAN 4 0xBA5EBA11
INTERFACE INTERFACE_NAME tcpip_server_interface.rb 8080 8080 10.0 nil BURST 4 0xDEADBEEF
INTERFACE INTERFACE_NAME tcpip_server_interface.rb 8080 8080 10.0 nil FIXED 6 0 nil true
INTERFACE INTERFACE_NAME tcpip_server_interface.rb 8080 8080 10.0 10.0 TERMINATED 0x0D0A 0x0D0A true 0 0xF005BA11
INTERFACE INTERFACE_NAME tcpip_server_interface.rb 8080 8080 10.0 10.0 TEMPLATE 0xA 0xA
INTERFACE INTERFACE_NAME tcpip_server_interface.rb 8080 8080 10.0 nil PREIDENTIFIED 0xCAFEBABE
INTERFACE INTERFACE_NAME tcpip_server_interface.rb 8080 8080 10.0 10.0 # no built-in protocol
  OPTION LISTEN_ADDRESS 127.0.0.1
```

</TabItem>
</Tabs>

### UDP Interface

The UDP interface uses UDP packets to send and receive telemetry from the target.

NOTE: To receive UDP packets from outside the internal docker network you need to expose the UDP port in the compose.yaml file. For example, to allow UDP packets on port 8081 find the openc3-operator section and modify like the following example:

```yaml
openc3-operator:
  ports:
    - "127.0.0.1:8081:8081/udp" # Open udp port 8081
```

| Parameter         | Description                                                                                                        | Required | Default                                       |
| ----------------- | ------------------------------------------------------------------------------------------------------------------ | -------- | --------------------------------------------- |
| Host              | Host name or IP address of the machine to send and receive data with                                               | Yes      |
| Write Dest Port   | Port on the remote machine to send commands to                                                                     | Yes      |
| Read Port         | Port on the remote machine to read telemetry from                                                                  | Yes      |
| Write Source Port | Port on the local machine to send commands from                                                                    | No       | nil (socket is not bound to an outgoing port) |
| Interface Address | If the remote machine supports multicast the interface address is used to configure the outgoing multicast address | No       | nil (not used)                                |
| TTL               | Time to Live. The number of intermediate routers allowed before dropping the packet.                               | No       | 128 (Windows)                                 |
| Write Timeout     | Number of seconds to wait before aborting the write                                                                | No       | 10.0                                          |
| Read Timeout      | Number of seconds to wait before aborting the read                                                                 | No       | nil (block on read)                           |

<Tabs groupId="script-language">
<TabItem value="python" label="Python">

```cosmos
INTERFACE INTERFACE_NAME openc3/interfaces/udp_interface.py host.docker.internal 8080 8081 8082 None 128 10.0 None
```

</TabItem>
<TabItem value="ruby" label="Ruby">

```cosmos
INTERFACE INTERFACE_NAME udp_interface.rb host.docker.internal 8080 8081 8082 nil 128 10.0 nil
```

</TabItem>
</Tabs>

### HTTP Client Interface

The HTTP client interface connects to a HTTP server to send commands and receive telemetry. This interface is commonly used with the [HttpAccessor](accessors#http-accessor) and [JsonAccessor](accessors#json-accessor). See the [openc3-cosmos-http-example](https://github.com/OpenC3/cosmos/tree/main/examples/openc3-cosmos-http-example) for more information.

| Parameter                   | Description                                                                             | Required | Default    |
| --------------------------- | --------------------------------------------------------------------------------------- | -------- | ---------- |
| Host                        | Machine name to connect to                                                              | Yes      |            |
| Port                        | Port to write commands to and read telemetry from                                       | No       | 80         |
| Protocol                    | HTTP or HTTPS protocol                                                                  | No       | HTTP       |
| Write Timeout               | Number of seconds to wait before aborting the write. Pass nil / None to block on write. | No       | 5          |
| Read Timeout                | Number of seconds to wait before aborting the read. Pass nil / None to block on read.   | No       | nil / None |
| Connect Timeout             | Number of seconds to wait before aborting the connection                                | No       | 5          |
| Include Request In Response | Whether to include the request in the extra data                                        | No       | false      |

Requests are only sent to the configured host, port and protocol. Redirects are not followed. A redirect response (status 3xx) is returned like any other response, so it goes to the HTTP_ERROR_PACKET if one is defined.

<Tabs groupId="script-language">
<TabItem value="python" label="Python">

```cosmos
INTERFACE INTERFACE_NAME openc3/interfaces/http_client_interface.py mysecure.com 443 HTTPS
```

</TabItem>
<TabItem value="ruby" label="Ruby">

```cosmos
INTERFACE INTERFACE_NAME http_client_interface.rb myserver.com 80
```

</TabItem>
</Tabs>

### HTTP Server Interface

The HTTP server interface creates a simple unencrypted, unauthenticated HTTP server. This interface is commonly used with the [HttpAccessor](accessors#http-accessor) and [JsonAccessor](accessors#json-accessor). See the [openc3-cosmos-http-example](https://github.com/OpenC3/cosmos/tree/main/examples/openc3-cosmos-http-example) for more information.

| Parameter | Description                                       | Required | Default |
| --------- | ------------------------------------------------- | -------- | ------- |
| Port      | Port to write commands to and read telemetry from | No       | 80      |

#### LISTEN_ADDRESS

IP address to accept connections on. Default: `0.0.0.0`.

<Tabs groupId="script-language">
<TabItem value="python" label="Python">

```cosmos
INTERFACE INTERFACE_NAME openc3/interfaces/http_server_interface.py 88
  LISTEN_ADDRESS 127.0.0.1
```

</TabItem>
<TabItem value="ruby" label="Ruby">

```cosmos
INTERFACE INTERFACE_NAME http_server_interface.rb 88
  LISTEN_ADDRESS 127.0.0.1
```

</TabItem>
</Tabs>

### MQTT Interface

The MQTT interface is typically used for connecting to Internet of Things (IoT) devices. The COSMOS MQTT interface is a client that can both publish and receive messages (commands and telemetry). It has built in support for SSL certificates as well as authentication. It differs from the MQTT Streaming Interface in that the commands and telemetry are transmitted over topics given by `META TOPIC` in the command and telemetry definitions.

| Parameter | Description                                                                          | Required | Default |
| --------- | ------------------------------------------------------------------------------------ | -------- | ------- |
| Host      | Host name or IP address of the MQTT broker                                           | Yes      |         |
| Port      | Port on the MQTT broker to connect to. Keep in mind whether you're using SSL or not. | No       | 1883    |
| SSL       | Whether to use SSL to connect                                                        | No       | false   |

Options are added directly beneath the interface definition as shown in the example.

#### ACK_TIMEOUT

Time to wait when connecting to the MQTT broker.

#### USERNAME

Username for authentication with the MQTT broker.

#### PASSWORD

Password for authentication with the MQTT broker.

#### CERT

PEM encoded client certificate filename used with KEY for client TLS based authentication.

#### KEY

PEM encoded client private keys filename.

#### KEYFILE_PASSWORD

Password to decrypt the CERT and KEY files (Python only).

#### CA_FILE

Certificate Authority certificate filename that is to be treated as trusted by this client.

<Tabs groupId="script-language">
<TabItem value="python" label="Python">
This example uses the [SECRET](plugins#secret) keyword to set the PASSWORD option in the Interface.

```cosmos
INTERFACE MQTT_INT openc3/interfaces/mqtt_interface.py test.mosquitto.org 8884
  OPTION USERNAME rw
  # Create an env variable called MQTT_PASSWORD with the secret named PASSWORD
  # and set an OPTION called PASSWORD with the secret value
  # For more information about secrets see the Admin Tool page
  SECRET ENV PASSWORD MQTT_PASSWORD PASSWORD
```

</TabItem>
<TabItem value="ruby" label="Ruby">
This example uses the [SECRET](plugins#secret) keyword to set the PASSWORD option in the Interface.

```cosmos
INTERFACE MQTT_INT mqtt_interface.rb test.mosquitto.org 8884
  OPTION USERNAME rw
  # Create an env variable called MQTT_PASSWORD with the secret named PASSWORD
  # and set an OPTION called PASSWORD with the secret value
  # For more information about secrets see the Admin Tool page
  SECRET ENV PASSWORD MQTT_PASSWORD PASSWORD
```

</TabItem>
</Tabs>

#### Packet Definitions

The MQTT Interface utilizes 'META TOPIC &lt;topic name&gt;' in the command and telemetry definition files to determine which topics to publish and receive messages from. Thus to send to the topic 'TEST' you would create a command like the following (Note: The command name 'TEST' does NOT have to match the topic name):

```
COMMAND MQTT TEST BIG_ENDIAN "Test"
  META TOPIC TEST # <- The topic name is 'TEST'
  APPEND_PARAMETER DATA 0 BLOCK '' "MQTT Data"
```

Similarly to receive from the topic 'TEST' you would create a telemetry packet like the following (Note: The telemetry name 'TEST' does NOT have to match the topic name):

```
TELEMETRY MQTT TEST BIG_ENDIAN "Test"
  META TOPIC TEST # <- The topic name is 'TEST'
  APPEND_ITEM DATA 0 BLOCK "MQTT Data"
```

For a full example, please see the [openc3-cosmos-mqtt-test](https://github.com/OpenC3/cosmos/tree/main/examples/openc3-cosmos-mqtt-test) in the COSMOS source.

### MQTT Streaming Interface

The MQTT streaming interface is typically used for connecting to Internet of Things (IoT) devices. The COSMOS MQTT streaming interface is a client that can both publish and receive messages (commands and telemetry). It has built in support for SSL certificates as well as authentication. It differs from the MQTT Interface in that all the commands are transmitted on a single topic and all telemetry is received on a single topic.

| Parameter          | Description                                                                             | Required | Default    |
| ------------------ | --------------------------------------------------------------------------------------- | -------- | ---------- |
| Host               | Host name or IP address of the MQTT broker                                              | Yes      |            |
| Port               | Port on the MQTT broker to connect to. Keep in mind whether you're using SSL or not.    | No       | 1883       |
| SSL                | Whether to use SSL to connect                                                           | No       | false      |
| Write Topic        | Name of the write topic for all commands. Pass nil / None to make interface read only.  | No       | nil / None |
| Read Topic         | Name of the read topic for all telemetry. Pass nil / None to make interface write only. | No       | nil / None |
| Protocol Type      | See Protocols.                                                                          | No       |
| Protocol Arguments | See Protocols for the arguments each stream protocol takes.                             | No       |

Options are added directly beneath the interface definition as shown in the example. Same options as the [MQTT Interface](#mqtt-interface): ACK_TIMEOUT, USERNAME, PASSWORD, CERT, KEY, KEYFILE_PASSWORD, CA_FILE.

<Tabs groupId="script-language">
<TabItem value="python" label="Python">
This example uses the [SECRET](plugins#secret) keyword to set the PASSWORD option in the Interface.

```cosmos
INTERFACE MQTT_INT openc3/interfaces/mqtt_stream_interface.py test.mosquitto.org 8884 False write read
  OPTION USERNAME rw
  # Create an env variable called MQTT_PASSWORD with the secret named PASSWORD
  # and set an OPTION called PASSWORD with the secret value
  # For more information about secrets see the Admin Tool page
  SECRET ENV PASSWORD MQTT_PASSWORD PASSWORD
```

</TabItem>
<TabItem value="ruby" label="Ruby">
This example uses the [SECRET](plugins#secret) keyword to set the PASSWORD option in the Interface.

```cosmos
INTERFACE MQTT_INT mqtt_stream_interface.rb test.mosquitto.org 8884 false write read
  OPTION USERNAME rw
  # Create an env variable called MQTT_PASSWORD with the secret named PASSWORD
  # and set an OPTION called PASSWORD with the secret value
  # For more information about secrets see the Admin Tool page
  SECRET ENV PASSWORD MQTT_PASSWORD PASSWORD
```

</TabItem>
</Tabs>

#### Packet Definitions

The MQTT Streaming Interface utilizes the topic names passed to the interface so no additional information is necessary in the definition.

For a full example, please see the [openc3-cosmos-mqtt-test](https://github.com/OpenC3/cosmos/tree/main/examples/openc3-cosmos-mqtt-test) in the COSMOS source.

### Serial Interface

The serial interface connects to a target over a serial port. COSMOS provides drivers for both Windows and POSIX drivers for UNIX based systems.

| Parameter          | Description                                                                                        | Required |
| ------------------ | -------------------------------------------------------------------------------------------------- | -------- |
| Write Port         | Name of the serial port to write, e.g. 'COM1' or '/dev/ttyS0'. Pass nil / None to disable writing. | Yes      |
| Read Port          | Name of the serial port to read, e.g. 'COM1' or '/dev/ttyS0'. Pass nil / None to disable reading.  | Yes      |
| Baud Rate          | Baud rate to read and write                                                                        | Yes      |
| Parity             | Serial port parity. Must be 'NONE', 'EVEN', or 'ODD'.                                              | Yes      |
| Stop Bits          | Number of stop bits, e.g. 1.                                                                       | Yes      |
| Write Timeout      | Number of seconds to wait before aborting the write                                                | Yes      |
| Read Timeout       | Number of seconds to wait before aborting the read. Pass nil / None to block on read.              | Yes      |
| Protocol Type      | See Protocols.                                                                                     | No       |
| Protocol Arguments | See Protocols for the arguments each stream protocol takes.                                        | No       |

Options are added directly beneath the interface definition as shown in the example.

#### FLOW_CONTROL

Serial port flow control. Must be one of NONE or RTSCTS. Default: `NONE`.

#### DATA_BITS

Number of data bits. Default: `8`.

<Tabs groupId="script-language">
<TabItem value="python" label="Python">

```cosmos
INTERFACE INTERFACE_NAME openc3/interfaces/serial_interface.py COM1 COM1 9600 NONE 1 10.0 None LENGTH 0 16 0 1 BIG_ENDIAN 4 0xBA5EBA11
INTERFACE INTERFACE_NAME openc3/interfaces/serial_interface.py /dev/ttyS1 /dev/ttyS1 38400 ODD 1 10.0 None BURST 4 0xDEADBEEF
INTERFACE INTERFACE_NAME openc3/interfaces/serial_interface.py COM2 COM2 19200 EVEN 1 10.0 None FIXED 6 0 None true
INTERFACE INTERFACE_NAME openc3/interfaces/serial_interface.py COM4 COM4 115200 NONE 1 10.0 10.0 TERMINATED 0x0D0A 0x0D0A true 0 0xF005BA11
INTERFACE INTERFACE_NAME openc3/interfaces/serial_interface.py COM4 COM4 115200 NONE 1 10.0 10.0 TEMPLATE 0xA 0xA
INTERFACE INTERFACE_NAME openc3/interfaces/serial_interface.py /dev/ttyS0 /dev/ttyS0 57600 NONE 1 10.0 None PREIDENTIFIED 0xCAFEBABE
INTERFACE INTERFACE_NAME openc3/interfaces/serial_interface.py COM4 COM4 115200 NONE 1 10.0 10.0 # no built-in protocol
  OPTION FLOW_CONTROL RTSCTS
  OPTION DATA_BITS 7
```

</TabItem>
<TabItem value="ruby" label="Ruby">

```cosmos
INTERFACE INTERFACE_NAME serial_interface.rb COM1 COM1 9600 NONE 1 10.0 nil LENGTH 0 16 0 1 BIG_ENDIAN 4 0xBA5EBA11
INTERFACE INTERFACE_NAME serial_interface.rb /dev/ttyS1 /dev/ttyS1 38400 ODD 1 10.0 nil BURST 4 0xDEADBEEF
INTERFACE INTERFACE_NAME serial_interface.rb COM2 COM2 19200 EVEN 1 10.0 nil FIXED 6 0 nil true
INTERFACE INTERFACE_NAME serial_interface.rb COM4 COM4 115200 NONE 1 10.0 10.0 TERMINATED 0x0D0A 0x0D0A true 0 0xF005BA11
INTERFACE INTERFACE_NAME serial_interface.rb COM4 COM4 115200 NONE 1 10.0 10.0 TEMPLATE 0xA 0xA
INTERFACE INTERFACE_NAME serial_interface.rb /dev/ttyS0 /dev/ttyS0 57600 NONE 1 10.0 nil PREIDENTIFIED 0xCAFEBABE
INTERFACE INTERFACE_NAME serial_interface.rb COM4 COM4 115200 NONE 1 10.0 10.0 # no built-in protocol
  OPTION FLOW_CONTROL RTSCTS
  OPTION DATA_BITS 7
```

</TabItem>
</Tabs>

### HID Interface

<span class="badge badge--secondary since-heading">Since _Coming Soon_</span>

The HID interface connects to a Human Interface Device, such as a game controller, a joystick or a keypad, over USB or Bluetooth. It's only available in Python. It normally runs on the computer the device is connected to, through a [BRIDGE](plugins.md#bridge).

COSMOS doesn't include the driver. Add the [hidapi](https://pypi.org/project/hidapi/) package to the `requirements.txt` or `pyproject.toml` of your plugin.

| Parameter          | Description                                                                                                      | Required |
| ------------------ | ---------------------------------------------------------------------------------------------------------------- | -------- |
| Vendor ID          | USB vendor ID of the device, decimal or `0x` hex                                                                 | Yes      |
| Product ID         | USB product ID of the device, decimal or `0x` hex. It can differ between USB and Bluetooth.                      | Yes      |
| Serial Number      | Serial number of the device. Pass None to use the first device found, which is the default.                      | No       |
| Read Timeout       | Number of seconds to wait before aborting the read. Pass None to wait for as long as it takes, which is the default. | No       |
| Protocol Type      | See Protocols.                                                                                                   | No       |
| Protocol Arguments | See Protocols for the arguments each stream protocol takes.                                                      | No       |

Every read returns one input report, and every write sends one output report. Both start with the report ID if the device uses them. A command for a device without report IDs has to start with a 0.

Through a bridge, use the [HID Protocol](protocols.md#hid-protocol) to keep the reports apart.

Options are added directly beneath the interface definition as shown in the example. Through a bridge, set them with [BRIDGE_OPTION](plugins.md#bridge_option) instead of OPTION.

#### REPEAT_REPORT

Many devices only send a report when something changes, so COSMOS would show their telemetry as stale while nobody touches them. This option returns the last report again when the device hasn't sent it for a while, and also asks for the current report when connecting. A device which is turned off or out of range still disconnects the interface. Takes 2 parameters: the report ID (0 if the device doesn't use report IDs) and the number of seconds without the report. Default: 1 second.

```cosmos
INTERFACE INTERFACE_NAME openc3/interfaces/hid_interface.py 0x045E 0x0B13 <%= serial_number %>
  # Repeat input report 1 every second while nothing changes
  BRIDGE_OPTION REPEAT_REPORT 0x01 1.0
  # Input report 1 has 17 bytes, and output report 3 has 9 bytes
  BRIDGE_PROTOCOL READ_WRITE openc3/interfaces/protocols/hid_protocol.py 0x01:17 0x03:9
  # Identify the packets by their first byte
  PROTOCOL READ_WRITE openc3/interfaces/protocols/fixed_protocol.py 1
  BRIDGE <%= bridge_name %>
```

To let users choose their device, see `hid_discovery` in [Hardware Discovery](../guides/hardware-discovery.md#discovery-classes).

### File Interface

The file interface monitors a directory which is mapped via the compose.yaml file to a physical directory on the host machine. The primary use-case is to provide a method to process stored telemetry files into the COSMOS system. The file interface will monitor the given directory for new files and thus the host directory acts like a "drop box" where files can be processed and then archived to the Telemetry Archive Folder. When coupled with the [PreidentifiedProtocol](/docs/configuration/protocols#preidentified-protocol), it can process COSMOS binary files from COSMOS version 4.

| Parameter                | Description                                                                                                                            | Required | Default     |
| ------------------------ | -------------------------------------------------------------------------------------------------------------------------------------- | -------- | ----------- |
| Command Write Folder     | Folder to write command files to - Set to nil / None to disallow writes                                                                | Yes      |             |
| Telemetry Read Folder    | Folder to read telemetry files from - Set to nil / None to disallow reads                                                              | Yes      |             |
| Telemetry Archive Folder | Folder to move read telemetry files to - Set to DELETE to delete files                                                                 | Yes      |             |
| File Read Size           | Number of bytes to read from the file at a time                                                                                        | No       | 65536       |
| Stored                   | Whether to set stored flag on read telemetry. Stored telemetry does not affect real time displays (Packet Viewer or Telemetry Viewer). | No       | true / True |
| Protocol Type            | See Protocols.                                                                                                                         | No       | nil / None  |
| Protocol Arguments       | See Protocols for the arguments each stream protocol takes.                                                                            | No       | []          |

Options are added directly beneath the interface definition as shown in the example.

#### LABEL

Label used when creating files in the command write folder. Default: `command`.

#### EXTENSION

File extension used when creating files in the command write folder. Default: `.bin`.

#### POLLING

Whether to poll the file system for changes or use native notifications. Some filesystems won't work without polling including Windows volumes, VM/Vagrant Shared folders, NFS, Samba, sshfs, etc. Default: `false / False`.

#### RECURSIVE

Whether to recursively monitor the telemetry read folder. Default: `false / False`.

#### THROTTLE

Amount of time to wait between file reads. Default: `nil / None`.

#### DISCARD_FILE_HEADER_BYTES

Number of bytes to discard at the start of each file. Default: `nil / None`.

#### Docker compose.yaml

```yaml
openc3-operator:
  # ...
  volumes:
    # Mount the local folders to the container path
    /Users/jmthomas/dropbox:/dropbox
    /Users/jmthomas/archive:/archive
```

<Tabs groupId="script-language">
<TabItem value="python" label="Python">

```cosmos
INTERFACE FILE_INT openc3/interfaces/file_interface.py None /dropbox /archive 65536 True PREIDENTIFIED
  MAP_TLM_TARGET INST  # Since we passed None to Command Write Folder we map as TLM only
  OPTION THROTTLE 5
  OPTION DISCARD_FILE_HEADER_BYTES 128 # For COSMOS 4 File Header
INTERFACE FILE_INT openc3/interfaces/file_interface.py /archive /dropbox/ /archive 1024 False
  OPTION LABEL data
  OPTION EXTENSION .dat
  OPTION POLLING True
  OPTION RECURSIVE True
  TLM_TARGET INST  # This will store INST commands in the archive folder
```

</TabItem>
<TabItem value="ruby" label="Ruby">

```cosmos
INTERFACE FILE_INT file_interface.rb nil /dropbox /archive 65536 true PREIDENTIFIED
  MAP_TLM_TARGET INST # Since we passed nil to Command Write Folder we map as TLM only
  OPTION THROTTLE 5
  OPTION DISCARD_FILE_HEADER_BYTES 128 # For COSMOS 4 File Header
INTERFACE FILE_INT file_interface.rb /archive /dropbox/ /archive 1024 false
  OPTION LABEL data
  OPTION EXTENSION .dat
  OPTION POLLING true
  OPTION RECURSIVE true
  TLM_TARGET INST # This will store INST commands in the archive folder
```

</TabItem>
</Tabs>

### SNMP Interface (Enterprise)

The SNMP Interface is for connecting to Simple Network Management Protocol devices. The SNMP Interface is currently only implemented in Ruby.

| Parameter | Description                  | Required | Default |
| --------- | ---------------------------- | -------- | ------- |
| Host      | Host name of the SNMP device | Yes      |         |
| Port      | Port on the SNMP device      | No       | 161     |

Options are added directly beneath the interface definition as shown in the example.

#### VERSION

SNMP Version: 1, 2, or 3. Default: `1`.

#### COMMUNITY

Password or user ID that allows access to a device. Default: `private`.

#### USERNAME

Username.

#### RETRIES

Retries when sending requests.

#### TIMEOUT

Timeout waiting for a response from an agent.

#### CONTEXT

SNMP context.

#### SECURITY_LEVEL

Must be one of NO_AUTH, AUTH_PRIV, or AUTH_NO_PRIV.

#### AUTH_PROTOCOL

Must be one of MD5, SHA, or SHA256.

#### PRIV_PROTOCOL

Must be one of DES or AES.

#### AUTH_PASSWORD

Auth password.

#### PRIV_PASSWORD

Priv password.

<Tabs groupId="script-language">
<TabItem value="ruby" label="Ruby">

```cosmos
INTERFACE SNMP_INT snmp_interface.rb 192.168.1.249 161
  OPTION VERSION 1
```

</TabItem>
</Tabs>

For a full example, please see [openc3-cosmos-apc-switched-pdu](https://repos.openc3.com/OpenC3/openc3-cosmos-apc-switched-pdu).

### SNMP Trap Interface (Enterprise)

The SNMP Trap Interface is for receiving Simple Network Management Protocol traps. The SNMP Trap Interface is currently only implemented in Ruby.

| Parameter    | Description                 | Required | Default |
| ------------ | --------------------------- | -------- | ------- |
| Read Port    | Port to read from           | No       | 162     |
| Read Timeout | Read timeout                | No       | nil     |
| Bind Address | Address to bind UDP port to | Yes      | 0.0.0.0 |

Options are added directly beneath the interface definition as shown in the example.

#### VERSION

SNMP Version: 1, 2, or 3. Default: `1`.

<Tabs groupId="script-language">
<TabItem value="ruby" label="Ruby">

```cosmos
INTERFACE SNMP_INT snmp_trap_interface.rb 162
  OPTION VERSION 1
```

</TabItem>
</Tabs>

For a full example, please see [openc3-cosmos-apc-switched-pdu](https://repos.openc3.com/OpenC3/openc3-cosmos-apc-switched-pdu).

### gRPC Interface (Enterprise)

The gRPC Interface is for interacting with [gRPC](https://grpc.io/). The gRPC Interface is currently only implemented in Ruby.

| Parameter | Description | Required |
| --------- | ----------- | -------- |
| Hostname  | gRPC server | Yes      |
| Port      | gRPC port   | Yes      |

<Tabs groupId="script-language">
<TabItem value="ruby" label="Ruby">

```cosmos
INTERFACE GRPC_INT grpc_interface.rb my.grpc.org 8080
```

</TabItem>
</Tabs>

#### Commands

Using the GrpcInterface for [command definitions](command) requires the use of [META](command#meta) to define a GRPC_METHOD to use for each command.

```cosmos
COMMAND PROTO GET_USER BIG_ENDIAN 'Get a User'
  META GRPC_METHOD /example.photoservice.ExamplePhotoService/GetUser
```

For a full example, please see [openc3-cosmos-proto-target](https://repos.openc3.com/OpenC3/openc3-cosmos-proto-target).

## Custom Interfaces

Interfaces have the following methods that must be implemented:

1. **connect** - Open the socket or port or somehow establish the connection to the target. Note: This method may not block indefinitely. Be sure to call super() in your implementation.
1. **connected?** - Return true or false depending on the connection state. Note: This method should return immediately.
1. **disconnect** - Close the socket or port of somehow disconnect from the target. Note: This method may not block indefinitely. Be sure to call super() in your implementation.
1. **read_interface** - Lowest level read of data on the interface. Note: This method should block until data is available or the interface disconnects. On a clean disconnect it should return nil.
1. **write_interface** - Lowest level write of data on the interface. Note: This method may not block indefinitely.

Interfaces also have the following methods that exist and have default implementations. They can be overridden if necessary but be sure to call super() to allow the default implementation to be executed.

1. **read_interface_base** - This method should always be called from read_interface(). It updates interface specific variables that are displayed by CmdTLmServer including the bytes read count, the most recent raw data read, and it handles raw logging if enabled.
1. **write_interface_base** - This method should always be called from write_interface(). It updates interface specific variables that are displayed by CmdTLmServer including the bytes written count, the most recent raw data written, and it handles raw logging if enabled.
1. **read** - Read the next packet from the interface. COSMOS implements this method to allow the Protocol system to operate on the data and the packet before it is returned.
1. **write** - Send a packet to the interface. COSMOS implements this method to allow the Protocol system to operate on the packet and the data before it is sent.
1. **write_raw** - Send a raw binary string of data to the target. COSMOS implements this method by basically calling write_interface with the raw data.
1. **details** - Return a hash of interface information displayed by the Interfaces tool details dialog. COSMOS implements this method to return the built-in interface state (target names, connection options, counters, raw data, etc). Override it and merge additional keys into super() to display interface specific values.

:::info[Stored Telemetry]
Custom interfaces that read non-realtime data (e.g. recorded files, back-orbit data, or store-and-forward playback) should set `packet.stored = true` on telemetry packets before returning them. Stored packets are fully processed through the COSMOS pipeline (identification, decommutation, logging) but do **not** update the Current Value Table (CVT). This prevents historical data from overwriting real-time values in displays like Packet Viewer and Telemetry Viewer. See the [File Interface](#file-interface) for a built-in example of this behavior. Also see [Stored Packets](../guides/packet-types#stored-packets) for more details.
:::

:::warning[Naming Conventions]
When creating your own interfaces, in most cases they will be subclasses of one of the built-in interfaces described above. It is important to know that both the filename and class name of the interface files must match with correct capitalization or you will receive "class not found" errors when trying to load your new interface. For example, an interface file called labview_interface.rb must contain the class LabviewInterface. If the class was named, LabVIEWInterface, for example, COSMOS would not be able to find the class because of the unexpected capitalization.
:::
