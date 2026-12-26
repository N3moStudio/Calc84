# Calc84 design

**0.17.0 (41) · candidate under review**

The calculator must work immediately, including without access to the library. The locked screen, app switcher, help and notifications must never disclose file names, thumbnails, item counts, codes or recovery material.

## Calculator and library

Basic uses S3 Compact in every theme. At 402 pt wide, center a 304 × 384 pt grid of 64 pt circles with 16 pt gaps. Align the unboxed readout with the right edge. Keep Scientific independent of Basic sizing. The simulator comparison flag selects review settings only. It must never introduce another keypad or preference.

- A tap on **=** calculates. Only freshly entered digits held on **=** for half a second attempt access. Never use the calculated result for access.
- Prefer clear operator states and a readable error to a clipped expression or stale answer. Leave sufficient padding around the Home indicator and system overlays.
- Expose sorting directly. Distinguish a filtered library from an empty one. Preserve the scroll position when opening an item and returning. Support long press and VoiceOver selection. Make the number selected and the exit action legible.
- Keep import selection, authentication, review, progress and failure visibly separate. Allow cancellation at safe points. Explain whether a partial operation saved anything. Ask before a destructive action and keep a way back where recovery is supported.
- Group Create Backup, Import Backup and Check a Backup together. Identify the account and approval status before cloud transfers. Distinguish checking a backup from adding its contents.

## Settings and appearance

Retain the native navigation stack, system Back button and interactive swipe-back. Use compact grouped sections and a prominent **Make it yours** card leading to `AppearanceRoot`. Preserve all ten themes, Bloom for fresh installs and the existing Titanium migration. Preserve persisted appearance values without exposing retired layout, background, tint or surface selectors.

Use standard Liquid Glass for controls and navigation where supported, with older-iOS material and opaque accessibility fallbacks. Maintain readable foregrounds over artwork. Keep actions and destructive choices distinct through labels, layout and color. Aim for 44 × 44 pt or larger touch targets. Allow Dynamic Type, wrapping and keyboard access. Keep motion short and functional and respect Reduce Motion and Reduce Transparency.

## Private viewing and public math

- Hide Preview uses one opaque blue cover and a pale crossed eye across themes. Show the question before loading displayable content. Yes permits one visit. The optional unchecked session choice applies only after Yes. No, escape and interruption discard the request. Overviews, menus, paging neighbors, restore matches and transitions stay covered.
- Keep Hide Preview beside Photo Lock and offer batch changes in Privacy & Access. Keep cloud exclusions, backups and deletion protection independent. Use a shield for provider exclusions and a lock for deletion protection.
- Double Equals is off by default. Two short taps within 330 ms of monotonic time consume one pair. An additional 330 ms guard absorbs a third tap. Another key or a hold cancels the pair. Evaluate the first tap immediately and defer history until the pair is ruled out. A second deliberate pair restores normal authentication.
- The D4 activity uses a black card, the chosen mark without its tile and an optional completed calculation. Public math requires separate consent. Compact omits an answer that will not fit. Minimal uses the mark alone. The full empty line reads “nooo come back and do sum mathhh”. Every tap returns to the cleared calculator.

## Review evidence

Use disposable data. Keep paired light and dark captures, gesture paths, visual defects and accessibility findings together with the build, revision and device. Share only approved, sanitized synthetic captures through the public testing workflow. A website screenshot requires separate review for visible secrets and version accuracy.

See the [settings inventory](Docs/SETTINGS-FEATURE-MAP.md), [kit integration](Docs/SETTINGS-ADOPTION.md), [device checks](DEVICE-CHECKS.md) and [prior design history](https://github.com/N3moStudio/Calc84/blob/5774c88f0d419d297ff7fed1351ef5e71911f598/DESIGN.md).
