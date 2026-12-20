# GRAIL — iPhone Metal throughput demo

A native SwiftUI + Metal app with a small custom renderer. The scene is a deterministic procedural city built from a single indexed-by-instance cube mesh and a compact per-building buffer. The renderer submits the entire city in **one instanced draw call**; the facade windows and street markings are generated in the Metal fragment shader instead of being separate geometry or texture assets.

## Controls

- Left virtual stick: move forward/back and strafe.
- Drag on the right side: look around.
- **WIREFRAME**: inspect the actual triangle workload.
- Reset: return to the starting camera.

The top-right FPS is measured from frame deltas; object and draw-call counts are live. The city currently contains roughly 4,000 instances. This is a baseline for profiling, not a claim that arbitrary visible geometry is free: this first pass minimizes CPU submission and texture bandwidth, but still transforms every instance. The next real optimization milestone is GPU-side cluster visibility/compaction and measuring its cost on physical iPhones.

## Build IPA with GitHub Actions

`.github/workflows/app6-ios.yml` builds `GrailDemo.ipa` on a macOS GitHub Actions runner and publishes the `.ipa` itself as the `GRAIL-iPhone-IPA` workflow artifact (not a source ZIP).

Run it from **Actions → app6 · GRAIL iOS → Run workflow** or push a change under `app6/`. The unsigned fallback is useful as a build artifact, but iOS will not install an unsigned IPA on a physical phone.

For an installable Ad Hoc IPA, configure these repository Actions secrets:

- `IOS_CERTIFICATE_BASE64` — base64-encoded Apple Distribution `.p12`.
- `IOS_CERTIFICATE_PASSWORD` — password for that `.p12`.
- `IOS_PROVISIONING_PROFILE_BASE64` — base64-encoded Ad Hoc `.mobileprovision` for bundle ID `ai.arena.grail.demo`.
- `IOS_TEAM_ID` — Apple Developer Team ID.
- `IOS_PROFILE_NAME` — exact provisioning-profile name.

Keep signing material in GitHub Secrets; do not commit it. The profile must include the intended iPhone's UDID for Ad Hoc installation. Without signing secrets, the workflow still creates and uploads a validly packaged but unsigned `.ipa`.
