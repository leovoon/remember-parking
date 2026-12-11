# Vendored nanoui

- Upstream: https://github.com/justrach/nanoui
- Commit: `14bfa8781a859cbe968dc5acb68f49f466fdb15d` (main, 2026-12-11)
- Version: 0.14.18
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
