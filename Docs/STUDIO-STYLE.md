# Calc84 and Kept · Visual conventions

Use this as a guide for future screens. The two patches carry the implementation. Keep the host app’s navigation, branding, content, data and specialist controls.

## Settings

- Start with the native Settings title and a searchable list. Put Appearance first, using that app’s own artwork. Show the theme plus the size or display mode. Hide redundant artwork at accessibility sizes.
- Group destinations by task. Use short, semibold sentence-case headings. Use one background for a related group with subtle separators aligned to its labels. Avoid nesting a second card around every row.
- Use a 20 pt SF Symbol fitted inside a 28 pt square, then a 14 pt gap to the text. Keep a consistent 42 pt divider inset from the row content origin. Allow 56 pt minimum Settings row height and a minimum 44 pt interactive region. Make the whole row tappable.
- Reserve dimming for genuinely unavailable actions. Dim only the unavailable size stepper symbol at the two ends of the slider. Show a clear title and at most one useful detail. Let labels wrap at larger sizes. No extra confirmation when switching size or color.
- Search works on the English Settings destination labels and selected terms in these patches. Choose Backup Files and Check a Backup find Backups. Keep provider tasks searchable without combining unrelated words across controls. Search never includes private content. Add localized terms when localizing the Settings directory.

## Size

- Apply StudioPresentation to the app’s existing view tree. It reads the original system size even when a sheet reapplies it. Use StudioSizeSection in a native List or Form and let the host supply its surface and icon colors.
- Use a rounded system font design for ordinary SwiftUI text. Respect custom fonts, numeric displays and native controls. Use semantic font sizes so the slider can act on them. Keep existing geometry for the keypad, grids, charts and widget families. Let landscape toolbar shadows extend past the readout column while long expressions stay inside it. Check content at large sizes.
- Use the shared scale for padding and label gaps on Settings screens. The app saves the raw value in its own standard defaults domain under personal.studio.interfaceSize.v1. Changing one app does not update another.
- The scale follows Elsepin. Standard keeps the earlier one-step reduction. Large matches the system’s ordinary size. Clamp to the ordinary range from xSmall through xxxLarge. Accessibility categories retain their full size. The native slider reports its named position out of seven. In dark mode on iOS 26, check the contrast of the unfilled track against the surface. Several compact positions can share a minimum font size, so the Settings margins also change.

| Slider | Stored | Ordinary category shift | Appearance card vertical padding |
| --- | --- | --- | --- |
| Ultra compact | -2 | -5 | 12 pt |
| Extra compact | -1 | -4 | 13 pt |
| Compact | 0 | -3 | 14 pt |
| Small | 1 | -2 | 16 pt |
| Standard | 2 | -1 | 16 pt |
| Large | 3 | 0 | 16 pt |
| Largest | 4 | +1 | 16 pt |

## Buttons

Use StudioAction for a deliberate primary action or a short secondary action. Pass the host theme’s foreground and accent. Use 48 pt minimum for a main action and 44 pt for a compact action. A press fades the fill and scales to 97.5% for 0.16 seconds. Reduce Motion keeps the opacity cue alone. Plain rows use full-width hit testing without a second filled rectangle. Keep native NavigationLink, Picker, Toggle, role, disabled state, warnings and existing confirmation handlers. Do not apply a global button style to a calculator, chart, navigation bar or an entire Form.

## Color

Use the existing theme storage and semantic colors. The reference JSON includes the seven light and dark Elsepin values for each palette plus Kept’s derived role colors. It is a design reference. The apps need no runtime JSON loader. Preserve the original stored IDs, selections, display mode, user-chosen habit slots, legacy decoding and artwork. Choose a fresh name when two palettes differ. Avoid adding a duplicate tile when the actual colors already match.

## Prove the interaction

