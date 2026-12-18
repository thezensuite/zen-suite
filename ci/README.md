# Zen Suite delivery

## Release ownership

The first two lanes run independently in each of the three utility repositories.
The third runs in the Zen Suite repository. Solid arrows show execution or
downloads. Dotted arrows show pinned inputs and notifications.

```mermaid
flowchart TB
    subgraph A["alt-tab-zen · bar-zen · cmd-v-zen — each owns its release"]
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
    F --> X["Add and plugin updates"]
    HR --> Host["Installed Zen Suite"]
    X --> Host
```

## Dependencies and failure boundaries

| Owner | Inputs | Output and failure boundary |
| --- | --- | --- |
| Each standalone utility | Its own protected main, existing Apple and Sparkle keys, pinned ZenKit and zen-workflows | The existing manual rehearsal and publication workflow ends with a complete standalone release. |
| Each utility's plugin workflow | Successful publication, exact tag SHA, pinned SDK from this repository and matching ZenKit revision | One optional Developer ID signed and notarized dylib. Only the final job has release write access. Failure leaves the four standalone assets unchanged. |
| Zen Suite host | Its own protected main, ZenKit, bundled artwork, Apple credentials and dedicated Sparkle key | A separate host release. The host build never checks out a utility or rebuilds a plugin. |
| Installed host | Public releases of the chosen apps | Download on Add. Verify SHA-256, Developer ID, team, product, API and version. Recheck locally on load. Keep the previous installed copy until the new one loads. |
| Website | Existing signed release webhook | Standalone download links. No authority to run plugin builds. |

The release controller can dispatch the existing standalone workflows. Its
verification requires the original four assets and permits just the optional
matching module. No local daemon, server-side polling, cross-repository write
token or additional website webhook is needed.

## Operation

- A successful main push check starts host delivery. Configure the seven secrets
  in the main-only release environment. If credentials were missing, dispatch
  **Release Zen Suite** on main after registration. Rehearsal defaults to on.
  Disable rehearsal to publish after all checks pass. A previously published SHA
  is a no-op. Build numbers sort by major, minor and patch.
- In each utility, **Zen Suite plugin** listens for its original build workflow
  to complete, checks the publication job and matches the public tag to its SHA.
  Rehearsal and PR runs cannot attach files. A manual dispatch on main backfills
  the current stable release. The job never overwrites an asset.
- The host checks each installed app on startup if automatic updates are on.
  Users can also check manually. It selects the newest compatible plugin within
  15 recent GitHub releases. Public GitHub API limits apply. If a release lacks
  the plugin, an earlier compatible version remains available. Updates take
  effect on a fresh load. Disabled apps stay off.
- The macOS host and plugins share a process. A faulty module can affect the
  whole application. API 1 uses the exact same ZenKit revision and Swift module
  layout. Review ABI changes together and bump the API and file name for a
  breaking change. The utility workflow tests the pinned SDK host in isolation
  before upload. The three known app IDs are compiled into Discover.
