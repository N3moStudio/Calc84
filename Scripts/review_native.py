"""Run independent native review phases only on disposable CI simulators."""
import argparse
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import struct
import subprocess
import sys
import time

from review_gates import (APP, HEAVY, PHASES, PHONE, PROBE, REVIEW, ROOT, SCREEN_NAMES, SEED, UI,
                          check_native, check_summary, diagnostics, expected, passed_cases, require, revision,
                          source_digest, verify_methods)

OUT = ROOT / '.build/review'
SIM = ROOT / '.build/simulator'
BUNDLE = 'studio.n3mo.calc84'
PHOTO = UI + '/' + UI + '/testPhotoAccessForRestore'
MOTION = UI + '/' + UI + '/testNativeTabsWithReduceMotion'
JOURNEY = UI + '/' + UI + '/testCalculatorSetupLibraryAndBackupJourneys'
REVIEW_WIDE = UI + '/' + UI + '/testReviewWideScientific'


def simctl(*args, check=True):
    return subprocess.run(['xcrun', 'simctl', *args], text=True, check=check,
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).stdout.strip()


def boot(device):
    simctl('bootstatus', device, '-b')


def set_simulator_appearance(device, mode):
    # Ensure SpringBoard and the app both inherit the selected appearance.
    # Use the same cold-start sequence for the paired designs and mode tests.
    simctl('ui', device, 'appearance', mode)
    simctl('shutdown', device)
    boot(device)
    time.sleep(5)


def check_capture(data, state, display):
    """Make sure the exported file still matches the oriented XCTest window."""
    require(state in display and data[:16] == b'\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR' and len(data) >= 24,
            'Missing PNG geometry for ' + state)
    width, height, scale = display[state]
    wide = state.endswith('-wide')
    require(scale in (1, 2, 3) and (width > height if wide else height > width)
            and struct.unpack('>II', data[16:24]) == (width * scale, height * scale),
            'Cropped or misoriented screenshot for ' + state)