In the calculator, protect each accessibility label and value for a code-length standalone number, including the editor, previous expression, fitted result and scrolling result. A unary sign, parentheses, a trailing decimal point, a zero fraction or zero exponent and repeated Equals keep that protection. An error still announces its generic correction. Ordinary equations and recalled answers remain accessible.

In a backup review, put a solid dark circle behind the white Favorite heart. Mirror this badge in the spoken label. Omit both from covered items and grouped copies. Check the loaded thumbnails, source names, selection badges and the last row above the import bar.

Keep primary button text opaque when an action is unavailable. Dim the fill so the label stays readable in Dark and Light.

Use the Library three-line glass sort menu in Hidden and Recently Deleted. Keep their date and direction choices separate. The default is capture month, newest first. Custom Order spans months in one undated grid, with new snaps after the arranged ones. Use native drag handles with enough contrast on the row surface. Keep Cancel, Save and the Move Up and Move Down accessibility actions. Keep covered previews opaque and use numbered placeholders for rearranging them. Returning to a date order retains the last custom arrangement on this device.

Keep Albums & Folders open in a single scrolling row of top-level entries. The heading pushes the full directory with native back navigation and a + menu for New Album and New Folder. Keep Utilities collapsible. Hidden opens a normal grid with a Show button beside Sort. Keep the Visible and Hidden management picker in Settings. Keep existing albums and new names easy to find in Add to Album. Put tags in an optional disclosure. Put tags already on the selection first, then frequently used tags from visible originals. Offer search and Show More beyond five choices. Show how many selected snaps already have each tag only if all previews are visible. Keep drafts, item names and tags out of preferences.

On a photo or movie, keep the 44 pt Close, Lock and Snap Options symbols and the Details gesture hint readable over black letterboxing and bright frames. Pair the active theme’s text with its own surface just inside the native glass edge. Use a solid fill for Reduce Transparency or increased contrast. Check a fixed light theme and both adaptive appearances with actual media.

Check a small iPhone, a regular iPhone and an iPad where supported. Compare Ultra compact, Standard, Largest and the largest accessibility type. Test VoiceOver reading order and slider announcements, Reduce Motion, accent contrast, keyboard dismissal, search with no results, reachable controls and selection after relaunch. Record actual screenshots separately from concept previews.

## Calc84 implementation · review build 38

The source is the Calc84 Elsepin Style package, adapted to build 37 at 6e432d283b6e. Both interface and theme patches are integrated. See StudioNotices.md and StudioThemeNotices.md for attribution. Maintain this file and SETTINGS-FEATURE-MAP.md with design changes.

