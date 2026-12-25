---
name: update-host
description: Upgrade a host’s inputs, packages and container images.
---

# Update a host

Batch independent work per phase with codemode (`Promise.allSettled`). Return deltas and failures, not full logs. Never create backups or publish private host details.

1. **Baseline.** Read [deployment](../deployment/SKILL.md), host `AGENTS.md` if present and the Nix skill together. Check git status and trace host imports to pins. In one SSH session capture the running generation, free space, failed/running units, image digests and excluded app store paths. Probe user-facing endpoints in parallel; save checks for reuse.
2. **Update.** Query upstream releases and registry manifests concurrently. Check shared pins once across targets. Batch tag edits and run one targeted `nix flake update <inputs…>` for the latest compatible inputs, packages and images. Review the lock diff for unrelated changes.
3. **Preflight.** Start the target’s dry activation early. While it builds, lint and research changed versions. Wait for completion rather than polling. Review planned restarts and `nix store diff-closures /run/current-system <candidate>` on the target. Compare excluded apps by exact path before staging; checkout pins can lag production.
4. **Deploy.** Summarize shared changes, major/breaking changes, migrations, downtime and unknowns. Confirm deployment and any reboot with the user. Deploy the reviewed build per host instructions. Wait for readiness with a timeout, rerun baseline checks and verify effective versions. Investigate discrepancies, fix and recheck or report gaps.
