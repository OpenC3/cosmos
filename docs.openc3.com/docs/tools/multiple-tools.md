---
title: Using Several Tools at Once
description: Show COSMOS tools side by side on one page
sidebar_custom_props:
  myEmoji: 🪟
---

## Introduction

COSMOS can show more than one tool on the page, for example Command Sender next to Packet Viewer. Each tool gets its own pane, with its title and menus at the top.

## Opening Tools Side by Side

In the navigation drawer, click the split button next to a tool to open it beside the ones already on the page. Tools that are already open keep running, and the space is shared evenly. You can open the same tool more than once.

Clicking a tool's name instead opens it in the active pane, which has a slightly lighter border. Click anywhere in a pane to make it active. Keyboard shortcuts go to the active pane.

Side by side tools need a wide screen, so the split button isn't shown on phones.

## Arranging Tools

- **Resize**: Drag the divider between two tools. You can also select the divider with the Tab key and use the arrow keys. Double-click it to share the space evenly again.
- **Move**: Drag a tool by its title. A dashed outline shows where it will go: next to, above, or below another tool. Drop it on the middle of another tool to swap the two.
- **Close**: Click the X on the right of the tool's title. When one tool is left it fills the page again, and its title and menus move back to the top of the window.

The page's address includes the tools and their layout. Reloading the page restores them, the browser's Back button undoes opening and closing tools, and you can bookmark a layout or send it to someone else.

## Tools From Plugins

Tools built with an older version of `@openc3/vue-common`, or with a different framework, can also be shown side by side. COSMOS loads them in a frame when they're opened next to another tool, so they take a little longer to start. See [Custom Tools](../guides/custom-tools.md#sharing-the-page-with-other-tools) to update a tool.
