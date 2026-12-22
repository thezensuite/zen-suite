# Zen Suite delivery

## Release ownership

Four utilities share build and signing jobs with their own plugins. ShelfZen builds its plugin separately from the signed public tag.
The host runs in the Zen Suite repository. Solid arrows show execution or
downloads. Dotted arrows show pinned inputs and notifications.

```mermaid
flowchart TB
    subgraph A["switch-zen · bar-zen · clipboard-zen · layout-zen — per release"]
      direction LR
      PR["Utility PR"] --> CI["App CI and protected main"]
      CI --> B["Mac 1 · build app and plugin concurrently"]
      B --> D["Mac 2 · sign and notarize both"]
      D -->|Approval| P["Linux · promote DMG and feeds"]
      P --> R["Standalone release vX.Y.Z"]
      D --> V["Linux · verify manifest and isolate plugin"]
      V --> A1["Mac 3 · Apple silicon load"]
      V --> A2["Mac 4 · Intel load"]
      A1 --> F["Linux · attach exact verified module"]
      A2 --> F
      R --> F
    end
    subgraph S["shelf-zen — independent delivery"]
      SR["Standalone release vX.Y.Z"] --> SB["Build universal module from the same tag"]
      SB --> SS["Sign and notarize the module"]
      SS --> SV["Verify on Apple silicon and Intel"]
      SV --> SF["Attach to the existing release"]
    end
    SDK -.-> SB
    W -.-> SS
    SF -. GitHub OIDC .-> Registry
    SR --> U
    subgraph H["zen-suite — independent host release"]
      direction LR
      HP["Host PR"] --> HC["Main macOS checks"]
      HC --> HD["Build, sign, notarize and verify"]
      HD -->|Manual approval| HR["Zen Suite DMG and signed appcast"]
    end
    K["Pinned ZenKit"] -.-> CI
    K -.-> HD
    SDK["Pinned Zen Suite SDK and API 1"] -.-> B
    K -.-> SDK
    W["Pinned zen-workflows"] -.-> D
    R --> U["Standalone downloads and Sparkle"]
    R -. release webhook .-> Web["Website links"]
    F -. GitHub OIDC .-> Registry["thezensuite.com/api/plugins"]
    Registry --> X["Catalog and update metadata"]
    F -->|Verified module download| Host
    Org["Encrypted organization secret"] -.-> HD
    Key["Main-only release unlock key"] -.-> HD
    HR --> Host["Installed Zen Suite"]
    X --> Host
```

## Dependencies and failure boundaries

| Owner | Inputs | Output and failure boundary |
| --- | --- | --- |
| Each standalone utility | Its own protected main, existing Apple and Sparkle keys, pinned ZenKit and zen-workflows | An automatic rehearsal followed by manual promotion ends with a complete standalone release. |
| Each utility's plugin workflow | Successful publication, exact tag SHA, pinned SDK from this repository and matching ZenKit revision | One optional Developer ID signed and notarized dylib. Only the final job has release write access. Failure leaves the standalone assets unchanged. |
| Zen Suite host | Its own protected main, ZenKit, bundled artwork, encrypted Apple envelope and dedicated Sparkle key | A separate host release. The host build never checks out a utility or rebuilds a plugin. |
| Installed host | Registry metadata and public releases of the chosen apps | Download on Add. Verify SHA-256, Developer ID, team, product, API and version. Recheck locally on load. Keep the previous installed copy until the new one loads. |
| Website | Existing signed release webhook | Standalone download links. No authority to run plugin builds. |

The release controller can dispatch the existing standalone workflows. Its
verification requires the original single-feed or dual-feed asset set and permits just the optional
matching module. No local daemon, server-side polling, cross-repository write
token or changes to standalone release triggers are needed.

## Operation

- Successful main checks start a nonpublishing rehearsal for host changes. Enroll the host using the private
  controller's Register-Zen-Apple.command. The selected-repository organization
  secret ZEN_APPLE_ENVELOPE_V1 is authenticated ciphertext. Its unlock key
  ZEN_APPLE_RELEASE_KEY_V1 and SPARKLE_PRIVATE_KEY belong in the main-only
  release environment. Only the signing step receives both halves. All six
  legacy Apple fields take precedence when configured together. Partial legacy
  credentials fail closed. The team ID in the application is public metadata. If credentials were missing, dispatch
  **Release Zen Suite** on main after registration. Select **rehearse** for a manual rehearsal.
  To approve a release within seven days, run **publish** on main with the
  verified rehearsal run ID, full main SHA and previous stable tag. The job
  requires successful signing and smoke jobs in that attempt. It validates
  the plan and archive digest, compares uploaded draft bytes and promotes
  the same files without another build or Apple submission. A previously published SHA
  is a no-op. Build numbers sort by major, minor and patch.
- Each plugin uses the standalone version calculator and shares the app
  rehearsal. The signed module stays outside the standalone DMG and feeds.
  The producer never creates a release or updates Sparkle. Both native
  loader checks must pass before the exact signed bytes can be attached.
  A separate publication event can reuse that artifact. Only an explicitly
  requested backfill may rebuild a missing public plugin.
