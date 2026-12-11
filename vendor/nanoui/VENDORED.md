# Vendored nanoui

- Upstream: https://github.com/justrach/nanoui
- Commit: `12988ee9541d4e4d52f24918cd222d64df190017` (v0.15.0, 2026-12-11)
- Version: 0.15.0
- License: MIT (see `LICENSE`)

Local patches, kept to a minimum:

1. `tools/android/apk.zig`:
   - `Options.application_extra`: raw XML placed inside `<application>`,
     after the activity. The app's `<receiver>` lives here, because Android
     only wakes components the manifest declares.
   - `Options.activity.sources`: extra Java files compiled and dexed with
     the activity's source (the parking receiver is a public class of its
     own file).

Do not edit other files in this tree; put app code in the project's `src/`
and `java/`.
