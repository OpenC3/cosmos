---
title: MCP Server
description: Accessing the MCP Server in COSMOS Enterprise
sidebar_custom_props:
  myEmoji: 👾
---

COSMOS Enterprise include an MCP Server that gives AI systems the ability to discover and interact with the COSMOS API.

:::warning[AI can be unpredictable and will send data to external servers. Use at your own risk.]
:::

## Overview

The COSMOS MCP Server is available at `<Your COSMOS URL>/mcp`. It performs Automatic Oauth authentication with the client and will generally authenticate as the currently logged in COSMOS user in your web browser, or prompt you for a login if no one is currently logged in.

The examples below use `http://localhost:2900`. COSMOS can be run over HTTP, but we recommend HTTPS, and a remote (non-localhost) MCP Server requires it. See [SSL-TLS](/docs/configuration/ssl-tls) to configure HTTPS, then use your `https://` COSMOS URL in place of `http://localhost:2900`.

## Using with the Built-In AI Interface

COSMOS does not embed or bundle any AI agents or models, and it does not host models itself. No AI functionality is available until you connect COSMOS to an LLM server that you provide, and any model you use runs wherever that server runs (a cloud provider, or your own hardware if you host it yourself). That means you must supply an external API key (or the URL of your own model server) before the Built-In AI Interface will do anything.

The Built-In AI Interface can be accessed by clicking the AI icon in the upper right-hand corner of COSMOS Enterprise. An Admin must configure a LLM Server using the Settings Gear icon, which includes entering the API key for the provider. Claude, Gemini, OpenAI, and OpenAI compatible LLMs can be used (including private model servers with an OpenAI-Compatible interface).

The built-in interface is aware of the MCP Server and will automatically use the exposed API methods when needed.

## Integrating with Claude Desktop

Goto Settings -> Developer and press the "Edit Config" button to discover the location of the claude_desktop_config.json. Edit this file and add the following section:

```
{
  "mcpServers": {
    "my-remote-server": {
      "command": "npx",
      "args": ["mcp-remote", "http://localhost:2900/mcp", "--allow-http"]
    }
  }
}

```

Update localhost:2900 as needed. The `--allow-http` flag is only needed for an `http://` URL; omit it when using HTTPS.

## Integrating with Claude Code

At the command line run:

`claude mcp add --transport http openc3 http://localhost:2900/mcp`

Then start claude and run the following to authenticate:

`/mcp`

## Disabling the MCP Server

<span class="badge badge--secondary since-right">Since 7.2.1</span>
To disable the MCP Server entirely, set the following environment variable in
the `openc3-metrics` section of your COSMOS Enterprise project's
`compose.override.yaml` (see [Docker Compose](/docs/configuration/compose)) and
restart COSMOS:

```yaml
services:
  openc3-metrics:
    environment:
      # Prevent the launch of the MCP Server (also disable the in-app Chatbot
      # via Admin -> Settings). Any non-empty value disables it.
      - OPENC3_MCP_DISABLED=true
```

This prevents the MCP Server process from starting, so nothing listens at `/mcp`. Note that the Built-In AI Interface uses the MCP Server for all of its COSMOS interactions, so disabling the MCP Server also prevents the AI Interface from reading telemetry, sending commands, or running scripts. Remove the variable and restart COSMOS to re-enable.

## Restricting MCP Tools

<span class="badge badge--secondary since-right">Since _Coming Soon_</span>
To keep the MCP Server running but limit what AI clients can do with it, set one
or both of these environment variables in the `openc3-metrics` section of your
COSMOS Enterprise project's `compose.override.yaml` (see [Docker
Compose](/docs/configuration/compose)) and restart COSMOS. In Helm, set
`metrics.mcpReadOnly` and `metrics.mcpDisabledTools` instead.

```yaml
services:
  openc3-metrics:
    environment:
      # Expose only tools that read state. Tools that send commands, run
      # scripts, or change COSMOS state are hidden.
      - OPENC3_MCP_READ_ONLY=true
      # Hide specific tools. Comma-separated; shell-style wildcards allowed.
      - OPENC3_MCP_DISABLED_TOOLS=cmd,script_run,autonomic_*
```

`OPENC3_MCP_READ_ONLY` accepts `true`, `1`, `yes`, or `on`. In read-only mode
the server exposes tools such as `tlm`, `get_tlm_packet`, `get_target_names`,
`get_all_interface_info`, `queue_list`, `script_list`, and
`autonomic_trigger_list`, and hides tools such as `cmd`, `script_run`,
`queue_exec`, `queue_release`, `connect_interface`, `map_target_to_interface`,
`autonomic_reaction_execute`, and `call_api_method`.

`OPENC3_MCP_DISABLED_TOOLS` hides individual tools by name. It also blocks the
matching API methods through `call_api_method`, so `connect_*` blocks
`call_api_method("connect_interface", ...)` as well as the `connect_interface`
tool. The two variables can be combined.

A hidden tool doesn't appear in the tool list, and calls to it are rejected.
`list_api_methods` is hidden whenever `call_api_method` is. The restrictions
apply to the Built-In AI Interface too, since it uses the same MCP Server.

The MCP Server also describes the restrictions in its instructions, which MCP
clients pass to the model. If a user asks for something that's turned off, such
as sending a command on a read-only server, the assistant tells them it isn't
available instead of trying other tools.

Every tool also reports a `readOnlyHint` annotation, so MCP clients that
support it (such as Claude Code) can tell read-only tools from tools that
change state, for example to approve read-only tools automatically.

:::note
These settings limit what an AI client can do through the MCP Server. They
don't change what a user may do: requests still run with the user's own
Keycloak token, and the user can still send commands from the COSMOS web
interface or the API if their roles allow it. To restrict a user, change their
roles.
:::
