# Flake inputs

Keep exact revisions in `flake.lock`, not `flake.nix` URLs. Branches or release tags may select an update track. Local inputs are fine.

# Documentation privacy

Never document VM IP addresses. Use hostnames or SSH aliases and keep mappings private.

# Deployments

Before building for or deploying to a host, read the [deployment skill](.agents/skills/deployment/SKILL.md) and the target's `AGENTS.md` if present.
Never build Linux on `portable` (Darwin), or build on `ru-relay`, `warsaw` or `roundy`.
Never activate unrelated dirty changes.

# Agent jobs

Manage jobs through `services.agent-jobs` in `hosts/div/agent-jobs.nix` and its host-owned prompt files.
