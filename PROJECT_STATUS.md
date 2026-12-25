# Calc84 review status

**0.17.0 (41) is a review candidate.** The public repository is [N3moStudio/Calc84](https://github.com/N3moStudio/Calc84). Its in-place rename preserved repository ID `1430640983` and the default branch `main`. The public testing branch is `review/native-36`. Keep the installable IPA private.

## Current iOS review scope

Run the five iOS 26 simulator phases in parallel when runners are available. Keep media and backup integration, setup and settings, both design variants, device layouts and the library walkthrough. Exercise one in-place upgrade from build 30 on the current OS. Keep the legacy comparison phase available locally only. Prioritize newer runtimes as they become available. This testing scope leaves the minimum deployment target unchanged.

## Build 41 review

Both keypads use the selected palette. Compare Bloom with Glacier at the same dimensions, including scientific landscape. Confirm the selected mode after a cold launch. Check immediate locking on scene deactivation, repeated UIKit notifications, Home from the photo viewer, and return from Files before authorizing a fresh unlock. The first Photos access prompt has a narrow foreground exception. Backgrounding always locks. Verify the real app switcher on a signed phone.

## Build 40 review

Keep system prompts independent of the app tint. Check the actual foreground colors with Bloom enabled, the locked selection's disabled Delete button and the month header for a single item. The simulator matrix also tests a direct upgrade with a locked build 39 photo. This entry describes required checks, pending the results for this exact revision.

## Build 39 review

Photo Lock in Details and Privacy & Access blocks deletion and new provider uploads together. The selection bar keeps Share, Add to Album and Delete. Both deletion prompts emphasize Cancel. Provider-specific Never Upload choices are preserved. Check active, protected and mixed selections, cancel and confirm, and verify a protected Live Photo survives an attempted removal. The journey now includes direct simulator installs from builds 30 and 38 in addition to the upgrade matrix. The [build 39 verification](https://github.com/N3moStudio/Calc84/actions/runs/51504713314) passed on retry. Its screenshots revealed low-contrast alert labels with Bloom.

## Evidence by revision

| Revision | What the evidence establishes |
| --- | --- |
| 0.17.0 (38) | Use the [review workflow](https://github.com/N3moStudio/Calc84/actions/workflows/ipa.yml) for the exact candidate commit, commands, failures and omissions. Current file names, interface designs and planned checks alone do not attest to a build or installation. |
| [0.15.2 (31) at 5774c88](https://github.com/N3moStudio/Calc84/actions/runs/49150717796) | Five verification jobs passed on the earlier source. The run included 230 core tests, independent recovery, simulator setup and Photos recovery. Provider checks used controlled responses and public connection checks. |
| [0.15.1 (30)](https://github.com/N3moStudio/Calc84/actions/runs/47123645600) | Historical device build and package validation. These results apply only to that earlier build. |
| [0.15.0 (29)](Docs/Testing/Media-results-0.15.0.md) | Historical capacity and simulator measurements. |

## Conditions for private delivery

- Use a clean revision, disposable fixtures and isolated macOS simulator testing. Check that both native test suites ran and report skips. Verify a seeded upgrade and fresh install.
- Require native and independent recovery round trips for the new extension, plus wrong-key, damage and historical backup cases. Preserve every original and test copy on failure.
- Validate the exact arm64 package, resources, notices, version, executable, signing state, identifier and digest. Withhold any candidate with failed or incomplete critical checks.
- Only sanitized synthetic captures, structured results and a device package encrypted on the runner may enter review artifacts. No public app release, website preview or deployment is authorized.
- Record live MEGA and Koofr transfers, two-device AirDrop, device signing and installation, real provider grants and performance independently. A simulator result cannot establish them.

[Build instructions](Docs/BUILDING.md) · [Phone acceptance](DEVICE-CHECKS.md) · [Compatibility](Docs/BRANDING.md) · [Rights review](Docs/RIGHTS-REVIEW.md)
