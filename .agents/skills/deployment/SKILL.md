---
name: deployment
description: Select builders, access hosts and deploy Nix configurations.
---

# Deployments

From the repository root, use the current checkout and
`nixos-rebuild <action> --flake .#<target> --build-host <builder> --target-host <target>`
(`--no-reexec` on Darwin). Prefer this over manual staging/activation except for
the weak-host prebuilt-closure workflow or a demonstrated tool limitation.

| Target | Builder |
| --- | --- |
| `div` | `div` |
| `interplanetary` (`desktop`) | itself only |
| `cumserver` | itself; offload large uncached builds to `interplanetary` |
| `ru-relay`, `warsaw` | capable Linux host; from Darwin prefer `interplanetary`, otherwise `cumserver` |
| `roundy` | `cumserver` |
| `slekek` | `interplanetary` |

Other Linux targets need a capable Linux builder. Copy and activate prebuilt
closures on `ru-relay`/`warsaw`.

- Review dry activation, then verify affected services and effective runtime versions.
- System, standalone Home Manager (`dev@cumserver`), and Starflake releases are
  separate deployments. See [Starflake operations](../../../hosts/cumserver/modules/STARFLAKE.md).
- Keep large builds off production when they exceed its resources; never
  throttle administrative SSH. Use scoped diagnostics, not broad argv/env dumps.

## Access

`div`, `interplanetary`, `portable`, and `slekek` require Tailscale. On connection failure,
check it is running; if stopped, ask the user. Select `a9d4` for `div`, `6678` for
`desktop`/`portable`/`slekek`. Switching is allowed, but coordinate with other deployment
sessions: the laptop's selected network is shared.