- Open Settings with the gear in Collections. Appearance precedes Backup & restore, Privacy, Library and Help. Use short descriptions to distinguish Files backups from provider uploads and Photo Lock from hiding a preview. Under Help, link directly to each guide. Match the destination and its nested labels, including Create Backup, Send via AirDrop, Emergency access block and Live Activity. Search only the fixed directory. Keep Lock & Return available for every query. Do not index account names, selected folders, codes or library content.
- Apply StudioPresentation at AppearanceRoot and inside Settings sheets. Always use the original system category as the base, so reopening a sheet can never compound scaling. Check actual label height at both ends of the slider and respect larger accessibility categories. StudioSizeSection uses the seven positions above. Ultra compact is the default. Reset to Standard changes only the size. Select System to follow the device. Do not add a separate theme reset.
- Division is the default app icon. Offer every design study and the previous 84 mark under Appearance → App Icon. Share the active artwork between Settings and About. Show the active icon in the App Icon row. Read the installed choice from UIKit. Save the confirmed artwork independently. If iOS later resets the Home Screen, show the difference and wait for an explicit tap to reapply it. When UIKit reports no alternate icon support, label the picker as in-app only and keep that preference separate. Never send it to the Home Screen automatically. Retry a transient failure once while active. If the system declines a request, Cancel preserves the previous choice. Only an explicit Use in Calc84 only action changes local artwork after that failure. Theme and size resets must leave it alone.
- Use a single black-and-white palette. Offer System, Light and Dark under Display mode. Default to Dark. Resolve all retired palettes to Dark without changing the separate icon or interface size.
- Use SettingsRow for aligned rows, StudioHeading for groups, StudioAction for deliberate actions and studioPress for specialized shapes. Leave native menus, confirmation dialogs, system sheets, keypad geometry, history detents, media gestures, access checks and destructive confirmations with their current owners. Keep the app’s Liquid Glass and solid accessibility fallbacks.
- Use the selected theme on the calculator, including scientific mode, rotation and live edits. Use canvas, text, muted, surface, accent and on-accent colors. Keep rounded numerals, readable utility keys and the glass toolbar. Apple's sizing reference applies only to geometry. Keep the editable readout directly on the canvas. Test single taps, selection length announcements, replacement and deletion after long or short inputs.
- Follow the [basic](https://support.apple.com/guide/iphone/use-the-basic-calculator-iph1ac0b5cc/26/ios/26) and [scientific](https://support.apple.com/guide/iphone/use-the-scientific-calculator-iphb977c4c0e/26/ios/26) iPhone layouts. Basic portrait now fills the phone width with 16 pt side margins and 8 pt gaps. The updated phone reference replaces the earlier compact grid. At 440 pt use four columns and five rows of 96 × 90 pt keys, 38 pt digits, a 28 pt expression, a 72 pt readout and 28 pt below the keypad inside the safe area. At 402 pt the keys are 86.5 × 81 pt. The Liquid Glass mode panel opens downward below the calculator glyph and marks the current mode. Keep the gear and calculator button fixed. Respect Reduce Motion and Reduce Transparency. Calculator Settings fits its Appearance card and version and opens Appearance at full height. Allow a large sheet for accessibility text and keep the full content reachable in compact height. Keep both readout lines unboxed and aligned with the operator column. Scale down only as space requires, with a 44 pt minimum and no size picker. In scientific mode align five rows of six functions above five rows of four number and operator keys. Rotate to ten columns and five rows. Use capsules and keep touch targets at least 44 pt. Preserve direct typed entry, half-second hold, session memory clearing and the editable caret. Compare 128 + 36 in both modes on the simulator.
- Review the standard and alternate settings layouts in light and dark mode. Start in Scientific when no mode is saved. Verify that an explicit Basic or Scientific choice survives relaunch and theme changes. Clear private inputs on lock. Never persist the calculator expression, history, memory or unlock state. Check that swiping into the app switcher and returning directly requires authentication again, including from the viewer and presented sheets.

## Photo protection

- Keep the grid quiet. Use a small white outline shield for a Never Upload exclusion on one service and a crossed-out cloud for an explicit block on both. Photo Lock alone never adds the Cloud Lock icon. Keep the white dot for an eligible service without a verified copy and the spinner for an active upload. The lock marks Photo Lock, separately from the heart. Describe the exact providers and deletion status to VoiceOver, including after loading or recycling a thumbnail.
- Keep the selection bar at Share, Albums & Tags and Delete. Each action has one explicit accessible label and a separate full-width tap target within its column. For an all-locked selection replace Delete with Review Locked. A locked snap in the viewer also shows a padlock in place of the trash button. Tapping it opens the read-only review. For a mixed selection show the eligible count out of the total, a read-only list of protected snaps and a separate count-specific confirmation. Use neutral Move or Delete on the left and a blue Cancel on the right, stacking the buttons at accessibility sizes. Keep hidden names and thumbnails out of this list. Offer Photo Lock in Details and a monthly grid under Privacy & Access for multiple items. Block deletion, including linked video and preview, and new provider uploads. Keep existing provider choices and favorites. Confirm before unlocking. In Details keep Hide Preview beside Photo Lock. Name each switch in its explanation so covering a thumbnail cannot be mistaken for blocking deletion or uploads.
- For an unprotected selection use a centered system alert for moving items and for permanent deletion. Place neutral Move or Delete first and highlight Cancel as the safe default. The system alert needs a separate tint scope so a pink theme cannot also color the words on a blue Cancel button. Inspect the actual text contrast. Dim disabled Delete in the selection bar. Only Recently Deleted offers irreversible Delete, with an explicit warning. Keep the system material, accessibility sizing and older iOS fallback. Dismiss on lock. Leave system Photos permission prompts for imported originals intact.

## Appearance and browsing

Use the same Appearance view with the public calculator gear and the unlocked Settings directory. Start with App Icon, followed by Display mode and Interface size. At accessibility sizes put the slider ahead of the stacked mode controls. Each mode has a miniature preview and a selected checkmark. Keep the slider still during a drag. Show the new size name immediately and reflow the screen when the user releases the thumb.

Use 8 pt internal spacing, 16 pt edges and 24 pt section intervals. Set hierarchy with a rounded result, title, headline, body and secondary text. Keep 44 pt minimum hits, direct size controls, native navigation, the seven existing sizes and the original reset actions. Preserve solid high-contrast alternatives and Reduce Transparency. A theme change stays in the same navigation stack.

All shows the complete active grid in the chosen order. Tapping the active Library tab steps back one filter. Switching from Search or Collections to Library preserves the current filter and its history. Manage covered items in Settings → Hide Preview → Hidden. Use one stationary three-line Filter and Sort menu. Show the current filter beside the count. Draw the media canvas edge to edge, fitting the complete image and using glass for controls. Details stays reachable by swiping and through the options menu as well as by its own information button.

## Backup and recovery language

Use “Choose Files” and “Choose Backup Files” when the next step is a picker. Keep “Choose Backup File” singular for checking one file. Align the native separator below a centered picker button with the instructions. Keep import and confirmation separate.

Use “Files backup” for the section, even on a fresh library. Use “saved” for an exported backup whose bytes were read back. Keep Never Upload, Photo Lock and unselected counts distinct. Count an item with both restrictions once under Never Upload, which continues after removing Photo Lock. Reserve a successful recovery check for an exact archive opened with its own recovery key or file password. A write committed at lock must mark the old copy out of date without restoring a private screen. Hide item-level tags and album membership summaries in covered selections. The recovery picker lists concealed items with neutral numbered labels and no source-derived search terms. These protections never change the stored album or tag data. In Exact Copies, cover the whole matching group when one copy is hidden. Show copy numbers and lock status, omit revealing sizes, and require consent before displaying a match. Preserve the underlying individual flags and the last-copy safeguard. Use the same pre-confirmation wording for a covered still and Live Photo. In dated lists and while scrubbing, use only visible items for month labels and counts. Retain the actual order of all items, including covered ones. A manual Pause Indexing lasts through tab changes for the current unlocked session. An unreadable photo waits for Index New Photos or the next session. New imports remain eligible.

## Live Activity sizing

Use a 92 pt minimum black Lock Screen card at ordinary text sizes with room for a full-sized equation. The expanded region uses its own narrower layout. Let accessibility text wrap. The simulator captures the production lines and marks, while the phone controls placement.

## Privacy surfaces

Keep calculator keys, the readout and History legible on light and dark monochrome backgrounds. Test mode persistence after a cold launch and compare the same expression in both orientations. Preserve the medium glass History sheet, Copy Equation and Copy Answer. Use primary text for both lines over tinted glass. Use it also for the duplicate count and instructions on the backup review bar. Reserve its height below the scrollable thumbnails at ordinary sizes so it cannot cover the final selection badge or source. At accessibility sizes and on short windows the action stays in the scrollable content. Keep expressions smaller than results. The calculator gear opens Appearance without exposing private settings.

Library uses five square columns with narrow gutters. Keep the canvas solid behind the title and leave 16 pt of clearance above the dock. Open at the newest end with the newest snaps at the bottom by default. Follow new arrivals only while already at that end. Honor saved order settings. Albums and Search use three. Use two at accessibility sizes. Give Search its own native role beside Library and Collections. Group Pinned, Utilities and Albums & Folders in Collections. Place a scrolling, privacy-aware cover above the month grid inside personal albums. Keep the menu target at least 44 pt. The Search tab adds Done to return to the tab and route it came from. Never read private content to decorate a public screen. Allow the active filter name to wrap at accessibility sizes. Keep a round + with the Add to Library accessibility label. On portrait phones with room beside the separate Search tab, use the approved B layout. Place a 56 pt + immediately left of Search on Library only. Put Lock, Filter and Select at the top in that order with 16 pt gaps. Keep the same placement at accessibility sizes on wide portrait phones. Move the controls onto their own line, keeping Lock beside Filter. Retain the previous header only when the tab bar has no safe gap. Selection keeps its own actions. Display month headers and a floating month and year while scrubbing at the right edge. Settings offers Hide Preview and Photo Lock directly as well as in Code & Recovery. Both managers use three columns or two with accessibility text.

Use the theme’s opaque surface and a small muted crossed eye for hidden media. The cover uses only palette colors and adapts to light and dark mode. Never sample a covered thumbnail for a transition. Use “View hidden photo?” or “View hidden video?” with an unchecked “Show all previews this session”. A one-time visit or Skip prompts only leaves every cover intact. Temporary grants never affect wallpaper, indexing, exports, restore previews or the stored flags. Put neutral Yes left and prominent white-on-blue No right. Keep the surrounding controls themed. Back the selected checkmark with opaque on-accent ink so it stays legible over any thumbnail. Use the theme’s muted text for search and recovery prompts and explain the accepted credentials outside the field.

D4 uses #000000 on the card alone. Show the selected standalone icon mark, Calc84 and a chevron on the expanded Island and Lock Screen. Emphasize only the answer. Division is the default. Keep the orange Equals circle on Four Keys. Decode the transparent PNG from the widget bundle and check its visible pixels at both mark sizes. Use one line for the empty message at ordinary sizes and allow wrapping at accessibility sizes. Preserve the original Home Screen assets. Review the actual extension on both system surfaces, including the empty line, long answers and accessibility text.

Show “Back up new items” only in the unlocked Library tab outside selection, import review and active work. Check for an active original added after this library’s last saved Files copy, or an original with no matching copy. Skip originals already covered by a checked cloud backup. A week passing or editing details alone must never trigger the reminder. Keep the seven-day pause after a Files backup and respect Private Backup Reminders. Use a compact row with separate 44 pt targets to open Backups or dismiss for one day with ×. Let larger text wrap. Keep update guidance in Backups and keep Resume Backup available after unlocking.

In the unlocked Settings, put the code and key, emergency block, Files and cloud backups, preview and deletion controls and text search first. Group cleanup actions and guides behind descriptive rows. Show a space warning only for insufficient room. Keep password entry private and clear it on exit. A file password belongs to a single export. The default remains Recovery Key.


## Build 41 review refinements

Keep the camera shortcut monochrome. The default button uses the familiar camera symbol. Offer the same 15 extra drawings on both keypads and in the small Lock Screen widget. The glyph is decorative and never changes capture mode, permission requirements or saved media. Keep thumbnails, counters, names, and history off the widget.

Pair History with Settings on the left and Mode with Camera on the right. Keep each target at least 44 pt square in both calculator modes. Camera has a live, full-color viewfinder and no last-shot preview. Use a white photo shutter, a red video shutter and a square stop symbol with a visible timer and Recording label. Show Done throughout. A closed or interrupted camera never starts recording by itself.

Use the gear in Collections for Settings. The calculator gear only opens public appearance and version information. Mark the selected display mode with a checkmark. Keep mode and angle choices in the anchored calculator menu. Fit the sheet to Appearance and app identity, with room for accessibility text.

Keep photos and video previews in color when the controls are monochrome. In the full album grid, place a small pin beside each pinned title. Announce the pinned state once. Omit this extra glyph in the Pinned strip.

After reviewing a backup, place the optional Albums, folders & tags row under the filters. Show only folder destinations and memberships justified by visible snaps. A read-only half sheet groups albums under their folders and distinguishes new albums from existing ones. Name tags as they will appear. Case variants stay separate. Done returns to the same selection. Keep hidden previews, hidden-only names and deleted-only matches out of both the display and spoken labels.

Keep filter and sort in one glass menu with a spoken label and show the active filter alongside the Snaps count. Preserve tab history and the query when widening a search. During selection leave the original Share, Albums & Tags and Delete controls in place. A long press on a custom album and its gear open the same settings. Keep each album action at least 44 pt square. Keep the album title next to Lock, Add and the gear. Place Sort and Select beside the count, as in Recently Deleted. Show the album title and snap count once above the full-width cover. Keep its spoken description when scrolling by month. Read the four cover tiles left to right, then top to bottom. Never show a hidden preview as a cover.

Place all three protections before dates in Details and preserve the read-only import time. Lead Backups with Create Backup, followed by import, verification and encrypted AirDrop transfer. Keep the reminder switch with the backup folder. Keep the emergency switch beside access and recovery, with private help on the same page.

Use a full-width primary button for Create Backup and inset the status text clear of the grouped row’s corners. Apply `monochromeSwitch()` directly to native switches so list and form styles keep the white thumb distinct from the track. Check both positions visually in Dark and Light alongside the accessibility value.

In a full Library grid, show the month beside the count when space permits. Follow the leading visible month, give an active filter priority and keep hidden-only dates private. Keep the count accessible independently.

Reserve the previous calculation’s height when the mode panel covers the expression. Keep the answer visible beside the panel if it fits, then restore the original readout on dismissal. Preserve editing and the positions of the gear and keys.

## Photo viewer and temporary access

Center the capture date and time between Back and Snap Options in a compact glass capsule. A nearby place is approximate and comes from the offline GeoNames index. Never substitute an import time for a missing capture date. Keep Share, Favorite, Info, Adjust and Delete within thumb reach. Place the thumbnail strip and video scrubber above these controls. Single-tap to hide or restore the controls. Keep double tap and pinch available for zoom.

Use native interactive zoom to a permitted, visible source on iOS 18 and later. In a private visit move the live page with the finger and allow dragging back to cancel. Never send a one-time image to a thumbnail or transition. Honor Reduce Motion. Swipe up or tap Info for a half-height sheet. Lead with tags for an eligible snap. Expand for tag editing, the import date, backup status and protection switches. Preserve per-provider choices and direct access to lock from Snap Options.

Bind each grid cell when it returns to the screen, even if UIKit kept the cell offscreen. Prepare its image in the background. Size the filmstrip for a 44-point tile, keep thumbnail decoding separate from full-size viewing and check permission again before displaying the result. Keep the existing grid in place when a preview grant changes.

When opening the viewer, reuse available grid thumbnails for ordinary snaps in the same unlocked library. Never borrow a hidden thumbnail, even during a temporary reveal. If the grid has no image, load the small strip thumbnail independently. Check every visible slot in the photo and video examples, including the covered neighbor.

Show Temporarily is shared by Settings and the Hidden utility. Distinguish showing thumbnails from skipping prompts. Give both an end time and End Now. An earlier interruption or lock ends access. Never add newly hidden or imported items to an existing grant.


### Tags in Library and Details

Use a single collapsed Albums row followed by Current Tags and Saved Tags. Give each small tag a 44 pt tap target. A white tag with × is attached. A dark tag with + is available to add. Keep the entry field in Current Tags. Return accepts a name, using lowercase and replacing spaces with dashes. Match existing tags and keep the saved list searchable. Use a 425 ms ease for movement between lists and disable travel with Reduce Motion. Save and Cancel apply to the entire draft. Keep covered memberships private, including in mixed selections.