- The host checks https://thezensuite.com/api/plugins?names=2 at launch, on wake,
  when opening Settings and every six hours with a five-minute cooldown. Manual update
  checks force a refresh. The last validated catalog is cached for offline use.
  With no cached catalog the three built-in entries can use GitHub releases.
  Downloads always use locally constructed GitHub URLs. The newest approved
  catalog entry remains available while a new standalone app awaits its plugin.
  Updates take effect on a fresh load. Disabled apps stay off.
- The macOS host and plugins share a process. A faulty module can affect the
  whole application. API 1 requires compatible ZenKit revisions and the same Swift
  module layout. Review ABI changes together and bump the API and file name for a
  breaking change. The utility workflow tests the pinned SDK host in isolation
  before upload. New API 1 products require a reviewed registry entry, an icon
  and a publishing workflow. They can appear in the app list without recompiling
  the host. New permissions, architectures or ABI revisions need host support.
  The separate registry.yml job announces artifacts after attachment with
  GitHub OIDC. Manual dispatch on main can recover a missed notification.

## Product names and compatibility

SwitchZen and ClipboardZen each use one name for the API 1 plugin, signing
identifier, catalog entry and installation directory.
The SDK selects the reviewed module from the tagged ZenApp.json.
Consumers must update the pinned SDK in their plugin workflows before releasing
from the renamed repositories. The SDK accepts the two previous reviewed API 1 utility
pins for the embedded settings change. Keep their module layout compatible.
Test the previous SDK’s plugins with the new host before publication.

The host requests `/api/plugins?names=2`. The catalog and local cache must use
the same product name and repository as the signed plugin. Do not reuse a
digest from another signing identity.

## SDK maintenance

Pin the four paired workflows to the same reviewed main commit.
ShelfZen pins a reviewed SDK with the independent plugin workflow.
ShelfZen and LayoutZen are registry-only entries with offline artwork and smoke fixtures.
LayoutZen’s publication event can reuse the module verified during rehearsal.
Confirm the separate plugin run before considering a manual retry. Sign on the utility's protected release runner.

Use the explicit `[sdk only] ` commit title prefix only for SDK maintenance
changes on the allowlist in ci/release.py. Main checks still run. The automatic
host rehearsal skips maintenance and infrastructure-only changes. Manual host dispatch and
ordinary product releases retain their usual behavior.

The universal host and all four runtime libraries contain arm64 and x86_64.
Keep the API 1 `-arm64.dylib` URL for existing clients. Both architectures
share the same signed file and digest. Intel clients require the explicit
`architectures` list and skip legacy single-architecture releases.

## Nonpublishing plugin rehearsal

After a successful standalone rehearsal on the same protected main commit,
dispatch `plugin.yml` with `operation=rehearse` and its `standalone_run` ID.
The SDK checks the signing job and unexpired artifact, uses the reserved
test version `0.0.0` and returns no release ID. Signing and notarization
run in the existing protected environment. Both native loaders must pass.
The attach job stays skipped, and no catalog announcement is sent.


## Four-Mac utility delivery

The normal path reuses all five PR checks only for a matching Git tree on
protected main. Missing or stale evidence triggers the full test matrix.
These checks are separate from the four delivery jobs.

1. One Mac builds the app and API 1 plugin concurrently in separate directories
   from the same commit and planned version. It fetches the pinned public SDK
   without credentials. One candidate archive carries both files.
2. A fresh Mac verifies the archive, removes the module from the disk image
   input and opens the release keychain once. Apple submissions can overlap.
   Only the standalone update step receives Sparkle credentials. The verified
   manifest covers the app files and any accepted module. App promotion checks
   the entire manifest but uploads only the original standalone files.
3. After rehearsal, a read-only Linux job checks the manifest and stages the
   signed module by artifact ID. Two independent Macs load those exact bytes
   with a clean host, one on Apple silicon and one on Intel. Neither receives
   release credentials. The app can be promoted while these checks run.

Plugin build or notarization failure leaves an app-only candidate. An invalid
archive or changed manifest stops promotion. The shared jobs wait for both
tasks, so a slow submission can delay a rehearsal. A runner failure affects
both tasks on that runner. Repeated rehearsals of the same SHA skip automatic
plugin submission. Inspect the original run before recovery.

Keep the utility copies of `Tools/Plugins/paired.py`, `sign-plugin.sh` and
`parallel.py` byte-identical in each app's `ci/` directory. The planner is
named `ci/plugin_parallel.py` there. Run `python3 -B ci/test_plugin_parallel.py`
before synchronization. Keep the same approved SDK SHA in the build helper,
PR checks and plugin workflow. Manual rehearsal and explicit backfill retain
the standalone plugin builder and signer.

A single queue serializes plugin events per repository. If verification
finishes first, publication selects the exact run ID, artifact ID, commit,
version and digest after both native checks. If publication finishes first,
the verifier checks the completed publication and live tag before attachment.
Never replace an asset or repeat a signing job to retry an upload.
