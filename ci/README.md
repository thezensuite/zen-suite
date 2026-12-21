# Zen Suite delivery

## Release ownership

The first two lanes run independently in each of the three utility repositories.
The third runs in the Zen Suite repository. Solid arrows show execution or
downloads. Dotted arrows show pinned inputs and notifications.

```mermaid
flowchart TB
    subgraph A["switch-zen · bar-zen · clipboard-zen — each owns its release"]
      direction LR
      PR["Utility PR"] --> CI["App CI and protected main"]
      CI --> D["Rehearse, sign and notarize"]
      D --> P["Promote verified DMG and feeds"]
      P --> R["Standalone release vX.Y.Z"]
      P -. successful workflow_run .-> B["Build plugin from vX.Y.Z"]
      B --> S["Sign, notarize, verify load"]
      S --> F["Attach v1 arm64 dylib to vX.Y.Z"]
    end
    subgraph H["zen-suite — independent host release"]
      direction LR
      HP["Host PR"] --> HC["Main macOS checks"]
      HC --> HD["Build, sign, notarize and verify"]
      HD --> HR["Zen Suite DMG and signed appcast"]
    end
    K["Pinned ZenKit"] -.-> CI
    K -.-> HD
    SDK["Pinned Zen Suite SDK and API 1"] -.-> B
    K -.-> SDK
    W["Pinned zen-workflows"] -.-> D
    R --> U["Standalone downloads and Sparkle"]
    R -. release webhook .-> Web["Website links"]
    F -. GitHub OIDC .-> Registry["thezensuite.com/api/plugins"]
    Registry --> X["Discover and update metadata"]
    F -->|Verified module download| Host
    Org["Encrypted organization secret"] -.-> HD
    Key["Main-only release unlock key"] -.-> HD
    HR --> Host["Installed Zen Suite"]
    X --> Host
```

## Dependencies and failure boundaries

| Owner | Inputs | Output and failure boundary |
| --- | --- | --- |
| Each standalone utility | Its own protected main, existing Apple and Sparkle keys, pinned ZenKit and zen-workflows | The existing manual rehearsal and publication workflow ends with a complete standalone release. |
| Each utility's plugin workflow | Successful publication, exact tag SHA, pinned SDK from this repository and matching ZenKit revision | One optional Developer ID signed and notarized dylib. Only the final job has release write access. Failure leaves the four standalone assets unchanged. |
| Zen Suite host | Its own protected main, ZenKit, bundled artwork, encrypted Apple envelope and dedicated Sparkle key | A separate host release. The host build never checks out a utility or rebuilds a plugin. |
| Installed host | Registry metadata and public releases of the chosen apps | Download on Add. Verify SHA-256, Developer ID, team, product, API and version. Recheck locally on load. Keep the previous installed copy until the new one loads. |
| Website | Existing signed release webhook | Standalone download links. No authority to run plugin builds. |

The release controller can dispatch the existing standalone workflows. Its
verification requires the original four assets and permits just the optional
matching module. No local daemon, server-side polling, cross-repository write
token or changes to standalone release triggers are needed.

## Operation

- A successful main push check starts host delivery. Enroll the host using the private
  controller's Register-Zen-Apple.command. The selected-repository organization
  secret ZEN_APPLE_ENVELOPE_V1 is authenticated ciphertext. Its unlock key
  ZEN_APPLE_RELEASE_KEY_V1 and SPARKLE_PRIVATE_KEY belong in the main-only
  release environment. Only the signing step receives both halves. All six
  legacy Apple fields take precedence when configured together. Partial legacy
  credentials fail closed. The team ID in the application is public metadata. If credentials were missing, dispatch
  **Release Zen Suite** on main after registration. Rehearsal defaults to on.
  Disable rehearsal to publish after all checks pass. A previously published SHA
  is a no-op. Build numbers sort by major, minor and patch.
- In each utility, **Zen Suite plugin** listens for its original build workflow
  to complete, checks the publication job and matches the public tag to its SHA.
  Rehearsal and PR runs cannot attach files. A manual dispatch on main backfills
  the current stable release. The job never overwrites an asset.
- The host checks each installed app on startup if automatic updates are on.
  Discover refreshes https://thezensuite.com/api/plugins on open. Manual update
  checks force a refresh. The last validated catalog is cached for offline use.
  With no cached catalog the three built-in entries can use GitHub releases.
  Downloads always use locally constructed GitHub URLs. The newest approved
  catalog entry remains available while a new standalone app awaits its plugin.
  Updates take effect on a fresh load. Disabled apps stay off.
- The macOS host and plugins share a process. A faulty module can affect the
  whole application. API 1 uses the exact same ZenKit revision and Swift module
  layout. Review ABI changes together and bump the API and file name for a
  breaking change. The utility workflow tests the pinned SDK host in isolation
  before upload. New API 1 products require a reviewed registry entry, an icon
  and a publishing workflow. They can appear in Discover without recompiling
  the host. New permissions, architectures or ABI revisions need host support.
  The separate registry.yml job announces artifacts after attachment with
  GitHub OIDC. Manual dispatch on main can recover a missed notification.

## Product names and compatibility

SwitchZen and ClipboardZen each use one name for the API 1 plugin, signing
identifier, catalog entry and installation directory.
The SDK selects the reviewed module from the tagged ZenApp.json.
Consumers must update the pinned SDK in their plugin workflows before releasing
from the renamed repositories. The policy-only ZenKit revision listed in the SDK
has the same runtime sources and package manifest as the host pin.

The host requests `/api/plugins?names=2`. The catalog and local cache must use
the same product name and repository as the signed plugin. Do not reuse a
digest from another signing identity.

## SDK maintenance

Pin all four plugin workflows to the same reviewed main commit. LayoutZen is
a plugin build target and a smoke fixture, not a built-in discovery entry.
Its separate release workflow still requires a manual plugin dispatch after
publication. Sign on the utility's protected release runner.

Use the explicit `[sdk only] ` commit title prefix only for SDK maintenance
changes on the allowlist in ci/release.py. Main checks still run. The automatic
host release skips just that maintenance commit. Manual host dispatch and
ordinary product releases retain their usual behavior.

## Host release verification

For changes limited to the release planner, its tests and this guide, use the
reviewed `[delivery only] ` prefix. It never skips CI or a manual dispatch.
Ordinary product changes still follow the automatic release path.

After the candidate, signing and smoke jobs pass, stage a draft. Compare all
three downloaded draft assets with the tested bytes before publishing that
draft by numeric ID. Recheck the published assets, latest release and tag.
On failure inspect the draft, tag, run and current main before recovery.
Never rerun signing to repair a public download, catalog or website mismatch.
