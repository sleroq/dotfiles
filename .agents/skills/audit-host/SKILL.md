---
name: audit-host
description: Compare one or more hosts with their repository configuration over SSH to assess operational health, security, backups and cleanup needs.
---

# Audit hosts

Accept one or more targets, e.g. `/skill:audit-host cumserver desktop`. Ask for a target if missing. Resolve aliases (`desktop` is `interplanetary`) and check each host once. Read [deployment](../deployment/SKILL.md) and each target’s AGENTS.md if present.

**Read only.** Do not deploy, restart, change access, run cleanup, prune backups or perform restores. Use scoped, low-cost checks. Avoid secret contents, raw logs, environment dumps and private addresses. If access fails, continue with the other targets and label repository-only conclusions.

1. **Compare intent with reality.** Trace host imports and expected services, timers and storage. Over SSH, check uptime, running and booted generations, deployment failures and drift. Distinguish system, Home Manager and independently deployed application releases. Use platform equivalents where needed.
2. **Check health.** Review failed units, restart loops, missed jobs, OOM events, resource pressure and recurring service errors. Default to the last seven days of logs unless specified. Summarize counts and last occurrence; distinguish resolved incidents from active failures.
3. **Check access and recovery.** Compare expected access with effective service bindings, firewall rules and trusted interfaces. A listener alone does not prove public exposure. Check backup coverage, last successful snapshots, retention and available restore-test evidence. Flag unverified recovery separately.
4. **Identify cleanup candidates.** Check disk and inode pressure, then narrow large directories to abandoned deployments, old migration copies, caches or duplicated projects. Estimate reclaimable space without double-counting shared data. Check owners, live references, unique local changes and recovery coverage. Age or a matching directory name alone is not proof of redundancy.

Lead with urgent actions across targets. Group remaining findings by host and priority. For each, cite concise runtime evidence and relevant repo paths, explain impact, estimate fix complexity (S/M/L) and give the next action and verification step. Separate cleanup candidates from confirmed issues. State access gaps and actual log coverage.
