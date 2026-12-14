---
name: issue-tracking-with-beans
description: Create or query Beans issues when requested.
---

# Issue Tracking With Beans

Beans is the persistent issue-tracking system for agent work. Use it to keep agent memory, recoverable progress, and audit history in git-tracked files.

## When to Use Beans

Create issues only on request. For major work discovered along the way, ask before filing.

## Creating a Bean

`beans create ... -s todo`

Use tag discovered for discovered tasks to do later - `--tag discovered`

## Querying Work

- `beans list --status backlog` — Find unblocked work to do next
- `beans show <id>` — View issue details including dependencies
