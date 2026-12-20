# GRAIL — procedural iPhone terrain renderer

A native SwiftUI + Metal demo focused on a cheap, crisp-looking procedural landscape.

## What is rendered

- A deterministic **192 × 192 heightfield** spanning roughly 192 world units.
- Height is generated once on CPU from layered value noise, island falloff, and quantized elevation steps. The stepped heightfield produces the pixel-relief silhouette; finite-difference normals keep lighting stable without normal maps.
- The 193 × 193 grid uses shared indexed vertices, plus a four-vertex ocean plane in the same static buffer. The renderer submits two indexed draws total: one for land and one for water.
- Altitude bands, rocky slopes, snow, contour accents, ocean ripples, lighting, and distance haze are shader-generated. There are no texture maps, per-object materials, runtime mesh rebuilds, or per-frame terrain allocations.
- The mesh currently contains 73,728 land triangles plus the water surface.

This is an intentionally bounded first renderer: every terrain triangle is currently submitted each frame. The savings come from indexed vertex reuse, a compact static mesh, two draw calls, and texture-free procedural shading—not a claim that all geometry is free. GPU-side visibility tiles and device profiling are the next optimization steps.

## Controls

- Left virtual stick: move across the landscape.
- Drag on the right side: look around.
- **WIREFRAME**: inspect the generated triangle surface.
- Reset button: restore the starting camera.

## Build the iPhone IPA with GitHub Actions

`.github/workflows/app6-ios.yml` builds `GrailDemo.ipa` on a macOS runner and uploads it as the `GRAIL-iPhone-IPA` Actions artifact. It runs on changes under `app6/` or from **Actions → app6 · GRAIL iOS → Run workflow**.

Without signing secrets, the workflow creates an **unsigned IPA**. It is a valid build output, but iOS will not install it on a physical phone. To export an installable Ad Hoc IPA, add these GitHub Actions secrets:

- `IOS_CERTIFICATE_BASE64` — base64-encoded Apple Distribution `.p12`.
- `IOS_CERTIFICATE_PASSWORD` — password for that `.p12`.
- `IOS_PROVISIONING_PROFILE_BASE64` — base64-encoded Ad Hoc `.mobileprovision` for bundle ID `ai.arena.grail.demo`.
- `IOS_TEAM_ID` — Apple Developer Team ID.
- `IOS_PROFILE_NAME` — exact provisioning-profile name.

The profile must include the intended iPhone's UDID. Keep signing materials in GitHub Secrets; never commit them.
