# Build Calc84

Use a clean checkout of the approved revision on a Mac with Swift 6, Xcode, the matching iOS SDK and simulator runtime, XcodeGen, Python 3.11+ and xtool. The minimum deployment target is iOS 17.0. Native device and simulator builds need different MEGA dependency slices. Prepare the correct slice before each phase.

## Calculator engine

The basic and scientific evaluator is in `Sources/CalcMath/evaluator.rs`. The Swift keypad, access controls and history call it through the bounded UTF-8 interface in `CalcMath.h`. Install Rust with rustup. The project pins the compiler and Apple targets in `rust-toolchain.toml`. No Cargo packages or generated binaries are checked in.

The verifier and Xcode project generator build the matching static library automatically. Before using SwiftPM directly, and after editing the Rust source, run the following commands.

```sh
python3 Scripts/prepare_math.py
CALC84_CORE_ONLY=1 swift test
```

The simulator and device projects each use their own Engine directory. A direct xtool device build also needs `python3 Scripts/prepare_math.py --device`. Rebuild the generated project after a change to the Rust source.

## Current development checks

For `codex/calc84-finish-41`, follow the [current review scope](../PROJECT_STATUS.md#current-ios-review-scope). Check the [candidate workflow](../.github/workflows/candidate.yml) at the exact revision for the phases, permissions, trigger and uploads. The shorter development check is limited to the current source. Skip prior app builds and in-place upgrades. Record untested upgrade paths separately from historical archive recovery results.

Treat branch content, logs and Actions artifacts as public. Limit development evidence to approved sanitized synthetic screenshots and structured QA summaries. Keep original app data, raw logs, Xcode result bundles, recovery files and keys private. Device packaging, public release and website deployment are outside this check.

From the repository root, install the pinned recovery dependency and start with the core and offline recovery suites.

```sh
python3 -m venv .build/ci-python
.build/ci-python/bin/python -m pip install -r Scripts/recovery-requirements.txt
python3 Scripts/verify_release.py --python "$PWD/.build/ci-python/bin/python"
```

The verifier runs the Swift and Python tests and records their logs, counts and input hashes under `.build/verification`. Existing reports apply only to the matching source. Apple builds use system CryptoKit and CommonCrypto. The Linux test path uses Swift Crypto with `Scripts/Linux-Package.resolved`. Neither a core build nor a project specification runs the iOS app.

## Historical native review procedure

The six-phase example below describes an earlier review. Its upgrade and packaging steps are outside the current development scope. The [private delivery conditions](../PROJECT_STATUS.md#conditions-for-private-delivery) still apply to any separately authorized delivery.

Run each phase on the same source revision in a separate clean checkout. Use macOS with an installed runtime and room for synthetic videos, simulator data and DerivedData. Set `phase` to one of `upgrade`, `designs`, `setup`, `journey`, `media` and `devices`. Check the current pinned Xcode version and runtime in the workflow.

```sh
export CALC84_SIMULATOR_RUNTIME=com.apple.CoreSimulator.SimRuntime.iOS-26-2
export CALC84_DEVICE="iPhone 17 Pro"
phase=upgrade
python3 Scripts/prepare_mega.py --simulator
if [ "$phase" = media ]; then bash Scripts/review_media.sh prepare; fi
python3 Scripts/prepare_simulator.py
python3 Scripts/review_native.py --phase "$phase"
```

The upgrade phase builds the prior revision with the test fixture added. It writes an encrypted disposable library, test Keychain entries and backups, then installs the new app on the same simulator without uninstalling the earlier one. A missing seed, wrong credential, lost settings, altered metadata or different bytes blocks the package. Keep the test snapshot on the runner. Never upload it.

Collect the six structured `.build/review/<phase>.json` reports into one folder. Run the following from a final clean checkout of the tested revision with the reports under `.build/review`. Inspect skipped cases, failures and omissions separately.

```sh
python3 Scripts/review_native.py --collect .build/review
```

The generator creates `.build/simulator/Calc84Simulator.xcodeproj` with scheme `Calc84`. Require successful `build-for-testing` and `test-without-building` with nonzero counts for **both** `Calc84AppTests` and `Calc84UITests`. Never include the test-only **Calc84 Samples** target, synthetic fixtures or variant B in a device package.

See [provider test boundaries](CLOUD-TESTS.md), [phone acceptance](../DEVICE-CHECKS.md) and [design notes](../DESIGN.md).

## Historical private delivery example

After collecting all six phases, prepare the device slice in the final checkout. The verifier reads the completed native report from `.build/review/native-review.json` by default. Supply the Python environment above.

```sh
python3 Scripts/prepare_mega.py
python3 Scripts/verify_release.py --ipa --python "$PWD/.build/ci-python/bin/python"
```

This step repeats core and offline checks, invokes xtool and checks the package. Keep unencrypted outputs on the authorized build host. The expected intermediate output is `xtool/Calc84.ipa`. The verified candidate should be named `Calc84-0.16.0-build-32.ipa` in its private `Releases/` subdirectory. Verify `Payload/Calc84.app/Calc84`, identifier `studio.n3mo.calc84`, exact version and build from `Brand.json`, icon, contents, notices, signing and entitlements. Record the size and SHA-256 digest of the actual delivery file. An unsigned package needs a compatible installer and signing identity. Changing the identity or data container can prevent access to the existing library.

For the public Actions run, the workflow invokes `.build/ci-python/bin/python Scripts/seal_ipa.py` before uploading `Calc84.ipa.enc` and `summary.json`. Verify the intended recipient and package digest before use. Keep the private decryption key off GitHub.

## Recover without the app

Use a trusted computer. Install Python 3.10+ and the pinned dependency before going offline. Keep the original archive unchanged. Provide the original secret interactively, outside shell history and logs.

```sh
python -m pip install -r Scripts/recovery-requirements.txt
python Scripts/recover.py "Library.calc84backup" --verify-only
python Scripts/recover.py "Library.calc84backup" --output "Recovered originals"
```

Use the archive's actual name. Historical formats remain supported. On Windows, **Recover Vault.cmd** provides prompts for an archive, output folder and secret. Choose a new output folder. Recovered originals and `metadata.json` are ordinary unencrypted files. Add `--include-deleted` for Recently Deleted items. Use `--salvage` only when intentionally requesting partial recovery of a damaged indexed archive.

For a provider snapshot, download the complete `c84/v1/<library ID>` folder with `objects/`, all parts and `snapshots/` intact. Give the reader a `.c84cloud` file in `snapshots/`. The tool assembles and verifies encrypted records locally.

[Compatibility](BRANDING.md) · [Security](../SECURITY.md) · [Rights and notices](../NOTICE.md)

## Historical review files

Extract the approved designs and upgrade capture folders into a single local
screens directory. Keep the simulator report from the same run beside it.
Run the following command in a clean checkout.

```sh
python3 Scripts/review_gallery.py .build/phases/screens .build/review/native-review.json .build/Calc84-Comparison
```

The gallery checks all PNG digests against the report before writing the offline
gallery and ZIP. Keep both local. The Actions check exercises both outputs on
the disposable runner without uploading either one.

For private delivery, use the recovery virtual environment on the recipient
computer to run `python Scripts/seal_ipa.py --generate`. Only the public
`Scripts/Delivery/recipient.pub` belongs in a review branch. The private key
stays in the recipient's home directory. After a green run, extract the sealed
artifact locally, then run `python Scripts/seal_ipa.py --decrypt PATH_TO_EXTRACTED_FOLDER`
in an empty destination directory using the script's absolute path. Verify the
printed SHA-256 against the device build. Without a recipient the workflow
discards the package. No certificate or signing password belongs in CI.

## Private device testing with the embedded activity

The existing CalculatorActivity extension contains the Live Activity, the circular Camera widget and the iOS 18 Camera control. The app and extension compile the same camera intent and template catalog. The widget preference lives in its own configuration. There is no shared App Group, public URL scheme, camera entitlement or locked capture extension. Check these routes on a signed phone with the extension intact.

The separate development build uses Xcode's generic iOS destination and Release configuration. In a clean checkout, prepare the device slice with `python3 Scripts/prepare_mega.py` and generate the project with `python3 Scripts/prepare_simulator.py --device-project`. The Calc84 scheme in `.build/device/Calc84Device.xcodeproj` contains the app and CalculatorActivity. It uses the production icon catalog, the same resources and the standard data container. The development project has no test targets or fixture media. Keep simulator and device dependencies in different checkouts.

Use the unsigned arm64 output only for private testing. Check the entire IPA with `python3 Scripts/check_brand.py --ipa PATH/Calc84.ipa` and `python3 Scripts/inspect_device.py PATH/Calc84.ipa`. The second check expects the iOS 26.2 SDK and iOS 17.0 deployment target. Verify the SHA-256 again after encrypted transfer. Keep private keys, raw device builds and logs out of GitHub. These checks do not grant release approval. The existing release validation and provisioning requirements still apply separately.

Before installing, create a fresh backup in Files outside the app and use **Check a Backup** with that file. Keep the recovery key separately. Preserve the existing app, signing identity and container. The installer must support the nested extension and its own identifier. Verify Live Activities on the actual phone after signing. The public-display permission is independent of the access block.
