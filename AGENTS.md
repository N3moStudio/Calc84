# Calc84 project guidance

For appearance/settings work, read and maintain the [Studio design guide](Docs/STUDIO-STYLE.md) alongside future changes. Also read `UI/NativeSettingsKit/DESIGN.md` and `ADOPTION.md`, then `Docs/SETTINGS-FEATURE-MAP.md` and `Docs/SETTINGS-ADOPTION.md`. The kit is a retained reference package. Adapt presentation through Calc84's existing palette, AppearanceRoot, and real model bindings.

Preserve settings, saved keys/defaults, backup compatibility, permissions, access restrictions, cancellation and confirmations. Update the feature map before moving controls. Use compact rounded text once, task-based groups, the larger branded appearance card, and native navigation. The November 8 user decision makes Liquid Glass standard, removes its surface picker, and retires Titanium to Bloom. Keep legacy values decodable and accessibility fallbacks intact.

Use installed Apple skills selectively. Do not reset branding or approved settings from old exploratory mockups. Keep native compilation, simulator/device layout and portable source checks distinct. Delegate sparingly and never send source or keys to an external AI service without authorization.

Build/deliver an IPA or publish only when requested. Keep raw build evidence private. For an explicitly requested IPA delivery use the user's current delivery folder and provide only the latest IPA for this project.

## Review boundaries

The authorized GitHub test branch is `review/native-36` in [N3moStudio/Calc84](https://github.com/N3moStudio/Calc84). Treat its contents, job output and downloadable artifacts as public. Keep private review material, raw logs, credentials and unencrypted packages out of GitHub. Limit uploads to approved synthetic captures, filtered QA summaries and the encrypted device artifact. Keep decryption material separate. Do not tag or release the app. Website deployment requires separate approval. Check [status](PROJECT_STATUS.md), [compatibility](Docs/BRANDING.md) and [licensing scope](NOTICE.md) before packaging.
