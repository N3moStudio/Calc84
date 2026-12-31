# Calc84 review status

**0.17.0 (43) has a private unsigned test build.** Development on `codex/calc84-finish-41` started from `review/native-36` in [N3moStudio/Calc84](https://github.com/N3moStudio/Calc84). The in-place rename preserved repository ID `1430640983` and the default branch `main`. Keep the installable IPA private.

## Build 43 unlock fix

Build 42 could exceed the iPhone thread stack when creating the Library after a successful code entry. LibraryPane now stores builders at each presentation boundary. The [unsigned build 43 package](https://github.com/N3moStudio/Calc84/actions/runs/52900308654) passed inspection. None of the seven direct getter calls from the outer Library body through pane navigation remain in its arm64 executable.

On an iOS 26.2 simulator, the [41 to 43 check](https://github.com/N3moStudio/Calc84/actions/runs/52900302876) seeded 74 synthetic photos, installed the update in place, entered the code, held Equals and reached the populated grid on two launches. The [41 to 42 control](https://github.com/N3moStudio/Calc84/actions/runs/52899903292) also passed. The affected physical phone and a direct 42 to 43 installation remain unverified. No vault format or key changes.

## Build 42 focused review

[Final simulator checks](https://github.com/N3moStudio/Calc84/actions/runs/52886272913) on `f02b01c` passed 27 backup checks and three gallery, media and tag walkthroughs. The first scheduling attempt had no runners. The retry completed on iOS 26.2. It verified the same saved password backup through Check, duplicate review, import and relaunch. Earlier runs failed at import and the album name assertion. The final gallery also checks for rendered color in the sample Years and Months views.

[Device build](https://github.com/N3moStudio/Calc84/actions/runs/52886300278) on `96bb541` added only the temporary packaging workflow to that revision. Both arm64 targets are unsigned. The package and private upload matched. The full iPhone suite, upgrade over build 41, physical camera, Lock Screen widget and on-device animation performance remain unverified on this revision.

## Current iOS review scope

The shorter [development review](.github/workflows/candidate.yml) covers only the current revision. It excludes building prior versions and testing installs over builds 30 and 40. Report these upgrades as **untested** for this revision. Opening an older backup checks archive compatibility. It does not establish that an in-place update preserved the installed library, preferences or device credentials.

The current check selects the iPhone 17 Pro Max on iOS 26.2. The current suite uses one runtime and covers both calculator modes, library indexing, imports and recovery. The walkthrough follows calculator edits and a theme change, repeated album and search navigation, Settings search, locking and reentry. Component captures show the SwiftUI activity views and consent prompts on synthetic inputs. Verify system Live Activity presentation and physical device behavior separately. A private unsigned test package alone does not establish readiness to install over an existing library.

Record the commit, completed checks, failures and skips for each run. Historical results below apply only to the revisions tested. This scope leaves private delivery requirements unchanged.

**Before updating an existing installation**, [create and verify a full backup](SETUP.md#before-updating). Keep the file outside the app and its recovery key separately.

## Later Utilities work

Keep these out of build 42. Revisit Duplicates with a dedicated photo review, QR Codes with on-device detection, and Map with location consent and hidden-preview checks. Retain import duplicate protection throughout.

## Build 41 baseline checklist

Compare both keypads in Bloom and Glacier at the same dimensions, including scientific landscape. Confirm the selected mode after a cold launch. Check immediate locking on scene deactivation, repeated UIKit notifications, Home from the photo viewer, first Photos access and return from Files before authorizing a fresh unlock. Verify the real app switcher on a signed phone.

## Earlier review plans and results

**Build 40** called for checking system prompt colors in Bloom, the disabled Delete button for locked selections, single-item month headers and a direct upgrade with a locked build 39 photo. These were planned checks.

**Build 39** included Photo Lock, provider exclusions and deletion checks. Its review plan included simulator installs over builds 30 and 38. The [build 39 verification](https://github.com/N3moStudio/Calc84/actions/runs/51504713314) passed on retry. Its screenshots revealed low-contrast alert labels with Bloom.

## Evidence by revision

| Revision | What the evidence establishes |
| --- | --- |
| 0.17.0 (38) | Use the [review workflow](https://github.com/N3moStudio/Calc84/actions/workflows/ipa.yml) for the exact candidate commit, commands, failures and omissions. Current file names, interface designs and planned checks alone do not attest to a build or installation. |
| [0.15.2 (31) at 5774c88](https://github.com/N3moStudio/Calc84/actions/runs/49150717796) | Five verification jobs passed on the earlier source. The run included 230 core tests, independent recovery, simulator setup and Photos recovery. Provider checks used controlled responses and public connection checks. |
| [0.15.1 (30)](https://github.com/N3moStudio/Calc84/actions/runs/47123645600) | Historical device build and package validation. These results apply only to that earlier build. |
| [0.15.0 (29)](Docs/Testing/Media-results-0.15.0.md) | Historical capacity and simulator measurements. |

## Conditions for private delivery

- Use a clean revision, disposable fixtures and isolated macOS simulator testing. Check that both native test suites ran and report skips. Verify a fresh install and a restore into a separate disposable installation. Record in-place upgrades as untested in this current-app review.
- Require native and independent recovery round trips for the new extension, plus wrong-key, damage and historical backup cases. Preserve every original and test copy on failure.
- Validate the exact arm64 package, resources, notices, version, executable, signing state, identifier and digest. Withhold any candidate with failed or incomplete critical checks.
- Only sanitized synthetic captures, structured results and a device package encrypted on the runner may enter review artifacts. No public app release, website preview or deployment is authorized.
- Record live MEGA and Koofr transfers, two-device AirDrop, device signing and installation, real provider grants and performance independently. A simulator result cannot establish them.

[Build instructions](Docs/BUILDING.md) · [Phone acceptance](DEVICE-CHECKS.md) · [Compatibility](Docs/BRANDING.md) · [Rights review](Docs/RIGHTS-REVIEW.md)
