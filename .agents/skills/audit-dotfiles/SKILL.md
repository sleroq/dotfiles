---
name: audit-dotfiles
description: Review this repository’s Nix architecture, security and maintainability for concrete simplifications and refactoring opportunities.
---

# Audit dotfiles

Review the current checkout, not just the diff. Honor any requested host, module or path scope. Stay read-only: no file changes, lock updates, builds, deployments or remote access. Use [audit-host](../audit-host/SKILL.md) for live checks.

Read the Nix skill and relevant host instructions. Trace flake outputs and imports to their consumers. Compare similar hosts and check history for the reason behind unusual choices. Verify defaults and alternatives against the **locked** inputs and effective configuration, not just current upstream docs.

- **Security and reliability:** Check secret handling, permissions, service isolation, network trust, update sources and recovery assumptions. Explain the actual consequence. Distinguish declared policy from unverified runtime behavior. Never print secrets.
- **Architecture and code quality:** Question ownership across hosts, shared modules, packages and Home Manager. Look for dead options, duplicated logic, leaky abstractions and unnecessary evaluation or rebuild work. Cite evidence for performance claims.
- **Over-specification:** Treat confirmed redundant defaults, ineffective settings and custom packages or modules with near-equivalent upstream replacements as medium priority. Check merge semantics, deliberate policy pins and independent hardening benefits first. For replacements, list behavior gaps and migration costs even when parity is incomplete.
- **Consistency:** Check layout, naming, validation, typos and unexplained differences between comparable configurations. Ask a focused question when intent would change the recommendation.

Lead with the most important action. Group findings under **Must-fix**, **Unusual decisions**, **Inconsistencies**, **Code quality and structure** or **Over-specification**. Skip empty groups. Rank by impact within each group. Give priority, fix complexity (S/M/L), file and line, consequence, smallest useful change and a verification step. State scope and gaps; separate open questions from confirmed issues.