def export_screens(folder, target, approved=SCREEN_NAMES, *, display=None):
    """Allowlist named screenshots only. Discard all automatic and failure attachments."""
    target.mkdir(parents=True, exist_ok=True)
    hashes = {}
    for record in json.loads((folder / 'manifest.json').read_text()):
        for entry in record.get('attachments', []):
            suggested = entry.get('suggestedHumanReadableName', '')
            match = re.fullmatch(r'(review-[a-z-]+)(?:_[^/]*)?\.(?:png|jpe?g|heic)', suggested, re.I)
            if not match or match[1] not in approved:
                continue
            name = match[1]
            path = (folder / entry['exportedFileName']).resolve()
            require(path.parent == folder.resolve() and name not in hashes,
                    'Duplicate or unsafe attachment path')
            final = target / (name + '.png')
            data = path.read_bytes()
            if data.startswith(b'\x89PNG\r\n\x1a\n'):
                final.write_bytes(data)
            else:
                subprocess.run(['sips', '-s', 'format', 'png', path, '--out', final],
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
            png = final.read_bytes()
            if display is not None:
                check_capture(png, name.removeprefix('review-'), display)
            hashes[name] = hashlib.sha256(png).hexdigest()
    require(hashes, 'No approved screenshots')
    return hashes


DEVICE_SCREENS = ['basic-tall', 'basic-wide', 'science-tall', 'science-wide']
# A focused pass is separate from the complete native acceptance phases.
ROTATION_METHODS = {UI + '/' + UI + '/' + method for method in (
    'testCalculatorBasicAndScientificKeySizes',
    'testCalculatorChainsAcrossRotation',
    'testCalculatorHistoryClearRequiresConfirmationAndPreservesCurrentEntry',
    'testCalculatorHistoryCopyButtonLeavesTheEntryAndHistoryIntact',
    'testCalculatorScientificFunctionsAndLandscape',
    'testReviewWideScientific')}
ROTATION_SCREENS = [*DEVICE_SCREENS, 'scientific', 'scientific-wide', 'history']
DISPLAY_MODES = ('system', 'light', 'dark')
PALETTE = ['palette-' + mode for mode in DISPLAY_MODES] + ['history']

# Split independent long journeys across jobs. Every test must still be discovered.
PALETTE_TEST = UI + '/' + UI + '/testCompactPalettesAndSizing'
BACKUP_ROUTE = 'testBackupQueueAndNestedImportsReturnToLibrary'
PASSWORD_ROUTE = 'testFilePasswordExportCheckAndImport'
PASSWORD_SCREENS = ['file-protection']
PHOTOS_RECOVERY = 'testPhotosImportSurvivesTerminationAtAccessPrompt'
PHOTOS_RECOVERY_SCREENS = ['photos-interrupted', 'photos-stop-confirm', 'photos-after-retry']
# These steps share the simulator which just granted access to the test photo.
# Use separate processes for the fixture, user interaction and byte verification.
PHOTO_STAGE = APP + '/PhotosColdLaunchTests/testStageRealPhotosForColdLaunch'
PHOTO_PARTIAL = UI + '/' + UI + '/testPartialPhotoImportSurvivesColdLaunch'
PHOTO_VERIFY = APP + '/PhotosColdLaunchTests/testVerifyRealPhotosAfterColdLaunch'
PHOTO_COLD = {PHOTO_STAGE, PHOTO_PARTIAL, PHOTO_VERIFY}
PHOTO_COLD_SCREENS = ['photos-partial', 'photos-resumed']
PHOTOS_UI = {f'{UI}/{UI}/{name}' for name in (
    PHOTOS_RECOVERY, 'testPhotosStopInterruptedImportPreservesOriginal', 'testOriginalDeletionDenial')}
BACKUP_ROUTE_SCREENS = ['overlap-review', 'overlap-organization', 'overlap-complete', 'overlap-library',
                        'overlap-missing', 'overlap-confirm', 'overlap-updated', 'overlap-restored']
PRIVACY = {UI + '/' + UI + '/' + name for name in (
    'testDoubleEqualsBlocksAcrossLaunchAndNeverAuthenticates',
    'testOriginalDeletionDenial', 'testHiddenPreviewConsentEndsAtLock', BACKUP_ROUTE)}


def edit_cases():
    app = {APP + '/' + name for name in (
        'LibraryContentStoreTests/testHiddenLivePhotoAndStillHaveTheSameExportAndDeletionNotices',
        'StudioAppearanceTests/testCameraSavesSearchExcludesRetiredLibraryTools',
        'LibraryContentStoreTests/testIdleIndexBatchesKeepGridStableAndChangedQueriesDropStaleSelections',
        'LibraryContentStoreTests/testUnreadablePhotosWaitForRetryWithoutBlockingNewImports',
        'LibraryContentStoreTests/testManualIndexingPauseSurvivesReopeningSettingsUntilExplicitResumeOrLock',
        'LibraryContentStoreTests/testMonthHeadersUseActiveDateSourceAndKeepSectionIDs',
        'LibraryContentStoreTests/testSmartAlbumCountsMatchRoutesForActiveOriginalsOnly',
        'BackupUpdateGuidanceTests/testProviderStatusCountsEachActiveOriginalOnce',
        'BackupUpdateGuidanceTests/testGuidanceRequiresCurrentFilesCopyAndExactRecoveryEvidence',
        'StudioAppearanceTests/testSettingsSearchFindsNestedDestinations',
        'MemoryGridTests/testOverviewDatesExcludeHiddenMonthsAndCountsWithoutReordering',
        'MemoryGridTests/testReviewDatesRespectConcealedDuplicatesAcrossRowsAndFilters',
        'MemoryGridTests/testHiddenPreviewRejectsCachedPixelsTransitionAndStaleResults')}
    ui = {UI + '/' + UI + '/testCalculatorScientificReciprocalAndClearingAnExponent'}
    require(app <= expected(APP) and ui <= expected(UI), 'Missing input and library regression tests')
    return app, ui


def device_choices():
    # Candidate QA always uses the reference phone.
    # Keep the existing delivery workflow's independent requirements intact.
    if os.getenv('GITHUB_REF') != 'refs/heads/review/native-36' or os.getenv('CALC84_SPLIT_QA') == '1':
        return {'phone': [PHONE]}
    return {'compact': ['iPhone SE (3rd generation)', 'iPhone 13 mini', 'iPhone 16e'],
            'large': ['iPhone 17 Pro Max', 'iPhone 16 Pro Max'],
            'tablet': ['iPad Pro 13-inch (M5)', 'iPad Pro 13-inch (M4)', 'iPad (A16)']}


FILTER_SCREENS = ['filter-all', 'filter-photos', 'deleted-sort']
LIBRARY_FILTERS = ['library-all', 'library-sort', 'library-videos', 'library-added', 'library-details', 'library-grid']
GALLERY_SCREENS = ['gallery-light', 'gallery-dark', 'gallery-accessibility', 'gallery-month', 'gallery-photo',
                   'gallery-video', 'gallery-locks', 'gallery-selection', 'gallery-delete',
                   'gallery-latest', 'gallery-years', 'gallery-months']
HIDDEN_SCREENS = ['cover-controls', 'concealed', 'hidden-manager', 'hidden-sort', 'consent', 'preview-duration', 'preview-session']
BACKUP_SCREENS = ['backup-layout-default', 'backup-layout-manual', 'backup-layout-end']
STUDIO_SCREENS = ['size-ultra', 'size-extra-compact', 'size-compact', 'size-small', 'size-standard',
                  'size-large', 'size-largest'] + ['mode-' + mode for mode in DISPLAY_MODES] + ['camera-icons', 'camera-retro']
WALKS = {
    'testWalkthroughCalculatorThemeEditingAndReturn': ('walk-calculator', [
        'walk-calculator-settings', 'walk-calculator-theme', 'walk-calculator-result',
        'walk-calculator-history', 'walk-calculator-scientific', 'walk-calculator-return',
        'walk-calculator-menu', 'walk-calculator-input', 'walk-calculator-sheet',
        'walk-calculator-camera-button', 'walk-calculator-camera']),
    'testMediaWalkthrough': ('walk-media', [
        'walk-library', 'walk-selection', 'walk-album-editor', 'walk-albums', 'walk-album-options', 'walk-album-grid',
        'walk-search-empty', 'walk-search-results', 'walk-viewer', 'walk-viewer-options', 'walk-info', 'walk-tags-edit',
        'walk-new-album', 'walk-utilities', 'walk-collapsed', 'walk-album-choices', 'walk-collections',
        'walk-album-list', 'walk-add-albums', 'walk-folder', 'walk-album-cover', 'walk-add-snaps']),
    'testReusableTagsWalkthrough': ('walk-tags', [
        'walk-tag-suggestions', 'walk-tag-moved', 'walk-tag-selection', 'walk-tag-bulk', 'walk-tag-options', 'walk-tag-remove', 'walk-tag-find']),
    'testCloudLockSettings': ('cloud-lock', ['cloud-settings', 'cloud-manager', 'cloud-locked']),
    'testBulkProtectionWalkthrough': ('walk-protection', ['walk-protect', 'walk-protected',
        'walk-photo-only', 'walk-both-locks', 'walk-cloud-only',
        'walk-delete-mixed', 'walk-delete-locked']),
    'testHiddenOrderWalkthrough': ('walk-hidden', [
        'walk-hidden-menu', 'walk-hidden-order', 'walk-hidden-restored']),
    'testDeletedOrderWalkthrough': ('walk-deleted', [
        'walk-deleted-menu', 'walk-deleted-order', 'walk-deleted-restored']),
    'testSettingsSearchAndReturnWalkthrough': ('walk-settings', [
        'walkthrough-settings', 'walkthrough-privacy', 'walkthrough-backups', 'walkthrough-about']),
}
DIRECTORY_SCREENS = ['folder', 'reminders', 'help', 'copies', 'access', 'replace', 'about',
                     'files-guide', 'key-guide', 'restore-guide', 'cloud-guide', 'code-guide', 'recovery-guide',
                     'privacy-guide', 'notices', 'indexing', 'camera-saves']
COMPONENTS = ['activity-' + mark + '-' + state
              for mark in ('division', 'folded', 'keys', 'equals', 'bars', 'split', 'classic')
              for state in ('empty', 'answer', 'long')] + ['activity-type-empty', 'activity-type-long'] + [
    'consent-' + kind + '-' + size for kind in ('photo', 'video') for size in ('standard', 'accessibility')]
WALK_METHODS = {f'{UI}/{UI}/{method}' for method in WALKS}
WALK_SCREENS = {state for _, names in WALKS.values() for state in names}

# One clean simulator per entrance. Never export a password form or the
# Welcome screen, including on a partially completed journey.
MULTI_BACKUPS = {
    'testMultipleBackupsCreateLibraryInOneSelection': ('multi-setup', ['multi-setup-library']),
    'testMultipleBackupsRetryThenReviewAndAdd': (
        'multi-import', ['multi-priority', 'multi-ready', 'multi-review', 'multi-library']),
    'testMultipleBackupsFromFilesCancelBeforeImport': ('multi-files', ['multi-files-review']),
}
MULTI_METHODS = {f'{UI}/{UI}/{method}' for method in MULTI_BACKUPS}
MULTI_SCREENS = {state for _, names in MULTI_BACKUPS.values() for state in names}


def privacy_cases():
    app = {
        APP + '/BackupPresentationTests/testCommittedChangeAtLockInvalidatesFilesCoverageWithoutRestoringPrivateUI',
        APP + '/BackupPresentationTests/testLockKeepsOperationOwnedUntilDrainThenAllowsNextOwner',
        APP + '/BackupPresentationTests/testExportCompletionCleansOnlyItsOwnedFolderOnce',
        APP + '/DeviceAccessTests/testReplacementRejectsWrongCodeAndDestinationInsideApp',
        APP + '/LibraryContentStoreTests/testAlbumEditorHidesTagsAndMembershipsForMixedAndHiddenSelections',
        APP + '/LibraryContentStoreTests/testAlbumEditorCanOrganizeTheEntireMixedSelectionWithoutUnhiding',
        APP + '/MemoryGridTests/testHiddenPreviewRejectsCachedPixelsTransitionAndStaleResults',
        APP + '/PhotosRestoreTests/testPhotoSubmissionRechecksSessionAndItemAfterMetadata',
        APP + '/PhotosRestoreTests/testPhotoSubmissionKeepsAnAlreadySubmittedSave',
        APP + '/PhotosRestoreTests/testPendingExportCleansOnlyUnclaimedFolders',
        APP + '/StudioAppearanceTests/testSettingsSearchFindsNestedDestinations',
    }
    ui = {UI + '/' + UI + '/' + name for name in (
        'testCalculatorEqualsDistinguishesEvaluationFromFreshSetup', 'testStudioSizeThemesAndRelaunch',
        'testStudioAccessibilityLayout', 'testHiddenPreviewConsentEndsAtLock')}
    require(app <= expected(APP) and ui <= expected(UI), 'Missing privacy checks')
    return app, ui


def capture_geometry(log):
    """Keep only approved XCTest window sizes, including the backup journeys."""
    approved = {*DIRECTORY_SCREENS, *FILTER_SCREENS, *LIBRARY_FILTERS, *HIDDEN_SCREENS, *WALK_SCREENS, *PALETTE,
                *DEVICE_SCREENS, *STUDIO_SCREENS, *BACKUP_ROUTE_SCREENS, *MULTI_SCREENS, 'resume-backup', *PASSWORD_SCREENS,
                *PHOTOS_RECOVERY_SCREENS, *PHOTO_COLD_SCREENS,
                'emergency', 'collections', 'search', 'scientific', 'scientific-wide',
                'delete', 'protected', 'permanent', 'lock', 'icons', 'studio-accessibility'}
    display = {}
    for state, width, height, scale in re.findall(r'QA_SCREEN ([a-z-]+) (\d{2,4}) (\d{2,4}) ([123])\b', log):
        if state in approved or 'review-' + state in SCREEN_NAMES:
            display[state] = [int(width), int(height), int(scale)]
    return display


def setup_cases(phase):
    remaining = expected(UI) - {REVIEW, REVIEW_WIDE, JOURNEY, PHOTO, PHOTO_PARTIAL, MOTION}
    if os.getenv('CALC84_SPLIT_QA') != '1':
        return remaining
    if os.getenv('CALC84_SINGLE_RUNTIME') == '1':
        # Setup and Appearance already exercise the same OS as the phone phase.
        # Route the keypad and large-text checks there once, with full captures.
        phone = {m for m in remaining if '/testCalculator' in m or m.endswith('/testStudioAccessibilityLayout')}
        if phase == 'devices':
            return phone
        remaining -= phone
    studio = {m for m in remaining if '/testStudio' in m}
    if phase == 'appearance':
        return studio
    if phase == 'files':
        return {UI + '/' + UI + '/' + BACKUP_ROUTE} | MULTI_METHODS
    if phase == 'journey':
        return PRIVACY
    if phase == 'multi':
        require(MULTI_METHODS <= remaining, 'Undiscovered multiple backup test')
        return MULTI_METHODS
    if phase == 'walkthrough':
        require(WALK_METHODS <= remaining, 'Undiscovered walkthrough test')
        return WALK_METHODS
    return remaining - studio - PRIVACY - {PALETTE_TEST} - WALK_METHODS - MULTI_METHODS


def photo_cases():
    selected = {m for m in expected(APP) if '/PhotoImportInterruptionTests/' in m}
    selected.add(APP + '/PhotosRestoreTests/testPhotosAlreadyStagedDoNotNeedAnotherTemporaryCopy')
    require(len(selected) >= 4 and selected <= expected(APP) and PHOTOS_UI <= expected(UI),
            'Missing Photos interruption tests')
    return selected


def media_cases():
    methods = {m for m in expected(APP) - {PROBE, SEED, PHOTO_STAGE, PHOTO_VERIFY}
               if '/NativeSelectionAccessibilityTests/' not in m}
    if os.getenv('CALC84_SINGLE_RUNTIME') == '1':
        # These run with the phone regressions on the same runtime.
        methods -= edit_cases()[0]
    return methods


# Each isolated group must report its own failure. A failed validator or
# attachment export must not hide the results of independent journeys.
GROUP_ERRORS = (SystemExit, ValueError, subprocess.CalledProcessError)


def failure_states(log):
    """Keep fixed route markers available before the next phase completes."""
    return re.findall(
        r'QA_(?:REIMPORT|PULL|SAVE|SETUP|NUMBERED|SORT|CAMERA) state=[01]{7}\b|'
        r'QA_FILE_ERROR kind=(?:1[0-6]|[0-9]) recover=(?:true|false)\b|'
        r'QA_FORM stage=(?:launch|acknowledge|confirm|code|keyboard|cloud|create)\b|'
        r'QA_TARGET line=\d{1,4} exists=(?:true|false) enabled=(?:true|false) hit=(?:true|false)\b',
        log)[-12:]


class Review:
    def __init__(self, phase):
        self.phase = phase
        self.device = '' if phase == 'compile' else (SIM / 'device-id.txt').read_text().strip()
        self.runtime = os.environ['CALC84_SIMULATOR_RUNTIME']
        self.path, self.product = SIM, 'Calc84'
        self.report = dict(phase=phase, sha=revision(), source=source_digest(), runtime=self.runtime,
                           passed=[], runs={}, captures={}, devices={}, locale='en_US',
                           defaultDevice=PHONE,
                           xcode=subprocess.check_output(['xcodebuild', '-version'], text=True).strip())

    @contextmanager
    def fresh(self, device_type='com.apple.CoreSimulator.SimDeviceType.' + PHONE.replace(' ', '-')):
        previous = self.device
        self.device = simctl('create', 'Calc84 Review', device_type, self.runtime)
        try:
            boot(self.device)
            # Let SpringBoard and XCTest services settle on a newly provisioned device.
            import time
            time.sleep(10)
            yield
        finally:
            simctl('shutdown', self.device, check=False)
            simctl('delete', self.device, check=False)
            self.device = previous

    def product_path(self, name):
        return self.path / 'DerivedData/Build/Products/Debug-iphonesimulator' / (name + '.app')

    def xcode(self, name, methods=None, motion=False):
        building = methods is None
        command = ['xcodebuild', 'build-for-testing' if building else 'test-without-building',
                   '-project', self.path / (self.product + 'Simulator.xcodeproj'), '-scheme', self.product,
                   '-destination', 'platform=iOS Simulator,id=' + self.device, '-derivedDataPath',
                   self.path / 'DerivedData', '-parallel-testing-enabled', 'NO',
                   'CODE_SIGN_IDENTITY=-', 'CODE_SIGNING_ALLOWED=YES']
        if self.phase == 'compile':
            require(building, 'Cross-compiled targets cannot run on this host')
            command[command.index('-destination') + 1] = 'generic/platform=iOS Simulator'
            command[-2:] = ['CODE_SIGNING_ALLOWED=NO', 'ARCHS=arm64', 'ONLY_ACTIVE_ARCH=NO']
        if not building:
            command.extend(['-testLanguage', 'en', '-testRegion', 'US'])
            require(methods, 'Empty test selection')
            result = self.path / (name + '.xcresult')
            command.extend(['-resultBundlePath', result])
            command.extend('-only-testing:' + m for m in sorted(methods))
        env = dict(os.environ)
        if name in ('palette-light', 'palette-dark'):
            env['TEST_RUNNER_CALC84_QA_APPEARANCE'] = name.removeprefix('palette-')
        if motion:
            env['TEST_RUNNER_CALC84_MOTION_QA'] = '1'
        if motion or name in ('photos-stage', 'photos-verify'):
            env['TEST_RUNNER_CALC84_REVIEW_DEVICE'] = self.device
        print('Running', name, flush=True)
        logfile = self.path / (name + '.log')
        with logfile.open('wb') as stream:
            process = subprocess.run(command, env=env, stdout=stream, stderr=subprocess.STDOUT)
        log = logfile.read_text(errors='replace')
        if display := capture_geometry(log):
            self.report.setdefault('display', {})[name] = display
        for state in re.findall(r'QA_POLICY line=[0-9]+ exists=(?:true|false) enabled=(?:true|false) matches=(?:true|false)', log):
            print(state, flush=True)
        for timing in re.findall(r'QA_ENTRY median_ms=[0-9]{1,6}\b', log):
            print(timing, flush=True)
        for marker in re.findall(r'QA_COLD (?:authorized|unlocked|seed|queued|checking)\b', log):
            print(marker, flush=True)
        for rotation in re.findall(r'QA_ROTATION \d{2,4}x\d{2,4} layout=(?:true|false) equals=(?:true|false)', log):
            self.report.setdefault('rotation', {}).setdefault(name, []).append(rotation)
            print(rotation, flush=True)
        for raster in re.findall(r'QA_RASTER \d{2,5}x\d{2,5} orientation=\d window=\d{2,4}x\d{2,4}', log):
            self.report.setdefault('raster', {}).setdefault(name, []).append(raster)
            print(raster, flush=True)
        for sheet in re.findall(r'QA_HISTORY \d{2,4}x\d{2,4} top=\d{1,4}', log):
            self.report.setdefault('history', {})[name] = sheet
            print(sheet, flush=True)
        for heights in re.findall(r'QA_STUDIO_TEXT Ultra=[0-9.]{1,9} Largest=[0-9.]{1,9}', log):
            self.report.setdefault('headingHeights', {})[name] = heights
            print(heights, flush=True)
        for slide in re.findall(r'QA_SLIDE left=\d{1,4} right=\d{1,4} from=\d{1,4} to=\d{1,4}', log):
            print(slide, flush=True)
        for stop in re.findall(r'QA_SIZE expected=(?:-1|[0-6]) actual=(?:-1|[0-6])\b', log):
            print(stop, flush=True)
        if motion:
            for control in ('Accessibility', 'Display & Text Size', 'Reduce Transparency'):
                if 'QA_ACCESS ready ' + control in log:
                    print('Reached Settings control', control, flush=True)
        if motion and 'QA_OPAQUE_' in log:
            self.report['reduceTransparency'] = ('enabled' if 'QA_OPAQUE_ACTIVE' in log else
                                                 'disabled' if 'QA_OPAQUE_INACTIVE' in log else 'unverified')
        for measure in re.findall(r'QA_FILES line=\d{1,4} selected=(?:true|false) confirmations=[012] alert=(?:true|false)|'
                                  r'QA_FILE_RETURN state=[01]{9}\b|'
                                  r'QA_FILE_GROUP line=\d{1,4} step=[12] observed=(?:-1|[0-9]) state=[01]{6}\b|'
                                  r'QA_ALBUM field=(?:true|false) hasText=(?:true|false) placeholder=(?:true|false)|'
                                  r'QA_CARD line=\d{1,4} cards=\d{1,4} buttons=\d{1,4} exact=\d{1,4} prefix=\d{1,4} placeholder=(?:true|false) expanded=(?:true|false)|'
                                  r'QA_ORDER firstY=-?\d{1,4} secondY=-?\d{1,4}|'
                                  r'QA_PROTECT line=\d{1,4} kind=(?:preview|photo|cloud) row=[01]{4} child=[01]{4}|'
                                  r'QA_DETAILS bar=\d{1,4} row=-?\d{1,4} ready=(?:true|false)|'
                                  r'QA_TAB line=\d{1,4} arrived=(?:true|false) library=(?:true|false) collections=(?:true|false) search=(?:true|false)|'
                                  r'QA_EXPORT verified=(?:true|false) check=(?:true|false) cancelled=(?:true|false) locked=(?:true|false)|'
                                  r'QA_BOUNDS line=\d{1,4} x=-?\d{1,4} y=-?\d{1,4} w=\d{1,4} h=\d{1,4}|'
                                  r'QA_FILTER selected=(?:true|false) all=(?:true|false) photos=(?:true|false) reset=(?:true|false)', log):
            print(measure, flush=True)
        for marker in ('QA_EXPORT_NO_CALLBACK', 'QA_RETURN_LOCKED', 'QA_RETURN_REVIEW', 'QA_PICKER_LOCKED',
                       'QA_PICKER_NO_TILE', 'QA_PICKER_NOT_PRESENTED', 'QA_PICKER_REAUTH',
                       'QA_PICKER_GRID_GONE', 'QA_PICKER_CONFIRMATION_GONE', 'QA_PICKER_CONFIRMATION_DISABLED',
                       'QA_PICKER_TILE_CHANGED', 'QA_PICKER_RETRY_UNCHANGED', 'QA_PICKER_NO_SELECTION'):
            if marker in log:
                print(marker, flush=True)
        if process.returncode:
            # The paired job can run for hours after this phase. Preserve only
            # approved markers and source locations, never the raw XCTest message.
            states = failure_states(log)
            if states:
                self.report.setdefault('failureStates', {})[name] = states
                for state in states:
                    print(state, flush=True)
            locations = diagnostics(log)
            known = {p.name for folder in ('Sources', 'Tests') for p in (ROOT / folder).rglob('*.swift')}
            codes = [entry for entry in locations if entry.split(':')[0] in known]
            if codes:
                self.report.setdefault('failureLocations', {})[name] = codes
            if methods:
                # Keep the first failure, including independent neighbors that
                # completed. These never contribute to the passing phase gate.
                observed = passed_cases(log)
                self.report.setdefault('partialMethods', {})[name] = sorted(
                    method for method in methods if method.split('/', 1)[1] in observed)
            if not building and result.is_dir():
                self.preserve_partial(name, result)
            if name in ('calculator', 'palette-light', 'palette-dark'):
                for issue in ('Multiple matching elements', 'No matches found', 'not hittable',
                              'Failed to synthesize event', 'matching elements found', 'Failed to find'):
                    if issue.lower() in log.lower():
                        print('Calculator input issue', issue, flush=True)
                for marker in ('Test runner exited', 'Failed to establish communication', 'testmanagerd',
                               'Test runner never began', 'Timed out waiting for', 'Failed to start',
                               'Lost connection to the application', 'Failed to launch', 'Unable to boot'):
                    if marker.lower() in log.lower():
                        print('Calculator simulator issue', marker, flush=True)
                # Only test labels from the locked calculator. No user content, values or dumps.
                for label in ('Calculator mode', 'Scientific Calculator', 'Basic Calculator',
                              'Edit Expression', 'Delete at caret', 'History', 'Copy Result',
                              'DEG', 'sin', 'Equals', 'Done', 'Add'):
                    if 'Missing button: ' + label in log:
                        print('Missing calculator control', label, flush=True)
            if building:
                for msg in re.findall(r'([\w.-]+\.swift:\d+:\d+: error: [^\n]{1,200})', log)[:20]:
                    print(msg, flush=True)
            raise SystemExit('Xcode failed during ' + name)
        if building:
            app = self.product_path(self.product)
            require(plistlib.loads((app / 'Info.plist').read_bytes())['CFBundleIdentifier'] == BUNDLE,
                    'Simulator app identifier mismatch')
            if self.product == 'Calc84':
                extension = app / 'PlugIns/CalculatorActivity.appex'
                widget = plistlib.loads((extension / 'Info.plist').read_bytes())
                require(widget['CFBundleIdentifier'] == BUNDLE + '.activity' and
                        widget['NSExtension']['NSExtensionPointIdentifier'] == 'com.apple.widgetkit-extension'
                        and (extension / widget['CFBundleExecutable']).is_file(), 'Missing activity extension')
                marks = list((ROOT / 'Activity/Marks').glob('*.png'))
                require(len(marks) == 7, 'Expected all seven activity marks')
                for mark in marks:
                    require((extension / mark.name).is_file(), 'Missing activity artwork')
                for bundle in (app, extension):
                    require((bundle / 'Assets.car').is_file(), 'Missing camera icon catalog')
                    generated = bundle / 'Metadata.appintents'
                    for name in ('extract.actionsdata', 'version.json'):
                        file = generated / name
                        require(file.is_file() and file.stat().st_size > 0, 'Missing generated App Intents metadata')
                        print('Generated intent resource', bundle.suffix, name, file.stat().st_size, flush=True)
                    # Keep only booleans in public logs. The device package
                    # inspector checks the release products again independently.
                    actions = (generated / 'extract.actionsdata').read_bytes()
                    version = json.loads((generated / 'version.json').read_bytes())
                    print('Intent metadata', bundle.suffix, 'camera', b'OpenCameraIntent' in actions,
                          'configuration', b'CameraWidgetSettings' in actions,
                          'version', isinstance(version, dict) and bool(version), flush=True)
                self.report['activityExtension'] = True
            if self.phase == 'compile':
                print('Unsigned arm64 simulator app, widget and test bundles compiled. No simulator executed.')
            else:
                subprocess.run(['codesign', '--verify', app], check=True)
            return
        summary = json.loads(subprocess.check_output(
            ['xcrun', 'xcresulttool', 'get', 'test-results', 'summary', '--path', result]))
        check_summary(summary, methods)
        verify_methods(log, methods)
        if name in ('icon-switch', 'testStudioIconSelectionAndRelaunch'):
            app = self.product_path(self.product)
            keys = plistlib.loads((app / 'Info.plist').read_bytes())['CFBundleIcons']
            from home_icons import ALTERNATES
            require(set(keys['CFBundleAlternateIcons']) == set(ALTERNATES) and (app / 'Assets.car').is_file(),
                    'Invalid installed Home Screen icon catalog')
            evidence = log
            if 'CALC84_ICON' not in evidence:
                folder = self.path / 'icon-outcome'
                subprocess.run(['xcrun', 'xcresulttool', 'export', 'attachments', '--path', result,
                                '--output-path', folder], stdout=subprocess.DEVNULL, check=True)
                evidence = (folder / 'manifest.json').read_text()
            if 'CALC84_ICONS_SWITCHED_AND_RESTORED' in evidence:
                self.report['iconResult'] = 'switched and restored'
                print('Verified all alternate icons and primary after relaunch on', self.runtime, flush=True)
            elif 'CALC84_ICON_SYSTEM_RESET_PREFERENCE_RETAINED' in evidence:
                self.report['iconResult'] = 'simulator reset Home Screen, in-app selection retained'
                print('::warning::Simulator reset the Home Screen after relaunch. Confirmed the preference, warning and return to Division.', flush=True)
            elif 'CALC84_ICON_IN_APP_ONLY_RESTORED' in evidence:
                self.report['iconResult'] = 'in-app selection restored, Home Screen unsupported'
                print('::warning::Home Screen changes unavailable. Verified in-app icon changes and restore on', self.runtime, flush=True)
            else:
                require('CALC84_ICON_DECLINED_LOCAL_VERIFIED' in evidence, 'Missing verified icon outcome')
                self.report['iconResult'] = 'Home Screen change declined, cancel and in-app selection verified'
                print('::warning::UIKit declined a Home Screen change. Confirmed cancel, local artwork, relaunch and restore.', flush=True)
        self.report['runs'][name] = len(methods)
        self.report['passed'].extend(sorted(methods))
        print(name, 'passed', len(methods), flush=True)
        return result

    def preserve_partial(self, name, result):
        # Keep only explicitly named, guarded synthetic captures completed before
        # a subsequent failure. Never classify an incomplete group as a pass.
        approved = set()
        if re.fullmatch(r'[AB]-(light|dark)(-reboot)?', name):
            approved = SCREEN_NAMES | {'review-scientific', 'review-scientific-wide'}
        elif name == 'testStudioSizeThemesAndRelaunch':
            approved = {'review-' + state for state in STUDIO_SCREENS}
        elif name in ('testStudioAccessibilityLayout', 'phone-studio'):
            approved = {'review-studio-accessibility'}
        elif name == 'testStudioIconSelectionAndRelaunch':
            approved = {'review-icons'}
        elif name == 'motion':
            approved = {'review-collections', 'review-search'}
        elif name == 'components':
            approved = {'review-' + state for state in COMPONENTS + BACKUP_SCREENS}
        elif name in ('review-layout', 'independent'):
            approved = {'review-' + state for state in BACKUP_SCREENS}
        elif name == 'testSettingsAndRecoveryMenusReturnWithoutChangingTheLibrary':
            approved = {'review-' + state for state in DIRECTORY_SCREENS}
        elif name == 'gallery':
            approved = {'review-' + state for state in GALLERY_SCREENS}
        elif name == 'testLibraryFiltersAndViewer':
            approved = {'review-' + state for state in LIBRARY_FILTERS}
        elif name == 'testReviewScreenshots':
            approved = SCREEN_NAMES
        elif name in WALKS:
            approved = {'review-' + state for state in WALKS[name][1]}
        elif name == 'rotation':
            approved = {'review-' + state for state in ROTATION_SCREENS}
        elif name in ('phone', 'compact', 'large', 'tablet'):
            approved = {'review-' + state for state in DEVICE_SCREENS}
        elif name == 'testDoubleEqualsBlocksAcrossLaunchAndNeverAuthenticates':
            approved = {'review-emergency'}
        elif name == 'testHiddenPreviewConsentEndsAtLock':
            approved = {'review-' + state for state in HIDDEN_SCREENS}
        elif name == 'testManualBackupAcrossBackground':
            approved = {'review-resume-backup'}
        elif name == PHOTOS_RECOVERY:
            approved = {'review-' + state for state in PHOTOS_RECOVERY_SCREENS}
        elif name == 'photos-partial':
            approved = {'review-' + state for state in PHOTO_COLD_SCREENS}
        elif name == PASSWORD_ROUTE:
            approved = {'review-' + state for state in PASSWORD_SCREENS}
        elif name == BACKUP_ROUTE:
            approved = {'review-' + state for state in BACKUP_ROUTE_SCREENS}
        elif name in MULTI_BACKUPS:
            approved = {'review-' + state for state in MULTI_BACKUPS[name][1]}
        elif name == 'journey':
            approved = {'review-delete', 'review-protected', 'review-permanent', 'review-lock'} | {'review-' + s for s in FILTER_SCREENS}
        elif re.fullmatch(r'palette-(light|dark)', name):
            approved = {'review-' + state for state in PALETTE}
        if not approved:
            return
        folder = self.path / (name + '-partial')
        group = 'partial-' + name
        try:
            subprocess.run(['xcrun', 'xcresulttool', 'export', 'attachments', '--path', result,
                            '--output-path', folder], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
            hashes = export_screens(folder, OUT / 'screens' / group, approved,
                                    display=None if name in ('components', 'review-layout', 'independent', 'gallery')
                                    else self.report.get('display', {}).get(name, {}))
        except (ValueError, OSError, subprocess.CalledProcessError):
            shutil.rmtree(OUT / 'screens' / group, ignore_errors=True)
            return
        self.report.setdefault('partialScreens', {})[group] = hashes
        print('Incomplete group', name, len(hashes), 'approved captures before failure')

    def record_extra(self, name, result, allow):
        folder = self.path / (name + '-raw')
        subprocess.run(['xcrun', 'xcresulttool', 'export', 'attachments', '--path', result,
                        '--output-path', folder], stdout=subprocess.DEVNULL, check=True)
        approved = {'review-' + key for key in allow}
        # Native layout tests draw only their own test window or a SwiftUI component.
        # The widget components are not system Lock Screen or Island screenshots.
        display = None if name in ('backup-layout', 'components', 'gallery') else self.report.get('display', {}).get(result.stem, {})
        hashes = export_screens(folder, OUT / 'screens' / name, approved, display=display)
        require(set(hashes) == approved, 'Missing review pictures for ' + name)
        self.report.setdefault('extraScreens', {})[name] = hashes
        print('Recorded', name, len(hashes), 'synthetic PNGs', flush=True)

    def capture(self, variant, modes=('light', 'dark')):
        for mode in modes:
            name = variant + '-' + mode
            try:
                with self.fresh():
                    set_simulator_appearance(self.device, mode)
                    simctl('addmedia', self.device, ROOT / 'Icons/Classic.png')
                    methods = {REVIEW, REVIEW_WIDE}
                    # Run each method once. XCTest can still reach Details when
                    # its independent rotation test fails, and vice versa.
                    result = self.xcode(name, methods)
                folder = self.path / (name + '-raw')
                subprocess.run(['xcrun', 'xcresulttool', 'export', 'attachments', '--path', result,
                                '--output-path', folder], stdout=subprocess.DEVNULL, check=True)
                hashes = export_screens(folder, OUT / 'screens' / name,
                                        display=self.report.get('display', {}).get(name, {}))
                require(set(hashes) == SCREEN_NAMES, 'Missing review screens ' +
                        ', '.join(sorted(SCREEN_NAMES - set(hashes))))
                self.report['captures'][name] = hashes
                self.record_extra('calculator-' + name, result, ['scientific', 'scientific-wide'])
                print('Recorded', name, len(hashes), 'approved PNGs', flush=True)
            except GROUP_ERRORS:
                self.report.setdefault('failedDesigns', []).append(name)
                print('Failed independent design check', name, flush=True)

    def designs(self):
        self.capture('A')
        subprocess.run([sys.executable, 'Scripts/prepare_simulator.py', '--variant', 'B', '--build-only'],
                       check=True)
        self.path = ROOT / '.build/simulator-B'
        self.xcode('build-B')
        self.capture('B')
        require(not self.report.get('failedDesigns'), 'Incomplete design comparisons')

    def palettes(self):
        failed = []
        for mode in ('light', 'dark'):
            with self.fresh():
                set_simulator_appearance(self.device, mode)
                name = 'palette-' + mode
                try:
                    result = self.xcode(name, {PALETTE_TEST})
                    self.record_extra(name, result, PALETTE)
                except GROUP_ERRORS:
                    failed.append(name)
        require(not failed, 'Failed palette checks ' + ', '.join(failed))

    def multi(self):
        """Only the three independent multi-backup routes and their public evidence."""
        require(os.getenv('CALC84_SPLIT_QA') == '1', 'Multiple backups requires isolated simulator checks')
        failed = self.independent_ui(MULTI_METHODS)
        require(not failed, 'Failed multiple backup checks ' + ', '.join(failed))
        validate_candidate_phase(self.report, self.phase)
        verify_screens(OUT / 'screens', self.report)

    def files(self):
        require(os.getenv('CALC84_SPLIT_QA') == '1', 'Files requires isolated simulator checks')
        self.journey()
        methods = {JOURNEY} | setup_cases('files')
        require(set(self.report['passed']) == methods and self.report.get('installed'),
                'Missing Files checks or installed identity')
        validate_candidate_phase(self.report, 'files')
        verify_screens(OUT / 'screens', self.report)

    def journey(self):
        simctl('launch', self.device, 'com.apple.DocumentsApp')
        simctl('addmedia', self.device, ROOT / 'Icons/Classic.png')
        simctl('install', self.device, self.product_path('FilesSampleExporter'))
        failed = []
        try:
            result = self.xcode('journey', {JOURNEY})
            self.record_extra('journey-filters', result, FILTER_SCREENS)
            self.record_extra('safeguards', result, ['delete', 'protected', 'permanent', 'lock'])
            directory = Path(simctl('get_app_container', self.device, BUNDLE, 'app'))
            info = plistlib.loads((directory / 'Info.plist').read_bytes())
            require(directory.name == 'Calc84.app' and info['CFBundleIdentifier'] == BUNDLE
                    and info['CFBundleExecutable'] == 'Calc84' and (directory / 'AppIcon.png').is_file(),
                    'Installed candidate identity or icon differs')
            self.report['installed'] = dict(name=info['CFBundleDisplayName'], build=info['CFBundleVersion'])
        except GROUP_ERRORS:
            failed.append('journey')
        simctl('shutdown', self.device)
        if os.getenv('CALC84_SPLIT_QA') == '1':
            failed.extend(self.independent_ui(setup_cases(self.phase)))
        require(not failed, 'Failed library journeys ' + ', '.join(failed))

    def appearance(self):
        failed = self.independent_ui(setup_cases(self.phase))
        self.palettes()
        require(not failed, 'Failed appearance journeys ' + ', '.join(failed))

    def independent_ui(self, remaining):
        # Calculator methods launch a new locked process per test. They don't set up a
        # library. Reserve a separate device for each destructive or setup journey.
        keypad = {method for method in remaining if method.rsplit('/', 1)[1].startswith('testCalculator')}
        failed = []

        @contextmanager
        def independent(label):
            # Never mask a failure. Finish unrelated journeys on their own clean
            # simulators so the report identifies all of the work still needed.
            try:
                with self.fresh():
                    yield
            except GROUP_ERRORS:
                failed.append(label)
                print('Failed independent UI check', label, flush=True)

        if keypad:
            with independent('calculator'):
                self.xcode('calculator', keypad)
        # Front-load the file and keyboard regressions. The main journey has
        # already run on its own phone before the independent consent check.
        priority = {
            'gallery': ('testReusableTagsWalkthrough', 'testMediaWalkthrough'),
            'setup': (PASSWORD_ROUTE, 'testSetupKeyboardAndValidationAtLargeText', 'testSetupKeyboardAndValidation'),
            'journey': ('testHiddenPreviewConsentEndsAtLock',),
        }.get(getattr(self, 'phase', None), ())

        def order(method):
            short = method.rsplit('/', 1)[1]
            rank = priority.index(short) if short in priority else len(priority)
            return rank, '/testStudio' not in method, method

        for method in sorted(remaining - keypad, key=order):
            with independent(method.rsplit('/', 1)[1]):
                short = method.rsplit('/', 1)[1]
                if (short not in WALKS and short not in MULTI_BACKUPS) or short in (
                    'testMediaWalkthrough', 'testBulkProtectionWalkthrough', 'testCloudLockSettings',
                    'testHiddenOrderWalkthrough', 'testDeletedOrderWalkthrough', 'testReusableTagsWalkthrough'
                ):
                    simctl('addmedia', self.device, ROOT / 'Icons/Classic.png')
                if short == BACKUP_ROUTE or short in MULTI_BACKUPS:
                    simctl('launch', self.device, 'com.apple.DocumentsApp')
                    simctl('install', self.device, self.product_path('FilesSampleExporter'))
                if short in ('testManualBackupAcrossBackground', PASSWORD_ROUTE):
                    # Initialize the local Files provider before testing its export picker,
                    # matching the setup of the full import/export journey.
                    simctl('launch', self.device, 'com.apple.DocumentsApp')
                    time.sleep(5)
                result = self.xcode(method.rsplit('/', 1)[1], {method})
                if short == PASSWORD_ROUTE:
                    self.record_extra('file-password', result, PASSWORD_SCREENS)
                if short == 'testManualBackupAcrossBackground':
                    self.record_extra('backup-resume', result, ['resume-backup'])
                if short == PHOTOS_RECOVERY:
                    self.record_extra('photos-recovery', result, PHOTOS_RECOVERY_SCREENS)
                if short == BACKUP_ROUTE:
                    self.record_extra('backup-route', result, BACKUP_ROUTE_SCREENS)
                if short in MULTI_BACKUPS:
                    group, states = MULTI_BACKUPS[short]
                    self.record_extra(group, result, states)
                if short == 'testLibraryFiltersAndViewer':
                    self.record_extra('filters', result, LIBRARY_FILTERS)
                if method == REVIEW:
                    self.record_extra('library', result, [key.removeprefix('review-') for key in SCREEN_NAMES])
                if short in WALKS:
                    group, states = WALKS[short]
                    self.record_extra(group, result, states)
                if method.endswith('/testDoubleEqualsBlocksAcrossLaunchAndNeverAuthenticates'):
                    self.record_extra('block', result, ['emergency'])
                if method.endswith('/testHiddenPreviewConsentEndsAtLock'):
                    self.record_extra('hidden', result, HIDDEN_SCREENS)
                if method.endswith('/testCompactPalettesAndSizing'):
                    self.record_extra('palette', result, PALETTE)
                if method.endswith('/testStudioIconSelectionAndRelaunch'):
                    self.record_extra('icons', result, ['icons'])
                if method.endswith('/testStudioSizeThemesAndRelaunch'):
                    self.record_extra('studio', result, STUDIO_SCREENS)
                if method.endswith('/testStudioAccessibilityLayout'):
                    self.record_extra('studio-default-phone', result, ['studio-accessibility'])
                if method.endswith('/testSettingsAndRecoveryMenusReturnWithoutChangingTheLibrary'):
                    self.record_extra('settings', result, DIRECTORY_SCREENS)
        return failed

    def setup(self):
        methods = setup_cases(self.phase)
        keypad = setup_cases('devices') if os.getenv('CALC84_SINGLE_RUNTIME') == '1' else methods
        require(methods and any('/testCalculator' in m for m in keypad), 'Missing setup or calculator journeys')
        failed = self.independent_ui(methods)
        self.navigation()
        require(not failed, 'Failed UI checks ' + ', '.join(failed))

    def navigation(self):
        boot(self.device)
        simctl('spawn', self.device, 'defaults', 'write', 'com.apple.Accessibility',
               'ReduceMotionEnabled', '-bool', 'true')
        simctl('shutdown', self.device)
        boot(self.device)
        require(simctl('spawn', self.device, 'defaults', 'read', 'com.apple.Accessibility',
                       'ReduceMotionEnabled') == '1', 'Motion preference was not retained')
        accessibility = {m for m in expected(APP) if '/NativeSelectionAccessibilityTests/' in m}
        require(accessibility, 'Missing UIKit motion check')
        # Configure the real simulator switch in the UI journey, then verify
        # both effective flags inside the app host in a fresh process.
        result = self.xcode('motion', {MOTION}, motion=True)
        self.xcode('motion-flags', accessibility, motion=True)
        require(self.report.get('reduceTransparency') == 'enabled', 'Missing UIKit transparency evidence')
        folder = self.path / 'navigation-raw'
        subprocess.run(['xcrun', 'xcresulttool', 'export', 'attachments', '--path', result,
                        '--output-path', folder], stdout=subprocess.DEVNULL, check=True)
        hashes = export_screens(folder, OUT / 'screens/navigation', {'review-collections', 'review-search'},
                                display=self.report.get('display', {}).get('motion', {}))
        require('review-collections' in hashes, 'Missing Collections review')
        self.report.setdefault('extraScreens', {})['navigation'] = hashes

    def cold_photos(self):
        require(PHOTO_COLD <= expected(APP) | expected(UI), 'Missing cold launch tests')
        self.xcode('photos-stage', {PHOTO_STAGE})
        result = self.xcode('photos-partial', {PHOTO_PARTIAL})
        self.record_extra('photos-partial', result, PHOTO_COLD_SCREENS)
        self.xcode('photos-verify', {PHOTO_VERIFY})

    def photos(self):
        """Exercise a granted library and independent fresh permission prompts."""
        failed = []
        try:
            simctl('addmedia', self.device, ROOT / 'Icons/Classic.png')
            self.xcode('photo-access', {PHOTO})
            try:
                self.cold_photos()
            except GROUP_ERRORS:
                failed.append('photos-partial')
            self.xcode('photo-interruption', photo_cases())
        except GROUP_ERRORS:
            failed.append('photo-interruption')
        simctl('shutdown', self.device)
        failed.extend(self.independent_ui(PHOTOS_UI))
        require(not failed, 'Failed Photos checks ' + ', '.join(failed))
        validate_candidate_phase(self.report, self.phase)
        verify_screens(OUT / 'screens', self.report)

    def media(self):
        simctl('addmedia', self.device, ROOT / 'Icons/Classic.png')
        try:
            self.xcode('photo-access', {PHOTO})
        except GROUP_ERRORS:
            # Keep the original error. Exercise independent privacy and rendering
            # paths even if Photos did not authorize this disposable simulator.
            independent = {m for m in expected(APP) if any(suite in m for suite in (
                '/MemoryGridTests/', '/ActivityPrivacyTests/', '/BackupUpdateGuidanceTests/',
                '/BackupReviewLayoutTests/', '/CalculatorCopyTests/', '/UtilityOrderEditorTests/',
                '/LibraryContentStoreTests/'))}
            try:
                result = self.xcode('independent', independent)
                self.record_extra('backup-layout', result, BACKUP_SCREENS)
            except GROUP_ERRORS:
                print('Independent tests failed after Photos access failure.', flush=True)
            # This gallery builds its own vault from bundled synthetic photos.
            if os.getenv('CALC84_SINGLE_RUNTIME') == '1':
                gallery = {m for m in media_cases() if '/LibraryGalleryTests/' in m}
                try:
                    result = self.xcode('gallery', gallery)
                    self.record_extra('gallery', result, GALLERY_SCREENS)
                except GROUP_ERRORS:
                    print('Gallery failed after Photos access failure.', flush=True)
            raise
        methods = media_cases()
        component_error = False
        try:
            self.cold_photos()
        except GROUP_ERRORS:
            component_error = True
            print('Photos cold launch failed. Continuing independent media and recovery checks.', flush=True)
        require(HEAVY in methods, 'Missing high-bitrate fixture test')
        if shutil.disk_usage(ROOT).free > 28 * 1024**3:
            subprocess.run(['bash', 'Scripts/review_media.sh', self.device], check=True)
            self.report['highBitrate'] = 'available'
        else:
            methods.remove(HEAVY)
            self.report['highBitrate'] = 'unavailable: requires 28 GiB free'
            print('::warning::4 GiB media case unavailable, requires 28 GiB free.', flush=True)
        components = {m for m in methods if '/WidgetComponentTests/' in m or '/ConsentLayoutTests/' in m}
        require(len(components) == 2, 'Missing production component layout tests')
        try:
            components_result = self.xcode('components', components)
            self.record_extra('components', components_result, COMPONENTS)
            validate_components(self.report)
        except GROUP_ERRORS:
            component_error = True
            print('Component review failed. Continuing independent media and recovery checks.', flush=True)
        methods -= components
        review_layout = {m for m in methods if '/BackupReviewLayoutTests/' in m}
        try:
            layout = self.xcode('review-layout', review_layout)
            self.record_extra('backup-layout', layout, BACKUP_SCREENS)
        except GROUP_ERRORS:
            component_error = True
            print('Backup layout failed. Continuing independent media and recovery checks.', flush=True)
        gallery = set()
        if os.getenv('CALC84_SINGLE_RUNTIME') == '1':
            gallery = {m for m in methods if '/LibraryGalleryTests/' in m}
        if gallery:
            try:
                result = self.xcode('gallery', gallery)
                self.record_extra('gallery', result, GALLERY_SCREENS)
            except GROUP_ERRORS:
                component_error = True
                print('Gallery review failed. Continuing independent media and recovery checks.', flush=True)
        self.xcode('integration', methods - review_layout - gallery)
        subprocess.run([sys.executable, 'Scripts/cloud_probe.py', 'loopback'], check=True)
        self.report['loopback'] = True
        self.report['passed'].append(PROBE)
        require(not component_error, 'Media or component review failed')

    def activity(self):
        tests = {m for m in expected(APP) if any('/' + suite + '/' in m for suite in
                 ('ActivityPrivacyTests', 'WidgetComponentTests', 'ConsentLayoutTests', 'BackupReviewLayoutTests'))}
        require(len(tests) == 5, 'Missing activity, backup or consent coverage')
        result = self.xcode('components', tests)
        self.record_extra('components', result, COMPONENTS)
        self.record_extra('backup-layout', result, BACKUP_SCREENS)
        validate_components(self.report)
        verify_screens(OUT / 'screens', self.report)

    def privacy(self):
        app, ui = privacy_cases()
        failed = []
        try:
            self.activity()
        except GROUP_ERRORS:
            failed.append('components')
        try:
            self.xcode('privacy', app)
        except GROUP_ERRORS:
            failed.append('privacy')
        simctl('shutdown', self.device)
        failed.extend(self.independent_ui(ui))
        require(not failed, 'Failed privacy checks ' + ', '.join(failed))
        verify_screens(OUT / 'screens', self.report)

    def combined(self):
        self.gallery(include_menu=True)

    def gallery(self, *, include_menu=False):
        app = {APP + '/LibraryGalleryTests/testLibraryGallery'}
        ui = {REVIEW, UI + '/' + UI + '/testLibraryFiltersAndViewer',
              UI + '/' + UI + '/testHiddenPreviewConsentEndsAtLock'}
        if self.phase == 'gallery':
            for suite in ('MemoryGridTests', 'CameraDeliveryTests', 'QuickCameraTests',
                          'CollectionUtilityTests', 'LibraryContentStoreTests'):
                cases = {case for case in expected(APP) if f'/{suite}/' in case}
                require(cases, 'Missing ' + suite)
                app.update(cases)
            ui.update(UI + '/' + UI + '/' + method for method in ('testMediaWalkthrough', 'testReusableTagsWalkthrough'))
        if include_menu:
            ui.update(UI + '/' + UI + '/' + name for name in (
                'testCalculatorBasicAndScientificKeySizes',
                'testCalculatorShortTapEvaluatesWhileHoldPreservesAnOrdinaryExpression',
                'testWalkthroughCalculatorThemeEditingAndReturn'))
        require(app <= expected(APP) and ui <= expected(UI), 'Missing gallery cases')
        failed = []
        try:
            result = self.xcode('gallery', app)
            self.record_extra('gallery', result, GALLERY_SCREENS)
        except GROUP_ERRORS:
            failed.append('gallery')
        simctl('shutdown', self.device)
        failed.extend(self.independent_ui(ui))
        require(not failed and set(self.report['passed']) == app | ui, 'Gallery checks failed ' + ', '.join(failed))
        verify_screens(OUT / 'screens', self.report)

    def check_essentials(self, suites, journeys):
        app = {m for m in expected(APP) if any('/' + suite + '/' in m for suite in suites)}
        ui = {UI + '/' + UI + '/' + name for name in journeys}
        require(all(any('/' + suite + '/' in m for m in app) for suite in suites)
                and ui <= expected(UI), 'Missing essentials tests')
        failed = []
        try:
            self.xcode(self.phase + '-app', app)
        except GROUP_ERRORS:
            failed.append(self.phase + '-app')
        simctl('shutdown', self.device)
        failed.extend(self.independent_ui(ui))
        require(not failed and set(self.report['passed']) == app | ui, 'Failed checks ' + ', '.join(failed))
        verify_screens(OUT / 'screens', self.report)

    def lockalbums(self):
        # Reuse a single build. Each private UI journey still gets a fresh phone.
        self.check_essentials(('StudioAppearanceTests', 'LibraryContentStoreTests'),
                              ('testCloudLockSettings', 'testSettingsSearchAndReturnWalkthrough',
                               'testMediaWalkthrough'))

    def cloudmanager(self):
        self.check_essentials(('StudioAppearanceTests',),
                              ('testCloudLockSettings', 'testSettingsSearchAndReturnWalkthrough'))

    def locksettings(self):
        # Capture the gallery on the larger type setting and verify the Help
        # aliases before walking a real file through export, check and import.
        app = {APP + '/LibraryGalleryTests/testLibraryGallery',
               APP + '/StudioAppearanceTests/testSettingsSearchFindsNestedDestinations',
               APP + '/PasswordBackupModelTests/testPasswordFileChecksOnlyWithItsPasswordAndRecordsItsExactDigest'}
        ui = {UI + '/' + UI + '/' + PASSWORD_ROUTE}
        require(app <= expected(APP) and ui <= expected(UI), 'Missing file protection or layout checks')
        failed = []
        try:
            result = self.xcode('gallery', app)
            self.record_extra('gallery', result, GALLERY_SCREENS)
        except GROUP_ERRORS:
            failed.append('gallery')
        simctl('shutdown', self.device)
        failed.extend(self.independent_ui(ui))
        require(not failed and set(self.report['passed']) == app | ui, 'Failed checks ' + ', '.join(failed))
        verify_screens(OUT / 'screens', self.report)

    def imports(self):
        self.check_essentials(('PasswordBackupModelTests', 'BackupUpdateGuidanceTests'),
                              (PASSWORD_ROUTE, 'testManualBackupAcrossBackground', 'testMediaWalkthrough'))

    def filecheck(self):
        self.check_essentials(('PasswordBackupModelTests', 'BackupUpdateGuidanceTests', 'BackupSelectionTests'),
                              (PASSWORD_ROUTE, 'testManualBackupAcrossBackground'))

    def filepass(self):
        self.check_essentials(('PasswordBackupModelTests', 'BackupUpdateGuidanceTests'),
                              (PASSWORD_ROUTE, 'testManualBackupAcrossBackground', BACKUP_ROUTE))

    def essentials(self):
        self.check_essentials(('StudioAppearanceTests', 'DeviceAccessTests', 'LibraryContentStoreTests'),
                              ('testDoubleEqualsBlocksAcrossLaunchAndNeverAuthenticates', 'testReviewScreenshots'))

    def coverage(self):
        app = {m for m in expected(APP) if '/CloudConsentTests/' in m or
               m.endswith('/LibraryContentStoreTests/testDetailsBackupSummaryUsesOnlyVerifiedCopiesOfThisOriginal')}
        ui = {UI + '/' + UI + '/testCloudLockKeepsManualChoicesWithoutShowingAnUpload'}
        require(len(app) >= 4 and ui <= expected(UI), 'Missing backup evidence checks')
        self.xcode('backup-evidence', app)
        simctl('shutdown', self.device)
        failed = self.independent_ui(ui)
        require(not failed and set(self.report['passed']) == app | ui, 'Backup controls or evidence failed')

    def orders(self):
        # The two menus must be reachable even if an unrelated walkthrough stops.
        tests = {m for m in expected(APP) if '/UtilityOrderEditorTests/' in m}
        require(len(tests) >= 3, 'Missing independent utility checks')
        self.check_essentials(('UtilityOrderEditorTests',),
                              ('testDeletedOrderWalkthrough', 'testHiddenOrderWalkthrough',
                               'testHiddenPreviewConsentEndsAtLock'))

    def organize(self):
        app = {m for m in expected(APP) if any('/' + suite + '/' in m for suite in (
            'LibraryContentStoreTests', 'MediaDetailsPullTests', 'StudioAppearanceTests'))}
        ui = {UI + '/' + UI + '/' + name for name in (
            'testMediaWalkthrough', 'testBulkProtectionWalkthrough',
            'testSettingsAndRecoveryMenusReturnWithoutChangingTheLibrary')}
        require(len(app) >= 23 and ui <= expected(UI), 'Missing photo or album checks')
        failed = []
        try:
            self.xcode('photo-actions', app)
        except GROUP_ERRORS:
            failed.append('photo-actions')
        simctl('shutdown', self.device)
        failed.extend(self.independent_ui(ui))
        require(not failed and set(self.report['passed']) == app | ui, 'Photo and album checks failed ' + ', '.join(failed))
        verify_screens(OUT / 'screens', self.report)

    def tags(self):
        self.check_essentials(('LibraryContentStoreTests',), ('testReusableTagsWalkthrough',))

    def albumfield(self):
        app = {APP + '/LibraryGalleryTests/testLibraryGallery'}
        ui = {UI + '/' + UI + '/' + m for m in ('testMediaWalkthrough', 'testReusableTagsWalkthrough')}
        require(app <= expected(APP) and ui <= expected(UI), 'Missing album or gallery checks')
        failed = []
        try:
            result = self.xcode('gallery', app)
            self.record_extra('gallery', result, GALLERY_SCREENS)
        except GROUP_ERRORS:
            failed.append('gallery')
        simctl('shutdown', self.device)
        failed.extend(self.independent_ui(ui))
        require(not failed and set(self.report['passed']) == app | ui, 'Album checks failed ' + ', '.join(failed))
        verify_screens(OUT / 'screens', self.report)

    def albums(self):
        # Exercise the three menus on the same revision. Each test also uses
        # the setup switch, before any credentials can appear in a capture.
        self.check_essentials(('LibraryContentStoreTests', 'UtilityOrderEditorTests'),
                              ('testMediaWalkthrough', 'testHiddenOrderWalkthrough', 'testDeletedOrderWalkthrough',
                               'testHiddenPreviewConsentEndsAtLock', 'testLibraryFiltersAndViewer'))

    def preferences(self):
        names = ('testSettingsAndRecoveryMenusReturnWithoutChangingTheLibrary', 'testSettingsSearchAndReturnWalkthrough',
                 'testStudioSizeThemesAndRelaunch', 'testStudioAccessibilityLayout')
        methods = {UI + '/' + UI + '/' + name for name in names}
        require(methods <= expected(UI), 'Missing settings and help checks')
        failed = self.independent_ui(methods)
        require(not failed and set(self.report['passed']) == methods, 'Settings checks failed ' + ', '.join(failed))
        verify_screens(OUT / 'screens', self.report)

    def studio(self):
        methods = {UI + '/' + UI + '/' + name for name in
                   ('testStudioSizeThemesAndRelaunch', 'testStudioAccessibilityLayout',
                    'testStudioIconSelectionAndRelaunch', 'testMediaWalkthrough',
                    'testSettingsAndRecoveryMenusReturnWithoutChangingTheLibrary', 'testSettingsSearchAndReturnWalkthrough')}
        require(methods <= expected(UI), 'Missing Appearance or Library walkthroughs')
        failed = self.independent_ui(methods)
        require(not failed and set(self.report['passed']) == methods, 'Studio checks failed ' + ', '.join(failed))
        verify_screens(OUT / 'screens', self.report)

    def sizeinput(self):
        self.check_essentials(('StudioAppearanceTests',),
                              ('testStudioSizeThemesAndRelaunch', 'testStudioAccessibilityLayout'))

    def sizing(self):
        methods = {UI + '/' + UI + '/' + name for name in
                   ('testStudioSizeThemesAndRelaunch', 'testStudioAccessibilityLayout')}
        require(methods <= expected(UI), 'Missing Studio size tests')
        failed = self.independent_ui(methods)
        require(not failed and set(self.report['passed']) == methods, 'Failed size checks ' + ', '.join(failed))
        verify_screens(OUT / 'screens', self.report)

    def walkthrough(self):
        failed = self.independent_ui(setup_cases(self.phase))
        require(not failed, 'Failed walkthroughs ' + ', '.join(failed))
        validate_candidate_phase(self.report, self.phase)
        verify_screens(OUT / 'screens', self.report)

    def details(self):
        # Check the same sheet from both the info button and the pull gesture.
        methods = {REVIEW, UI + '/' + UI + '/testLibraryFiltersAndViewer'}
        require(methods <= expected(UI), 'Missing Details journeys')
        failed = self.independent_ui(methods)
        require(not failed and set(self.report['passed']) == methods, 'Failed Details checks ' + ', '.join(failed))
        verify_screens(OUT / 'screens', self.report)

    def viewer(self):
        # The same current app and device as the focused calculator run. Keep
        # each library disposable and export only the states under review.
        hidden = UI + '/' + UI + '/testHiddenPreviewConsentEndsAtLock'
        copy = APP + '/CalculatorCopyTests/testLocalCopySeparatesEquationExpressionAndAnswer'
        require({REVIEW, hidden, MOTION} <= expected(UI) and copy in expected(APP),
                'Missing focused UI or pasteboard checks')
        self.xcode('copy', {copy})
        simctl('shutdown', self.device)
        failed = self.independent_ui({hidden})
        for mode in ('light', 'dark'):
            name = 'viewer-' + mode
            try:
                with self.fresh():
                    simctl('ui', self.device, 'appearance', mode)
                    simctl('addmedia', self.device, ROOT / 'Icons/Classic.png')
                    result = self.xcode(name, {REVIEW})
                    self.record_extra(name, result, ['viewer', 'details', 'metadata'])
            except GROUP_ERRORS:
                failed.append(name)
        self.navigation()
        require(not failed, 'Failed focused UI checks ' + ', '.join(failed))
        verify_screens(OUT / 'screens', self.report)

    def backups(self):
        methods = {APP + '/BackupPresentationTests/' + name for name in (
            'testInvalidReplacementCannotImportPreviousSelection',
            'testDisconnectFolderRetiresOnlyConnectionActivityAndPreservesRecoveryEvidence',
            'testPreparedBackupCancellationDrainsAndRejectsTheOldSaveCallbackAfterRetry',
            'testReadyArchiveSurvivesBackgroundAndRequiresFreshAuthentication',
            'testFailedProviderReadbackPreservesCopyAndDoesNotRecordSuccess')}
        methods.update(APP + '/MemoryGridTests/' + name for name in (
            'testDocumentCaptionBelongsOnlyToTheCurrentVisibleLibraryCell',
            'testFilePlaceholderIsBoundedAndPrivacyClearRemovesContent',
            'testHiddenPreviewRejectsCachedPixelsTransitionAndStaleResults'))
        methods.update(APP + '/BackupSelectionTests/' + name for name in (
            'testSingleSetupVerifiesOnAddAndCanRetryCreationWithoutThePickerCopy',
            'testSingleSetupBindsKeyToSelectionAndDiscardsCancelledOrStaleResults'))
        methods.add(APP + '/LibraryContentStoreTests/testAlbumEditorExplainsOnlyUnchangedVisibleMemberships')
        ui = {UI + '/' + UI + '/' + name for name in (
            BACKUP_ROUTE, 'testManualBackupAcrossBackground', 'testHiddenPreviewConsentEndsAtLock',
            PHOTOS_RECOVERY, 'testPhotosStopInterruptedImportPreservesOriginal',
            'testDoubleEqualsBlocksAcrossLaunchAndNeverAuthenticates')}
        require(methods <= expected(APP) and ui <= expected(UI), 'Missing backup checks')
        failed = []
        try:
            self.xcode('backup-state', methods)
        except GROUP_ERRORS:
            failed.append('backup-state')
        simctl('shutdown', self.device)
        failed.extend(self.independent_ui(ui))
        require(not failed, 'Failed backup checks ' + ', '.join(failed))
        verify_screens(OUT / 'screens', self.report)

    def readout(self):
        methods = {UI + '/' + UI + '/' + name for name in (
            'testCalculatorEqualsDistinguishesEvaluationFromFreshSetup',
            'testCalculatorDoubleTapKeepsNativeSelectionForKeypadReplacement',
            'testCalculatorCorrectsTheMiddleOfAnEntryAndRecallsTheLongResultAtLargeText',
            'testCalculatorRepeatedEqualsChainsFromTheResultAndDigitsStartFresh',
            'testCalculatorScientificReciprocalAndClearingAnExponent')}
        require(methods <= expected(UI), 'Missing readout or adjacent editing tests')
        layout = {APP + '/BackupReviewLayoutTests/testReviewWithRealEncryptedThumbnailsAndDuplicateSelection',
                  APP + '/StudioAppearanceTests/testSettingsSearchFindsNestedDestinations'}
        require(layout <= expected(APP), 'Missing backup or Settings regression tests')
        failed = []
        try:
            self.xcode('readout', methods)
        except GROUP_ERRORS:
            failed.append('readout')
        try:
            result = self.xcode('review-layout', layout)
            self.record_extra('backup-layout', result, BACKUP_SCREENS)
        except GROUP_ERRORS:
            failed.append('review-layout')
        require(not failed, 'Failed checks ' + ', '.join(failed))
        verify_screens(OUT / 'screens', self.report)

    def library(self):
        # One current build. Clean libraries prevent setup and permission state
        # from crossing the boundary between the independent journeys.
        app = {method for method in expected(APP) if method.split('/')[1] in (
            'MemoryGridTests', 'LibraryContentStoreTests', 'ConsentLayoutTests')}
        ui = {REVIEW, UI + '/' + UI + '/testHiddenPreviewConsentEndsAtLock',
              UI + '/' + UI + '/testStudioAccessibilityLayout'}
        require(len(app) >= 23 and ui <= expected(UI), 'Missing library or calculator tests')
        failed = []
        try:
            result = self.xcode('components', app)
            self.record_extra('components', result, [name for name in COMPONENTS if name.startswith('consent-')])
        except GROUP_ERRORS:
            failed.append('components')
        self.keypad(app, ui, failed)

    def menu(self):
        # Use camera fixtures for success, denial and interruption. The
        # simulator itself exercises the unavailable state and Done.
        suites = ('/QuickCameraTests/', '/CameraDeliveryTests/')
        tests = {m for m in expected(APP) if any(suite in m for suite in suites)}
        require(all(sum(suite in m for m in tests) >= minimum for suite, minimum in zip(suites, (14, 6))),
                'Missing camera checks')
        failed = []
        try:
            self.xcode('camera', tests)
        except GROUP_ERRORS:
            failed.append('camera')
        self.keypad(app=tests, errors=failed, focused=True)

    def controls(self):
        # Include the Library walkthrough that previously stopped at Equals.
        self.keypad(ui={REVIEW})

    def keypad(self, app=frozenset(), ui=frozenset(), errors=(), *, focused=False):
        # One current-phone session plus an isolated display mode and menu journey.
        methods = {UI + '/' + UI + '/' + name for name in (
            'testCalculatorBasicAndScientificKeySizes',
            'testCalculatorAcceptsOffCenterAndRapidKeypadTaps',
            'testCalculatorChainsAcrossRotation',
            'testCalculatorScientificFunctionsAndLandscape',
            'testCalculatorCorrectsTheMiddleOfAnEntryAndRecallsTheLongResultAtLargeText',
            'testCalculatorDoubleTapKeepsNativeSelectionForKeypadReplacement',
            'testCalculatorEqualsDistinguishesEvaluationFromFreshSetup')}
        if focused:
            methods = {UI + '/' + UI + '/testCalculatorBasicAndScientificKeySizes'}
        if focused or self.phase == 'controls':
            methods.add(UI + '/' + UI + '/testCalculatorShortTapEvaluatesWhileHoldPreservesAnOrdinaryExpression')
        walk = UI + '/' + UI + '/testWalkthroughCalculatorThemeEditingAndReturn'
        require(methods | {walk} <= expected(UI), 'Missing keypad checks')
        failed = list(errors)
        try:
            result = self.xcode('phone', methods)
            if not focused:
                self.record_extra('calculator-phone', result, DEVICE_SCREENS)
        except GROUP_ERRORS:
            failed.append('phone')
        simctl('shutdown', self.device)
        failed.extend(self.independent_ui({walk} | ui))
        require(not failed and set(self.report['passed']) == methods | {walk} | ui | app,
                'Incomplete interface checks ' + ', '.join(failed))
        verify_screens(OUT / 'screens', self.report)

    def rotation(self):
        require(ROTATION_METHODS <= expected(UI), 'Missing focused calculator tests')
        result = self.xcode('rotation', ROTATION_METHODS)
        self.record_extra('rotation', result, ROTATION_SCREENS)
        check_rotation(self.report)
        verify_screens(OUT / 'screens', self.report)

    def devices(self):
        inventory = json.loads(simctl('list', '--json'))
        runtime = next(r for r in inventory['runtimes'] if r['identifier'] == self.runtime)
        supported = {d['identifier'] for d in runtime.get('supportedDeviceTypes', [])}
        types = {d['name']: d['identifier'] for d in inventory['devicetypes']
                 if not supported or d['identifier'] in supported}
        choices = device_choices()
        failed = []
        for label, candidates in choices.items():
            device = next((name for name in candidates if name in types), None)
            require(device, 'Missing simulator type for ' + label)
            print('Device', label, device, self.runtime, flush=True)
            with self.fresh(types[device]):
                test = UI + '/' + UI + '/testCalculatorAcceptsOffCenterAndRapidKeypadTaps'
                rotation = UI + '/' + UI + '/testCalculatorChainsAcrossRotation'
                sizing = UI + '/' + UI + '/testCalculatorBasicAndScientificKeySizes'
                self.report['devices'][label] = device
                ui = {test, rotation, sizing, UI + '/' + UI + '/testCalculatorScientificFunctionsAndLandscape'}
                if os.getenv('CALC84_SPLIT_QA') == '1':
                    app, edits = edit_cases()
                    try:
                        self.xcode(label + '-library', app)
                    except GROUP_ERRORS:
                        failed.append(label + '-library')
                    ui.update(edits)
                    if os.getenv('CALC84_SINGLE_RUNTIME') == '1':
                        ui.update(m for m in setup_cases('devices') if '/testCalculator' in m)
                try:
                    result = self.xcode(label, ui)
                    self.record_extra('calculator-' + label, result, DEVICE_SCREENS)
                except GROUP_ERRORS:
                    failed.append(label)
                try:
                    result = self.xcode(label + '-studio', {UI + '/' + UI + '/testStudioAccessibilityLayout'})
                    self.record_extra('studio-' + label, result, ['studio-accessibility'])
                except GROUP_ERRORS:
                    failed.append(label + '-studio')
        require(not failed, 'Failed device checks ' + ', '.join(failed))
        if self.phase == 'devices' and os.getenv('CALC84_SPLIT_QA') == '1':
            validate_candidate_phase(self.report, 'devices')
            verify_screens(OUT / 'screens', self.report)

    def run(self):
        marker = OUT / 'build-ready'
        try:
            marker.unlink(missing_ok=True)
            boot(self.device)
            self.xcode('build')
            # A compilation failure would recur on a new simulator in the paired job.
            marker.write_text(self.report['source'])
            if self.phase in ('devices', 'designs', 'details', 'appearance', 'setup', 'walkthrough', 'sizing', 'studio', 'preferences', 'multi'):
                simctl('shutdown', self.device)
            getattr(self, self.phase)()
            require(self.report['source'] == source_digest(), 'Source changed during native QA')
            self.report['complete'] = True
        finally:
            simctl('shutdown', self.device, check=False)
            simctl('delete', self.device, check=False)
            (OUT / (self.phase + '.json')).write_text(json.dumps(self.report, indent=2) + '\n')


def check_rotation(data):
    require(set(data['passed']) == ROTATION_METHODS and data['runs'] == {'rotation': len(ROTATION_METHODS)},
            'Incomplete focused calculator run')
    require(data.get('activityExtension') is True and data.get('history', {}).get('rotation'),
            'Missing activity extension or History check')
    display = data.get('display', {}).get('rotation', {})
    for state in ROTATION_SCREENS:
        size = [956, 440, 3] if state.endswith('-wide') else [440, 956, 3]
        require(display.get(state) == size, 'Unexpected ' + PHONE + ' geometry for ' + state)
    require(set(data['extraScreens']['rotation']) == {'review-' + state for state in ROTATION_SCREENS},
            'Missing focused calculator images')


def validate_components(data):
    images = data.get('extraScreens', {}).get('components', {})
    require(set(images) == {'review-' + state for state in COMPONENTS}, 'Incomplete component captures')
    for state in ('answer', 'empty', 'long'):
        marks = {v for k, v in images.items() if k.startswith('review-activity-')
                 and not k.startswith('review-activity-type-') and k.endswith('-' + state)}
        require(len(marks) == 7, 'Indistinguishable activity marks in ' + state)


def validate_candidate_phase(data, phase):
    single = os.getenv('CALC84_SINGLE_RUNTIME') == '1'
    runtime = '26-5' if phase == 'devices' and not single else '26-2'
    require(data['runtime'] == 'com.apple.CoreSimulator.SimRuntime.iOS-' + runtime and
            data.get('activityExtension') is True and data['runs'], 'Wrong runtime, missing widget or empty phase')
    require(data.get('defaultDevice') == PHONE, 'Wrong candidate simulator')
    if phase == 'devices':
        app, ui = edit_cases()
        if single:
            ui.update(setup_cases('devices'))
        require((app | ui) <= set(data['passed']), 'Missing device regression results')
        require(data['devices'] == {'phone': PHONE}, 'Wrong device')
        for group, screens in [('calculator-phone', DEVICE_SCREENS), ('studio-phone', ['studio-accessibility'])]:
            require(set(data['extraScreens'][group]) == {'review-' + s for s in screens}, 'Incomplete device images')
    if phase == 'media':
        validate_components(data)
        if single:
            require(set(data['extraScreens'].get('gallery', {})) == {'review-' + s for s in GALLERY_SCREENS},
                    'Missing gallery images')
            require(data.get('highBitrate') == 'available' and HEAVY in data['passed'],
                    'Full candidate coverage requires the 4 GiB movie check')
    if single and phase in ('setup', 'journey'):
        group, states = ('filters', LIBRARY_FILTERS) if phase == 'setup' else ('journey-filters', FILTER_SCREENS)
        require(set(data['extraScreens'].get(group, {})) == {'review-' + s for s in states},
                'Missing ' + phase + ' filter images')
    if phase == 'photos':
        require(set(data['passed']) == {PHOTO} | PHOTOS_UI | photo_cases() | PHOTO_COLD, 'Wrong Photos results')
        require(set(data.get('extraScreens', {})) == {'photos-recovery', 'photos-partial'}, 'Unexpected Photos images')
    if (single and phase == 'media') or phase == 'photos':
        require(PHOTO_COLD <= set(data['passed']) and all(data['runs'].get(name) == 1 for name in
                ('photos-stage', 'photos-partial', 'photos-verify')), 'Missing Photos cold launch results')
        cold = data['extraScreens'].get('photos-partial', {})
        require(set(cold) == {'review-' + s for s in PHOTO_COLD_SCREENS} and len(set(cold.values())) == 2 and
                data.get('display', {}).get('photos-partial', {}) == {s: [440, 956, 3] for s in PHOTO_COLD_SCREENS},
                'Missing Photos partial progress image')
    if (single and phase == 'setup') or phase == 'photos':
        recovery = data['extraScreens'].get('photos-recovery', {})
        require(set(recovery) == {'review-' + s for s in PHOTOS_RECOVERY_SCREENS}, 'Missing Photos recovery images')
        require(len(set(recovery.values())) == len(recovery), 'Repeated Photos recovery image')
    if phase == 'multi':
        require(set(data.get('passed', [])) == MULTI_METHODS, 'Wrong focused multiple backup results')
        require(set(data.get('extraScreens', {})) == {group for group, _ in MULTI_BACKUPS.values()},
                'Unexpected focused multiple backup images')
    if phase in ('files', 'multi'):
        require(MULTI_METHODS <= set(data.get('passed', [])), 'Missing multiple backup results')
        for method, (group, states) in MULTI_BACKUPS.items():
            require(data['runs'].get(method) == 1, 'Missing multiple backup journey')
            require(set(data['extraScreens'].get(group, {})) == {'review-' + s for s in states},
                    'Missing multiple backup images')
            require(all(data.get('display', {}).get(method, {}).get(s) == [440, 956, 3] for s in states),
                    'Unexpected multiple backup window')
    if phase == 'walkthrough':
        require(set(data['passed']) == WALK_METHODS, 'Incorrect walkthrough scope')
        for method, (group, states) in WALKS.items():
            require(data['runs'].get(method) == 1, 'Missing walkthrough result')
            require(set(data['extraScreens'][group]) == {'review-' + s for s in states}, 'Missing walkthrough images')
            require(all(data.get('display', {}).get(method, {}).get(s) == [440, 956, 3] for s in states), 'Unexpected walkthrough window')
    if phase == 'setup':
        require(data.get('reduceTransparency') == 'enabled', 'Reduce Transparency was not active')
        require(set(data.get('extraScreens', {}).get('settings', {})) == {'review-' + s for s in DIRECTORY_SCREENS},
                'Incomplete settings directory')
    if phase == 'appearance':
        screens = data.get('extraScreens', {})
        require(set(screens.get('studio', {})) == {'review-' + state for state in STUDIO_SCREENS},
                'Incomplete interface size or display mode evidence')
        for mode in ('light', 'dark'):
            require(set(screens.get('palette-' + mode, {})) == {'review-' + state for state in PALETTE},
                    'Incomplete calculator display mode evidence for ' + mode)


def verify_screens(folder, result):
    """Reject stale, missing and unreported PNGs, including all auxiliary groups."""
    files = {}
    for key in ('captures', 'extraScreens', 'partialScreens'):
        for group, captures in result.get(key, {}).items():
            require(re.fullmatch('[A-Za-z0-9-]+', group), 'Unsafe review directory')
            for label, digest in captures.items():
                require(re.fullmatch('review-[a-z-]+', label), 'Unsafe capture name')
                path = folder / group / (label + '.png')
                require(path not in files and path.is_file() and path.resolve().is_relative_to(folder.resolve()),
                        'Missing or duplicate image ' + group + '/' + label)
                data = path.read_bytes()
                require(data.startswith(b'\x89PNG\r\n\x1a\n') and hashlib.sha256(data).hexdigest() == digest,
                        'Image failed validation ' + group + '/' + label)
                files[path] = digest
    require(files and set(folder.rglob('*.png')) == set(files), 'Unexpected or empty capture set')
    return len(files)


def merge_screens(result, data):
    # All jobs upload into a single screens/ tree. A repeated directory could
    # hide another runtime's evidence even if both files had identical hashes.
    keys = ('captures', 'extraScreens', 'partialScreens')
    seen = {group for key in keys for group in result.get(key, {})}
    for key in keys:
        for group, hashes in data.get(key, {}).items():
            require(group not in seen, 'Duplicate screenshot group ' + group)
            result.setdefault(key, {})[group] = hashes
            seen.add(group)


def collect(folder):
    result = dict(scope='current-only', sha=revision(), source=source_digest(), phases={}, captures={}, passed=[])
    split = os.getenv('CALC84_SPLIT_QA') == '1'
    phases = (*PHASES, 'appearance', 'walkthrough', 'multi') if split else PHASES
    for phase in phases:
        paths = list(folder.rglob(phase + '.json'))
        require(len(paths) == 1, 'Missing or duplicate phase ' + phase)
        data = json.loads(paths[0].read_text())
        require(data.get('complete') is True and data['phase'] == phase and data['sha'] == result['sha']
                and data['source'] == result['source'], 'Stale or failed ' + phase)
        if split:
            validate_candidate_phase(data, phase)
            result.setdefault('environments', {})[phase] = {k: data[k] for k in
                ('runtime', 'defaultDevice', 'locale', 'xcode', 'display', 'activityExtension', 'reduceTransparency')
                if k in data}
        if phase in PHASES:
            result['phases'][phase] = data['runs']
        else:
            result.setdefault('additionalPhases', {})[phase] = data['runs']
        result['passed'].extend(data['passed'])
        merge_screens(result, data)
        for name in ('installed', 'loopback', 'highBitrate', 'devices', 'iconResult'):
            if data.get(name):
                result[name] = data[name]
    result['passed'] = sorted(set(result['passed']))
    require(set(result['extraScreens'].get('safeguards', {})) ==
            {'review-delete', 'review-protected', 'review-permanent', 'review-lock'}, 'Missing protection review')
    check_native(result, current_only=True)
    if split:
        count = verify_screens(folder / 'screens', result)
        print('Rehashed', count, 'reported synthetic captures')
    (OUT / 'native-review.json').write_text(json.dumps(result, indent=2) + '\n')
    print('Verified', len(result['passed']), 'distinct native XCTest methods across', len(phases), 'phases')
    print('High bitrate media', result['highBitrate'])


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    choice = parser.add_mutually_exclusive_group(required=True)
    choice.add_argument('--phase', choices=(*PHASES, 'appearance', 'rotation', 'details', 'viewer', 'walkthrough', 'activity', 'privacy', 'readout', 'backups', 'sizing', 'files', 'multi', 'keypad', 'library', 'controls', 'menu', 'gallery', 'studio', 'combined', 'preferences', 'orders', 'organize', 'coverage', 'filepass', 'essentials', 'tags', 'albums', 'locksettings', 'cloudmanager', 'sizeinput', 'filecheck', 'albumfield', 'lockalbums', 'imports', 'photos'))
    choice.add_argument('--collect', type=Path)
    choice.add_argument('--compile-only', action='store_true')
    args = parser.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    if args.compile_only:
        Review('compile').xcode('build')
    elif args.collect:
        collect(args.collect)
    else:
        Review(args.phase).run()
