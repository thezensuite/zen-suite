# SwitchZen plugin lab

This opt-in macOS experiment builds a separate, headless host and two dynamically loaded SwitchZen libraries.
The regular Zen Suite app still uses bundled modules. Neither its Discover screen nor any standalone build runs this lab.

## Reproduce locally

Use a Mac with Swift 5.10 or later, Python 3, and an authorized Developer ID Application identity.
Run from the Zen Suite checkout. Choose a fresh output folder under the ignored dist directory.

```sh
mkdir -p dist
SIGN_IDENTITY="Developer ID Application" ./Tools/PluginLab/build.sh dist/PluginLab
python3 Tools/PluginLab/verify.py dist/PluginLab
```

The script signs local copies with hardened runtime, library validation enabled and no signing timestamp.
It never submits software to Apple or publishes a release. The lab is for development only.
To use a local Git object store with both pinned commits, set SWITCHZEN_SOURCE to its absolute checkout path.
Otherwise the script can fetch a bare copy. It uses git archive and does not edit either upstream checkout.

For a positive permission test, explicitly allow **Zen Plugin Lab.app** in System Settings under
Privacy & Security → Accessibility before running the verifier, then pass `--require-ax`.
Use a fresh build directory for each complete run. An earlier approval for the same signed identity
may still apply. To check denial, turn off only the lab's grant and repeat without that flag.
Remove the lab's grant after testing. No test prompts for access or changes system settings.

## What is tested

- The host and both payloads use the same Swift toolchain and a shared copy of ZenKit at
  `ecd4b0d5fe8db76eda55b4eb88c61ca8e301ee9b`. The lab compiles its own bridge alongside
  ZenModule and its own entry point alongside the archived sources with just their module and product identities updated to SwitchZen.
- Build 1 uses [9ecab47](https://github.com/thezensuite/switch-zen/commit/9ecab47992a750da97ab78aad7a7acd95b06619d).
  Build 2 uses [538c54a](https://github.com/thezensuite/switch-zen/commit/538c54a28e222d8baa1facd29f092573a2517aa6).
  These are lab build numbers. Build 2 calls the new window list layout on twelve synthetic items and expects seven visible slots.
- A loopback HTTP server supplies a signed manifest and the requested library. A fresh Ed25519 test key
  signs the fixture manifests in memory. Only its public key is embedded in the host. The host checks
  the manifest, API, increasing version, SHA-256, code identifier and signing team.
- The download stages a versioned file outside the app in the lab's Installed directory.
  Launch Services starts a fresh host that revalidates the file before loading it. The harness
  checks the real module ID, registration, embedded settings view size, selection logic and process ID.
  It does not start global shortcuts, scan open windows, switch focus or run standalone migrations.
- Before loading the library the host checks its actual AX trust. The plugin checks its own trust
  in the same process. When trusted, both independently read the AX role of a separate, windowless
  fixture process. Denied runs skip the read. Launching via the terminal alone can give misleading
  permission results, so both builds must pass via Launch Services.
- Bad signatures, an incompatible API, a valid manifest with an ad hoc signed payload, altered bytes
  in transit or on disk and a downgrade are rejected. A failed candidate leaves the old version active.
  The next clean download can replace a corrupted staged file. The final restart works offline.
  The verifier compares every regular file in the signed app before and after the update.

## Scope

This exercises a restart-based update with two locally published fixtures and one host.
It does not establish cross-toolchain Swift ABI stability, production hosting, Gatekeeper behavior for
quarantined internet downloads, notarized plugin distribution or live keyboard behavior. The public
catalog, signing-key lifecycle, safe concurrent installs and recovery from crashes after activation
remain separate work. A production host should use per-user Application Support storage, retain the
standalone exclusion lock and request permissions only in response to explicit user actions.
