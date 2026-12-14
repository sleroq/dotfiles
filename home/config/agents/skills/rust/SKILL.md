---
name: rust
description: Run required checks after changing Rust code.
---

After changing Rust code, run `cargo clippy --workspace --all-targets --all-features -- -D warnings` and `cargo machete` from the workspace root. Report any failures honestly.
