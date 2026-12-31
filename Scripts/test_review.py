"""Portable regressions for selectors, approved screenshots and evidence."""
from contextlib import redirect_stdout
import io
import json
import os
from unittest.mock import patch
from pathlib import Path
import tempfile
import unittest

from review_gates import (APP, SOURCE_30, UI, ROOT, HEAVY, SEED, PROBE, REVIEW, PHASES, SCREEN_NAMES, SCIENTIFIC_NAMES,
                          check_summary, diagnostics, expected, passed_cases, verify_methods)
from review_native import (PHOTO, PHOTO_COLD, PHOTO_STAGE, PHOTO_PARTIAL, PHOTO_VERIFY, MOTION, JOURNEY, REVIEW_WIDE,
                           PALETTE_TEST, export_screens, setup_cases)


def cold_launch_fixture(data):
    data['runs'].update({'photos-stage': 1, 'photos-partial': 1, 'photos-verify': 1})
    data['display'] = {'photos-partial': {'photos-partial': [440, 956, 3], 'photos-resumed': [440, 956, 3]}}
    data['extraScreens']['photos-partial'] = {'review-photos-partial': 'f' * 64, 'review-photos-resumed': 'e' * 64}
    data['passed'] = sorted(set(data['passed']) | PHOTO_COLD)


class ReviewTests(unittest.TestCase):
    def setUp(self):
        # Historical and focused policies are exercised independently of
        # which GitHub workflow happens to be running the portable checks.
        self.enterContext(patch.dict(os.environ, CALC84_SINGLE_RUNTIME='0'))

    def test_single_runtime_routes_every_test_and_binds_device_evidence(self):
        from contextlib import nullcontext
        from review_native import Review, edit_cases, media_cases, validate_candidate_phase
        with patch.dict(os.environ, CALC84_SPLIT_QA='1', CALC84_SINGLE_RUNTIME='1'):
            review = Review.__new__(Review)
            review.device, review.phase = 'disposable', 'devices'
            review.runtime = 'com.apple.CoreSimulator.SimRuntime.iOS-26-2'
            review.report = dict(runtime=review.runtime, defaultDevice='iPhone 17 Pro Max', activityExtension=True,
                                 devices={}, passed=[], runs={}, extraScreens={})
            review.fresh = lambda *args: nullcontext()
            def record_methods(name, methods):
                review.report['passed'].extend(methods)
                review.report['runs'][name] = len(methods)
            def record_screens(name, _, states):
                review.report['extraScreens'][name] = {'review-' + s: 'a' * 64 for s in states}
            review.xcode, review.record_extra = record_methods, record_screens
            inventory = dict(runtimes=[dict(identifier=review.runtime)],
                             devicetypes=[dict(identifier='phone', name='iPhone 17 Pro Max')])
            with redirect_stdout(io.StringIO()), patch('review_native.simctl', return_value=json.dumps(inventory)), \
                    patch('review_native.verify_screens'):
                review.devices()
            self.assertEqual(set(review.report['passed']), setup_cases('devices') | edit_cases()[0])
            with self.assertRaisesRegex(ValueError, 'Wrong runtime'):
                validate_candidate_phase(dict(review.report, runtime=review.runtime[:-1] + '5'), 'devices')

            groups = [setup_cases(phase) for phase in ('journey', 'setup', 'appearance', 'walkthrough', 'multi')]
            groups += [media_cases(), PHOTO_COLD, {m for m in expected(APP) if '/NativeSelectionAccessibilityTests/' in m},
                       {JOURNEY, REVIEW, REVIEW_WIDE, MOTION, PHOTO, PALETTE_TEST, PROBE}, set(review.report['passed'])]
            all_methods = (expected(APP) | expected(UI)) - {SEED}
            self.assertEqual(set.union(*groups), all_methods)
            self.assertEqual(sum(map(len, groups)), len(all_methods))
            self.assertIn(HEAVY, media_cases())

    def test_single_runtime_keeps_both_filter_routes_and_requires_large_media(self):
        from review_native import (COMPONENTS, DIRECTORY_SCREENS, FILTER_SCREENS, GALLERY_SCREENS,
                                   LIBRARY_FILTERS, MULTI_BACKUPS, MULTI_METHODS, PHOTOS_RECOVERY_SCREENS,
                                   merge_screens, validate_candidate_phase)
        def report(group, fields):
            return dict(runtime='com.apple.CoreSimulator.SimRuntime.iOS-26-2', defaultDevice='iPhone 17 Pro Max',
                        activityExtension=True, runs={group: 1}, reduceTransparency='enabled',
                        extraScreens={name: {'review-' + s: f'{i:064x}' for i, s in enumerate(states)}
                                      for name, states in fields.items()})
        with patch.dict(os.environ, CALC84_SINGLE_RUNTIME='1'):
            combined = {}
            for phase, fields in [('setup', {'filters': LIBRARY_FILTERS, 'settings': DIRECTORY_SCREENS}),
                                  ('journey', {'journey-filters': FILTER_SCREENS}), ('multi', {})]:
                data = report(phase, fields)
                if phase == 'setup':
                    with self.assertRaisesRegex(ValueError, 'Missing Photos recovery images'):
                        validate_candidate_phase(data, phase)
                    data['extraScreens']['photos-recovery'] = {
                        'review-' + state: f'{i:064x}' for i, state in enumerate(PHOTOS_RECOVERY_SCREENS)
                    }
                if phase == 'multi':
                    data.update(passed=sorted(MULTI_METHODS), display={})
                    for method, (group, states) in MULTI_BACKUPS.items():
                        data['runs'][method] = 1
                        data['display'][method] = {state: [440, 956, 3] for state in states}
                        data['extraScreens'][group] = {'review-' + s: 'a' * 64 for s in states}
                    with self.assertRaisesRegex(ValueError, 'multiple backup results'):
                        validate_candidate_phase(dict(data, passed=[]), phase)
                    with self.assertRaisesRegex(ValueError, 'multiple backup journey'):
                        validate_candidate_phase(dict(data, runs={'journey': 1}), phase)
                    with self.assertRaisesRegex(ValueError, 'multiple backup window'):
                        validate_candidate_phase(dict(data, display={}), phase)
                    unsafe = {**data['extraScreens'], 'multi-import': {**data['extraScreens']['multi-import'],
                                                                     'review-multi-password': 'b' * 64}}
                    with self.assertRaisesRegex(ValueError, 'multiple backup images'):
                        validate_candidate_phase(dict(data, extraScreens=unsafe), phase)
                validate_candidate_phase(data, phase)
                merge_screens(combined, data)
                if phase != 'multi':
                    with self.assertRaisesRegex(ValueError, 'filter images'):
                        validate_candidate_phase(dict(data, extraScreens={}), phase)
            media = report('media', {'components': COMPONENTS, 'gallery': GALLERY_SCREENS})
            with self.assertRaisesRegex(ValueError, '4 GiB'):
                validate_candidate_phase(dict(media, passed=[]), 'media')
            media.update(highBitrate='available', passed=[HEAVY])
            with self.assertRaisesRegex(ValueError, 'cold launch results'):
                validate_candidate_phase(media, 'media')
            cold_launch_fixture(media)
            validate_candidate_phase(media, 'media')
            with self.assertRaisesRegex(ValueError, 'partial progress image'):
                validate_candidate_phase(dict(media, display={}), 'media')
            media['extraScreens']['photos-partial']['review-photos-resumed'] = 'f' * 64
            with self.assertRaisesRegex(ValueError, 'partial progress image'):
                validate_candidate_phase(media, 'media')

    def test_icon_catalog_contains_all_exports(self):
        from home_icons import catalog, SOURCES, PRIMARY, ALTERNATES, validate
        with tempfile.TemporaryDirectory() as tmp:
            root = catalog(Path(tmp))
            self.assertEqual({p.stem for p in root.glob("*.appiconset")}, set(SOURCES))
            for name, path in SOURCES.items():
                group = root/(name + ".appiconset")
                image, = json.loads((group/"Contents.json").read_text())["images"]
                self.assertEqual(image["size"], "1024x1024")
                self.assertEqual((group/image["filename"]).read_bytes(), path.read_bytes())
        entry = lambda key: dict(CFBundleIconName=key)
        icons = dict(CFBundlePrimaryIcon=entry(PRIMARY),
                     CFBundleAlternateIcons={k:entry(k) for k in ALTERNATES})
        metadata = {"CFBundleIcons":icons, "CFBundleIcons~ipad":icons}
        validate(metadata, {"Assets.car"}, True)
        with self.assertRaises(AssertionError):
            validate(metadata, set(), True)
        del icons["CFBundleAlternateIcons"]["Classic"]
        with self.assertRaises(AssertionError):
            validate(metadata, {"Assets.car"}, True)

    def test_expected_targets(self):
        app, ui = expected(APP), expected(UI)
        self.assertTrue(expected('CalcCoreTests'))
        self.assertTrue({HEAVY, SEED, PROBE} <= app)
        self.assertFalse(any(s.endswith('/testWriteSeed') for s in app))
        self.assertTrue({REVIEW, REVIEW_WIDE, PHOTO, MOTION, JOURNEY} <= ui)
        for target, methods in ((APP, app), (UI, ui)):
            self.assertTrue(all(s.startswith(target + '/') and s.count('/') == 2 for s in methods))
            print(target, len(methods), 'methods', len({s.split('/')[1] for s in methods}), 'suites')

    def test_gallery_capture_allowlist(self):
        import re
        from review_native import LIBRARY_FILTERS, GALLERY_SCREENS, capture_geometry
        self.assertIn(APP + '/LibraryGalleryTests/testLibraryGallery', expected(APP))
        self.assertIn(UI + '/' + UI + '/testLibraryFiltersAndViewer', expected(UI))
        self.assertEqual(set(GALLERY_SCREENS), {
            'gallery-light', 'gallery-dark', 'gallery-accessibility', 'gallery-month', 'gallery-photo', 'gallery-video',
            'gallery-locks', 'gallery-selection', 'gallery-delete',
            'gallery-latest', 'gallery-years', 'gallery-months'})
        self.assertEqual(len(set(LIBRARY_FILTERS)), 6)
        self.assertIn('library-grid', LIBRARY_FILTERS)
        screenshots = (ROOT / 'Tests' / UI / 'ReviewScreenshots.swift').read_text()
        self.assertEqual(set(re.findall(r'recordReview\("review-(library-[a-z-]+)"\)', screenshots)), set(LIBRARY_FILTERS))
        navigation = (ROOT / 'Tests' / UI / 'NativeSelectionJourney.swift').read_text()
        self.assertEqual(set(re.findall(r'captureCalculator\("([a-z-]+)"\)', navigation)), {'collections', 'search'})
        fake = ' '.join('QA_SCREEN ' + label + ' 440 956 3' for label in LIBRARY_FILTERS + ['private', 'failure-screen'])
        self.assertEqual(capture_geometry(fake), {k: [440, 956, 3] for k in LIBRARY_FILTERS})

    def test_display_modes_and_sizes_require_matching_evidence(self):
        from contextlib import nullcontext
        from unittest.mock import Mock, call
        from review_native import (DISPLAY_MODES, PALETTE, PHONE, STUDIO_SCREENS, Review,
                                   capture_geometry, validate_candidate_phase)
        self.assertEqual(DISPLAY_MODES, ('system', 'light', 'dark'))
        self.assertEqual(PALETTE, ['palette-system', 'palette-light', 'palette-dark', 'history'])
        self.assertEqual(STUDIO_SCREENS, [
            'size-ultra', 'size-extra-compact', 'size-compact', 'size-small', 'size-standard',
            'size-large', 'size-largest', 'mode-system', 'mode-light', 'mode-dark', 'camera-icons', 'camera-retro'])
        approved = PALETTE + STUDIO_SCREENS
        fake = ' '.join('QA_SCREEN ' + name + ' 440 956 3' for name in approved + ['mode-private', 'palette-other'])
        self.assertEqual(capture_geometry(fake), {name: [440, 956, 3] for name in approved})

        stub = Mock()
        stub.fresh.side_effect = nullcontext
        with patch('review_native.simctl') as simctl, patch('review_native.time.sleep'):
            Review.palettes(stub)
        self.assertEqual(simctl.call_args_list, [
            command for mode in ('light', 'dark') for command in (
                call('ui', stub.device, 'appearance', mode), call('shutdown', stub.device),
                call('bootstatus', stub.device, '-b'))])
        self.assertEqual(stub.xcode.call_args_list, [call('palette-' + mode, {PALETTE_TEST}) for mode in ('light', 'dark')])
        screens = {'studio': {'review-' + state: 'hash' for state in STUDIO_SCREENS}}
        for name, _, states in (entry.args for entry in stub.record_extra.call_args_list):
            screens[name] = {'review-' + state: 'hash' for state in states}
        report = dict(runtime='com.apple.CoreSimulator.SimRuntime.iOS-26-2', defaultDevice=PHONE,
                      activityExtension=True, runs={'suite': 1}, extraScreens=screens)
        validate_candidate_phase(report, 'appearance')
        for group, images in screens.items():
            for name in list(images):
                with self.subTest(group=group, name=name):
                    digest = images.pop(name)
                    with self.assertRaises(ValueError):
                        validate_candidate_phase(report, 'appearance')
                    images[name] = digest

    def test_xctest_results(self):
        log = "Test Case '-[Calc84UITests.Calc84UITests testReviewScreenshots]' passed (0.1 seconds)."
        self.assertEqual(passed_cases(log), {'Calc84UITests/testReviewScreenshots'})
        self.assertEqual(passed_cases("Test Case 'ResetTests.testGuards' passed"), {'ResetTests/testGuards'})
        verify_methods(log, {REVIEW})
        with self.assertRaises(ValueError):
            verify_methods(log, {REVIEW, PROBE})
        summary = dict(passedTests=1, totalTestCount=1, skippedTests=0, failedTests=0)
        check_summary(summary, {REVIEW})
        for key in summary:
            with self.assertRaises(ValueError):
                check_summary(dict(summary, **{key: 2}), {REVIEW})
        with self.assertRaises(ValueError):
            check_summary(dict(summary, passedTests=0), set())

    def test_diagnostics_do_not_include_payload(self):
        from review_native import failure_states
        self.assertEqual(failure_states(
            'QA_FORM stage=keyboard unknown text\nQA_FORM stage=untrusted\n'
            'QA_FILE_ERROR kind=16 recover=false private path\nQA_FILE_ERROR kind=17 recover=false\n'
            'QA_REIMPORT state=0010010 details\nQA_SAVE state=11111111\n'
            'QA_PULL state=1000001\nQA_TARGET line=987 exists=true enabled=true hit=false extra'),
            ['QA_FORM stage=keyboard', 'QA_FILE_ERROR kind=16 recover=false', 'QA_REIMPORT state=0010010',
             'QA_PULL state=1000001', 'QA_TARGET line=987 exists=true enabled=true hit=false'])
        self.assertEqual(len(failure_states('QA_FORM stage=launch\n' * 60)), 12)
        output = io.StringIO()
        with redirect_stdout(output):
            codes = diagnostics("AppTests.swift:99: error: Untrusted payload\nTest Case '-[Case testCase]' failed")
        self.assertEqual(codes, ['AppTests.swift:99'])
        self.assertIn('AppTests.swift:99', output.getvalue())
        self.assertNotIn('payload', output.getvalue())

    def test_only_sanitized_screens_export(self):
        with tempfile.TemporaryDirectory() as base:
            p = Path(base)
            (p/'test.png').write_bytes(b'\x89PNG\r\n\x1a\nfixture')
            def attachment(name):
                return dict(suggestedHumanReadableName=name + '_0.png', exportedFileName='test.png')
            names = ['review-calculator', 'automatic', 'failure-screen', 'review-secret']
            (p/'manifest.json').write_text(json.dumps([{'attachments': list(map(attachment, names))}]))
            self.assertEqual(list(export_screens(p, p/'out')), ['review-calculator'])
            for name in ('review-secret', 'review-unlock', 'review-details-private', 'review-screen'):
                self.assertNotIn(name, SCREEN_NAMES)
                (p/'manifest.json').write_text(json.dumps([{'attachments': [attachment(name)]}]))
                with self.assertRaises(ValueError):
                    export_screens(p, p/name)

    def test_comparison_only_accepts_matching_evidence(self):
        import hashlib
        import zipfile
        from review_gallery import build, MODES, VARIANTS, BASE, ORIGINAL
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            data = b'\x89PNG\r\n\x1a\n' + b'sample'
            report = {'baseline': BASE, 'directUpdates': {'37': ORIGINAL}, 'sha': 'b' * 40, 'captures': {}, 'extraScreens': {}}
            for variant in VARIANTS:
                for mode in MODES:
                    group = variant + '-' + mode
                    (root/group).mkdir()
                    report['captures'][group] = {}
                    for name in SCREEN_NAMES:
                        (root/group/(name+'.png')).write_bytes(data)
                        report['captures'][group][name] = hashlib.sha256(data).hexdigest()
                    extra = 'calculator-' + group
                    (root/extra).mkdir()
                    report['extraScreens'][extra] = {}
                    for name in SCIENTIFIC_NAMES:
                        (root/extra/(name+'.png')).write_bytes(data)
                        report['extraScreens'][extra][name] = hashlib.sha256(data).hexdigest()
            (root/'A-light'/'failure-screen.png').write_bytes(data)
            with redirect_stdout(io.StringIO()):
                build(root, report, root/'review')
            with zipfile.ZipFile(root/'review.zip') as bundle:
                self.assertEqual(len(bundle.namelist()), 1+len(SCREEN_NAMES | SCIENTIFIC_NAMES)*6)
                self.assertFalse(any('failure-screen' in p for p in bundle.namelist()))
            current = {k: report[k] for k in ('sha', 'captures', 'extraScreens')}
            current['journeyUpdates'] = {'30': SOURCE_30}
            build(root, current, root/'current')
            self.assertEqual(len(list((root/'current').rglob('*.png'))), 68)
            self.assertNotIn('Original · 37', (root/'current/index.html').read_text())
            current['journeyUpdates'] = {}
            with self.assertRaises(ValueError):
                build(root, current, root/'missing-upgrade')
            current.update(scope='current-only', installed={'name': 'Calc84'})
            build(root, current, root/'clean')
            self.assertIn('System display mode', (root/'clean/index.html').read_text())
            self.assertEqual(len(list((root/'clean').rglob('*.png'))), 68)
            wide = root/'calculator-A-light'/'review-scientific-wide.png'
            wide.write_bytes(b'corrupt')
            with self.assertRaises(ValueError):
                build(root, report, root/'bad-science')
            wide.write_bytes(data)
            (root/'A-light'/'review-library.png').write_bytes(data+b'wrong')
            with self.assertRaises(ValueError):
                build(root, report, root/'wrong')

    def test_candidate_uses_current_install_and_every_current_journey(self):
        import os
        from unittest.mock import patch
        from review_native import DIRECTORY_SCREENS, Review, validate_candidate_phase
        with patch.dict(os.environ, CALC84_SPLIT_QA='1'):
            groups = [setup_cases(phase) for phase in ('journey', 'setup', 'appearance', 'walkthrough', 'multi')]
            groups.append({JOURNEY, REVIEW, REVIEW_WIDE, MOTION, PHOTO, PHOTO_PARTIAL, PALETTE_TEST})
            self.assertEqual(set.union(*groups), expected(UI))
            focused = setup_cases('files')
            self.assertEqual(focused, {f'{UI}/{UI}/{method}' for method in (
                'testBackupQueueAndNestedImportsReturnToLibrary',
                'testMultipleBackupsCreateLibraryInOneSelection',
                'testMultipleBackupsRetryThenReviewAndAdd',
                'testMultipleBackupsFromFilesCancelBeforeImport')})
            self.assertLess(focused, setup_cases('journey') | setup_cases('multi'))
            self.assertTrue(setup_cases('journey').isdisjoint(setup_cases('multi')))
            self.assertEqual(sum(map(len, groups)), len(expected(UI)))
        for phase in ('upgrade', 'upgrade30', 'upgrade40', 'reference41', 'direct_update'):
            self.assertFalse(hasattr(Review, phase))
        data = dict(runtime='com.apple.CoreSimulator.SimRuntime.iOS-26-2', activityExtension=True, defaultDevice='iPhone 17 Pro Max',
                    extraScreens={'settings': {'review-' + s: '' for s in DIRECTORY_SCREENS}}, runs={'journey': 1})
        validate_candidate_phase(data, 'journey')
        for status in ('disabled', 'unverified', None):
            with self.assertRaisesRegex(ValueError, 'Transparency'):
                validate_candidate_phase(dict(data, reduceTransparency=status), 'setup')
        validate_candidate_phase(dict(data, reduceTransparency='enabled'), 'setup')
        for key, value in [('activityExtension', False), ('runtime', 'other'), ('runs', {})]:
            with self.assertRaises(ValueError):
                validate_candidate_phase(dict(data, **{key: value}), 'journey')

    def test_walkthrough_requires_each_route_and_its_portrait_captures(self):
        import copy
        import re
        from review_native import WALKS, WALK_METHODS, WALK_SCREENS, validate_candidate_phase
        self.assertEqual((len(WALK_METHODS), len(WALK_SCREENS)), (8, 60))
        self.assertIn("walk-tag-moved", WALKS["testReusableTagsWalkthrough"][1])
        for method, prefix in [('testHiddenOrderWalkthrough', 'walk-hidden'),
                               ('testDeletedOrderWalkthrough', 'walk-deleted')]:
            self.assertEqual(WALKS[method], (prefix, [prefix + '-' + state for state in ('menu', 'order', 'restored')]))
        self.assertTrue({'walk-collections', 'walk-album-list', 'walk-add-albums', 'walk-folder',
                         'walk-album-cover', 'walk-add-snaps', 'walk-tags-edit'} <= set(WALKS['testMediaWalkthrough'][1]))
        report = dict(runtime='com.apple.CoreSimulator.SimRuntime.iOS-26-2', defaultDevice='iPhone 17 Pro Max',
                      runs={}, extraScreens={}, display={}, passed=sorted(WALK_METHODS), activityExtension=True)
        for method, (group, states) in WALKS.items():
            report['runs'][method] = 1
            report['extraScreens'][group] = {'review-' + s: 'a' * 64 for s in states}
            report['display'][method] = {s: [440, 956, 3] for s in states}
            files = [p.read_text() for p in (ROOT / 'Tests' / UI).glob('*Walkthrough.swift')
                     if 'func ' + method + '(' in p.read_text()]
            self.assertEqual(len(files), 1)
            self.assertEqual(set(re.findall(r'captureCalculator\("([a-z-]+)"\)', files[0])), set(states))
        validate_candidate_phase(report, 'walkthrough')
        for alteration in (dict(defaultDevice='iPhone 17 Pro'), dict(passed=[]), dict(runs={method: 2}), dict(display={})):
            with self.assertRaises(ValueError):
                validate_candidate_phase(dict(report, **alteration), 'walkthrough')
        damaged = copy.deepcopy(report)
        damaged['extraScreens'][group].popitem()
        with self.assertRaisesRegex(ValueError, 'Missing walkthrough images'):
            validate_candidate_phase(damaged, 'walkthrough')

    def test_components_and_settings_are_individually_required(self):
        from review_native import COMPONENTS, DIRECTORY_SCREENS, validate_candidate_phase
        data = dict(runtime='com.apple.CoreSimulator.SimRuntime.iOS-26-2', defaultDevice='iPhone 17 Pro Max',
                    activityExtension=True, reduceTransparency='enabled', extraScreens={}, runs={'suite': 1})
        for phase, group, states, count in [('media', 'components', COMPONENTS, 27),
                                             ('setup', 'settings', DIRECTORY_SCREENS, 17)]:
            self.assertEqual(len(set(states)), count)
            if group == 'settings':
                self.assertIn('camera-saves', states)
                self.assertTrue({'largest-items', 'optimizer'}.isdisjoint(states))
            data['extraScreens'][group] = {'review-' + s: f'{i:064x}' for i, s in enumerate(states)}
            validate_candidate_phase(data, phase)
            if phase == 'media':
                repeated = {key: 'a' * 64 for key in data['extraScreens'][group]}
                with self.assertRaisesRegex(ValueError, 'Indistinguishable'):
                    validate_candidate_phase(dict(data, extraScreens={group: repeated}), phase)
            data['extraScreens'][group].popitem()
            with self.assertRaisesRegex(ValueError, 'Incomplete'):
                validate_candidate_phase(data, phase)

    def test_interrupted_photos_keeps_both_sides_of_the_relaunch(self):
        from review_native import PHOTOS_RECOVERY, PHOTOS_RECOVERY_SCREENS, setup_cases
        self.assertEqual(PHOTOS_RECOVERY_SCREENS, ['photos-interrupted', 'photos-stop-confirm', 'photos-after-retry'])
        self.assertIn(f'{UI}/{UI}/{PHOTOS_RECOVERY}', setup_cases('setup'))
        self.assertIn(f'{UI}/{UI}/testPhotosStopInterruptedImportPreservesOriginal', setup_cases('setup'))
        swift = (ROOT / 'Tests' / UI / 'PhotosRecoveryJourney.swift').read_text()
        self.assertEqual(swift.count('app.terminate()'), 2)
        for state in PHOTOS_RECOVERY_SCREENS:
            if state == 'photos-stop-confirm':
                self.assertIn('capture("review-photos-stop-confirm")', swift)
                self.assertIn('app.alerts["Stop Import?"]', swift)
            else:
                self.assertIn('try captureCalculator("' + state + '")', swift)

    def test_photos_run_requires_independent_stop_retry_and_saved_originals(self):
        from unittest.mock import Mock
        from review_native import PHOTOS_UI, PHOTOS_RECOVERY_SCREENS, Review, media_cases, photo_cases, validate_candidate_phase
        app = photo_cases()
        self.assertEqual(len(PHOTOS_UI), 3)
        self.assertIn(f'{UI}/{UI}/testOriginalDeletionDenial', PHOTOS_UI)
        self.assertLessEqual(app, media_cases())
        self.assertTrue({
            f'{APP}/PhotoImportInterruptionTests/{name}' for name in (
                'testPhotoImportRecoversAfterDeactivationAndFreshLibraryUnlock',
                'testRetryKeepsMissingMiddleItemWhenPicksDoNotMatch',
                'testStopPhotoImportKeepsCommittedCopiesAndPendingFiles',
                'testUnreadablePhotoSelectionRequiresFreshConfirmationAfterRelock',
                'testPhotoImportBannerFitsCompactAndAccessibilityText')
        } <= app)
        screens = {'review-' + state: f'{i:064x}' for i, state in enumerate(PHOTOS_RECOVERY_SCREENS)}
        data = dict(runtime='com.apple.CoreSimulator.SimRuntime.iOS-26-2', defaultDevice='iPhone 17 Pro Max',
                    activityExtension=True, runs={'photo-access': 1}, extraScreens={'photos-recovery': screens},
                    passed=sorted({PHOTO} | PHOTOS_UI | app))
        cold_launch_fixture(data)
        stub = Mock(phase='photos', report=data)
        stub.independent_ui.return_value = []
        with patch('review_native.simctl'), patch('review_native.verify_screens') as verify:
            Review.photos(stub)
            stub.xcode.assert_any_call('photo-access', {PHOTO})
            stub.cold_photos.assert_called_once_with()
            stub.xcode.assert_any_call('photo-interruption', app)
            stub.independent_ui.assert_called_once_with(PHOTOS_UI)
            verify.assert_called_once()
        for method in data['passed']:
            with self.assertRaisesRegex(ValueError, 'Wrong Photos results'):
                validate_candidate_phase(dict(data, passed=set(data['passed']) - {method}), 'photos')
        for bad in ({}, {k: 'a' * 64 for k in screens}, dict(screens, extra='a' * 64)):
            with self.assertRaises(ValueError):
                validate_candidate_phase(dict(data, extraScreens={**data['extraScreens'], 'photos-recovery': bad}), 'photos')

    def test_cold_launch_requires_one_ordered_simulator_and_verified_bytes(self):
        from unittest.mock import Mock, call
        from review_native import Review
        stub = Mock()
        stub.xcode.side_effect = ['stage', 'screenshot', 'verification']
        Review.cold_photos(stub)
        self.assertEqual(stub.method_calls, [
            call.xcode('photos-stage', {PHOTO_STAGE}), call.xcode('photos-partial', {PHOTO_PARTIAL}),
            call.record_extra('photos-partial', 'screenshot', ['photos-partial', 'photos-resumed']),
            call.xcode('photos-verify', {PHOTO_VERIFY})])
        # A resumed screen alone cannot pass the test if the byte check fails.
        stub.xcode.side_effect = ['stage', 'screenshot', ValueError('verification failed')]
        with self.assertRaisesRegex(ValueError, 'verification failed'):
            Review.cold_photos(stub)
        for phase in ('setup', 'journey', 'multi', 'appearance', 'walkthrough', 'devices'):
            self.assertTrue(PHOTO_COLD.isdisjoint(setup_cases(phase)))

    def test_journey_filters_and_details_evidence(self):
        from review_native import FILTER_SCREENS, HIDDEN_SCREENS
        self.assertEqual(FILTER_SCREENS, ['filter-all', 'filter-photos', 'deleted-sort'])
        self.assertEqual(HIDDEN_SCREENS, ['cover-controls', 'concealed', 'hidden-manager', 'hidden-sort', 'consent', 'preview-duration', 'preview-session'])
        swift = (ROOT / 'Tests' / UI / 'Calc84UITests.swift').read_text()
        for state in FILTER_SCREENS + [HIDDEN_SCREENS[0], 'hidden-manager', 'hidden-sort']:
            self.assertIn('try captureCalculator("' + state + '")', swift)
        self.assertIn('revealDetailsControl(hide)', swift)
        self.assertIn('revealDetailsControl(editor)', (ROOT / 'Tests' / UI / 'ReviewScreenshots.swift').read_text())

    def test_focus_preserves_privacy_checks_and_adjacent_regressions(self):
        from review_native import privacy_cases
        app, ui = privacy_cases()
        self.assertTrue({SEED, PROBE, HEAVY}.isdisjoint(app))
        self.assertEqual(len(app), 11)
        self.assertIn(APP + '/StudioAppearanceTests/testSettingsSearchFindsNestedDestinations', app)
        self.assertTrue(any('testHiddenPreview' in m for m in ui))
        self.assertTrue(any('testCalculatorEquals' in m for m in ui))
        self.assertTrue(any('testStudioAccessibilityLayout' in m for m in ui))

    def test_model_phases_keep_the_phone_booted_until_the_app_checks_finish(self):
        from unittest.mock import patch
        from review_native import Review
        for phase in ('albums', 'lockalbums', 'cloudmanager', 'filecheck', 'imports'):
            with self.subTest(phase=phase), tempfile.TemporaryDirectory() as tmp:
                session = Review.__new__(Review)
                session.device, session.phase = 'synthetic', phase
                session.report = {'source': 'fixture', 'passed': []}
                running = False

                def power(action, *args, check=True):
                    nonlocal running
                    if action == 'bootstatus':
                        running = True
                    if action == 'shutdown':
                        if check:
                            self.assertTrue(running)
                        running = False

                def check_build(name, methods=()):
                    self.assertTrue(running)
                    session.report['passed'].extend(methods)

                def check_routes(methods):
                    self.assertFalse(running)
                    self.assertTrue(methods)
                    session.report['passed'].extend(methods)
                    return []

                session.xcode = check_build
                session.independent_ui = check_routes
                with patch('review_native.OUT', Path(tmp)), patch('review_native.simctl', power), \
                        patch('review_native.source_digest', return_value='fixture'), patch('review_native.verify_screens'):
                    session.run()
                    marker = Path(tmp) / 'build-ready'
                    self.assertEqual(marker.read_text(), 'fixture')
                    self.assertTrue(session.report['complete'])
                    # Never carry success forward when the next build fails.
                    with patch.object(session, 'xcode', side_effect=SystemExit('build failed')):
                        with self.assertRaisesRegex(SystemExit, 'build failed'):
                            session.run()
                    self.assertFalse(marker.exists())

    def test_gallery_and_sort_checks_keep_the_original_photo_access_failure(self):
        from unittest.mock import Mock, patch
        from review_native import Review, PHOTO, GALLERY_SCREENS
        for outcome in ('result', ValueError('Independent failure')):
            stub = Mock()
            stub.xcode.side_effect = [ValueError('Photos failed'), outcome, 'screens']
            with patch('review_native.simctl'), patch.dict('os.environ', CALC84_SINGLE_RUNTIME='1'):
                with self.assertRaisesRegex(ValueError, 'Photos failed'):
                    Review.media(stub)
            first, second, third = stub.xcode.call_args_list
            self.assertEqual(first.args, ('photo-access', {PHOTO}))
            self.assertTrue(any('/UtilityOrderEditorTests/' in m for m in second.args[1]))
            self.assertTrue(any('/MemoryGridTests/' in m for m in second.args[1]))
            self.assertFalse(any('/PhotosRestoreTests/' in m for m in second.args[1]))
            self.assertEqual(third.args[0], 'gallery')
            stub.record_extra.assert_called_with('gallery', 'screens', GALLERY_SCREENS)

    def test_details_requires_both_entry_points(self):
        from unittest.mock import Mock, patch
        from review_native import Review, REVIEW
        info = UI + '/' + UI + '/testLibraryFiltersAndViewer'
        session = Mock()
        session.report = {'passed': [REVIEW, info]}
        session.independent_ui.return_value = []
        with patch('review_native.verify_screens') as verify:
            Review.details(session)
            session.independent_ui.assert_called_once_with({REVIEW, info})
            verify.assert_called_once()
            for missing in ([REVIEW], [info]):
                session.report['passed'] = missing
                with self.assertRaisesRegex(ValueError, 'Failed Details checks'):
                    Review.details(session)

    def test_backup_captures_retain_only_approved_window_geometry(self):
        from review_native import BACKUP_ROUTE_SCREENS, MULTI_SCREENS, capture_geometry, check_capture
        import struct
        self.assertEqual(MULTI_SCREENS, {'multi-setup-library', 'multi-priority', 'multi-ready', 'multi-review',
                                         'multi-library', 'multi-files-review'})
        states = ['resume-backup', 'file-protection', *BACKUP_ROUTE_SCREENS, *MULTI_SCREENS]
        excluded = ['unexpected', 'file-password', 'file-chooser', 'failure-screen', 'multi-password', 'multi-retry']
        log = '\n'.join('QA_SCREEN ' + state + ' 440 956 3' for state in states + excluded)
        display = capture_geometry(log)
        self.assertEqual(display, {state: [440, 956, 3] for state in states})
        header = b'\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR' + struct.pack('>II', 1320, 2868)
        for state in states:
            check_capture(header, state, display)
            with self.assertRaises(ValueError):
                check_capture(header, state, {})

    def test_multiple_backup_journeys_get_independent_files_and_screens(self):
        from contextlib import nullcontext
        from unittest.mock import Mock, call
        from review_native import MULTI_BACKUPS, MULTI_METHODS, Review
        review = Mock(device='phone')
        review.fresh.side_effect = nullcontext
        review.product_path.return_value = 'sample.app'
        review.xcode.side_effect = lambda method, methods: method
        with patch('review_native.simctl') as sim:
            self.assertEqual(Review.independent_ui(review, MULTI_METHODS), [])
        self.assertEqual(review.fresh.call_count, 3)
        self.assertEqual(sim.call_args_list.count(call('launch', 'phone', 'com.apple.DocumentsApp')), 3)
        self.assertEqual(sim.call_args_list.count(call('install', 'phone', 'sample.app')), 3)
        self.assertFalse(any(entry.args[0] == 'addmedia' for entry in sim.call_args_list))
        for method, (group, states) in MULTI_BACKUPS.items():
            review.xcode.assert_any_call(method, {f'{UI}/{UI}/{method}'})
            review.record_extra.assert_any_call(group, method, states)

    def test_focused_multiple_backups_only_accepts_the_three_routes_and_six_safe_states(self):
        from unittest.mock import Mock
        from review_native import MULTI_BACKUPS, MULTI_METHODS, Review, validate_candidate_phase
        data = dict(runtime='com.apple.CoreSimulator.SimRuntime.iOS-26-2', defaultDevice='iPhone 17 Pro Max',
                    activityExtension=True, runs={}, extraScreens={}, display={}, passed=sorted(MULTI_METHODS))
        for method, (group, states) in MULTI_BACKUPS.items():
            data['runs'][method] = 1
            data['display'][method] = {state: [440, 956, 3] for state in states}
            data['extraScreens'][group] = {'review-' + state: 'b' * 64 for state in states}
        stub = Mock(phase='multi', report=data)
        stub.independent_ui.return_value = []
        with patch.dict(os.environ, CALC84_SPLIT_QA='1'), patch('review_native.verify_screens') as verify:
            Review.multi(stub)
            stub.independent_ui.assert_called_once_with(MULTI_METHODS)
            verify.assert_called_once()
        validate_candidate_phase(data, 'files')
        for phase in ('files', 'multi'):
            for field in ('passed', 'extraScreens', 'display'):
                with self.assertRaises(ValueError):
                    validate_candidate_phase(dict(data, **{field: {}}), phase)
        with self.assertRaisesRegex(ValueError, 'focused multiple backup images'):
            validate_candidate_phase(dict(data, extraScreens=dict(data['extraScreens'], unapproved={})), 'multi')
        with self.assertRaisesRegex(ValueError, 'focused multiple backup results'):
            validate_candidate_phase(dict(data, passed=data['passed'] + ['other']), 'multi')

    def test_resume_and_overlap_are_discovered_and_run_separately(self):
        from unittest.mock import Mock, patch
        from review_native import BACKUP_ROUTE, BACKUP_ROUTE_SCREENS, Review
        stub = Mock()
        stub.independent_ui.return_value = []
        with patch('review_native.simctl'), patch('review_native.verify_screens') as verify:
            Review.backups(stub)
            verify.assert_called_once()
        self.assertEqual(len(stub.xcode.call_args.args[1]), 11)
        self.assertIn(APP + '/BackupSelectionTests/testSingleSetupVerifiesOnAddAndCanRetryCreationWithoutThePickerCopy',
                      stub.xcode.call_args.args[1])
        self.assertIn(APP + '/BackupSelectionTests/testSingleSetupBindsKeyToSelectionAndDiscardsCancelledOrStaleResults',
                      stub.xcode.call_args.args[1])
        self.assertIn(APP + '/MemoryGridTests/testDocumentCaptionBelongsOnlyToTheCurrentVisibleLibraryCell',
                      stub.xcode.call_args.args[1])
        self.assertEqual(stub.independent_ui.call_args.args[0], {
            UI + '/' + UI + '/' + method for method in (
                BACKUP_ROUTE, 'testManualBackupAcrossBackground', 'testHiddenPreviewConsentEndsAtLock',
                'testPhotosImportSurvivesTerminationAtAccessPrompt', 'testPhotosStopInterruptedImportPreservesOriginal',
                'testDoubleEqualsBlocksAcrossLaunchAndNeverAuthenticates')})
        self.assertEqual(BACKUP_ROUTE_SCREENS, [
            'overlap-review', 'overlap-organization', 'overlap-complete', 'overlap-library',
            'overlap-missing', 'overlap-confirm', 'overlap-updated', 'overlap-restored',
        ])
        self.assertTrue({SEED, PROBE, HEAVY}.isdisjoint(stub.xcode.call_args.args[1]))

    def test_review_grid_includes_its_last_scroll_position(self):
        from review_native import BACKUP_SCREENS
        self.assertEqual(BACKUP_SCREENS, ['backup-layout-default', 'backup-layout-manual', 'backup-layout-end'])
        swift = (ROOT / 'Tests' / APP / 'BackupReviewLayoutTests.swift').read_text()
        self.assertIn('for mode in ["default", "manual", "end"]', swift)
        self.assertIn('attachment.name = "review-backup-layout-" + mode', swift)
        self.assertIn('grid.setContentOffset', swift)

    def test_current_reports_cannot_authorize_delivery(self):
        from review_gates import check_native, revision, source_digest
        report = dict(sha=revision(), source=source_digest(), scope='current-only',
                      passed=sorted((expected(APP) | expected(UI)) - {SEED}), phases=dict.fromkeys(PHASES))
        with self.assertRaisesRegex(ValueError, 'Missing same-device'):
            check_native(report)
        with self.assertRaisesRegex(ValueError, 'Unexpected installed candidate'):
            check_native(report, current_only=True)

    def test_all_ancillary_images_are_bound_to_the_report(self):
        import hashlib
        from review_native import verify_screens
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            group = root / 'palette-light'
            group.mkdir()
            photo = group / 'review-history.png'
            data = b'\x89PNG\r\n\x1a\nfixture'
            photo.write_bytes(data)
            result = dict(extraScreens={group.name: {photo.stem: hashlib.sha256(data).hexdigest()}})
            self.assertEqual(verify_screens(root, result), 1)
            with self.assertRaises(ValueError):
                verify_screens(root, dict(result, partialScreens=result['extraScreens']))
            partial = root / 'partial-A-dark'
            partial.mkdir()
            (partial / photo.name).write_bytes(data)
            result['partialScreens'] = {partial.name: {photo.stem: hashlib.sha256(data).hexdigest()}}
            self.assertEqual(verify_screens(root, result), 2)
            photo.write_bytes(data + b'changed')
            with self.assertRaises(ValueError):
                verify_screens(root, result)
            photo.write_bytes(data)
            (group / 'review-unknown.png').write_bytes(data)
            with self.assertRaises(ValueError):
                verify_screens(root, result)

    def test_device_regressions_require_all_library_and_calculator_results(self):
        from review_native import DEVICE_SCREENS, edit_cases, validate_candidate_phase
        app, ui = edit_cases()
        self.assertEqual((len(app), len(ui)), (13, 1))
        self.assertIn(APP + '/StudioAppearanceTests/testCameraSavesSearchExcludesRetiredLibraryTools', app)
        result = dict(runtime='com.apple.CoreSimulator.SimRuntime.iOS-26-5', defaultDevice='iPhone 17 Pro Max',
                      activityExtension=True, devices={'phone': 'iPhone 17 Pro Max'}, runs={'phone': 5},
                      passed=list(app | ui), extraScreens={'calculator-phone': {'review-' + s: '' for s in DEVICE_SCREENS},
                                                         'studio-phone': {'review-studio-accessibility': ''}})
        validate_candidate_phase(result, 'devices')
        for subset in (app, ui):
            with self.assertRaisesRegex(ValueError, 'Missing device regression'):
                validate_candidate_phase(dict(result, passed=list(subset)), 'devices')
        result['extraScreens']['studio-phone'].clear()
        with self.assertRaisesRegex(ValueError, 'Incomplete device'):
            validate_candidate_phase(result, 'devices')

    def test_studio_evidence_survives_both_phone_runtimes(self):
        from contextlib import nullcontext
        import os
        from unittest.mock import Mock, patch
        from review_native import Review, merge_screens
        review = Review.__new__(Review)
        review.device = 'disposable'
        review.phase = 'scope-test'
        review.runtime = '26-5'
        review.report = dict(devices={})
        review.fresh = lambda *args: nullcontext()
        review.xcode = Mock()
        review.record_extra = Mock()
        inventory = dict(runtimes=[dict(identifier=review.runtime)],
                         devicetypes=[dict(identifier='phone', name='iPhone 17 Pro Max')])
        with patch.dict(os.environ, CALC84_SPLIT_QA='1'), redirect_stdout(io.StringIO()), \
                patch('review_native.simctl', return_value=json.dumps(inventory)):
            review.devices()
            self.assertEqual(review.independent_ui({UI + '/' + UI + '/testStudioAccessibilityLayout'}), [])
        groups = [c.args[0] for c in review.record_extra.call_args_list if c.args[2] == ['studio-accessibility']]
        self.assertEqual(groups, ['studio-phone', 'studio-default-phone'])
        result = {}
        for group in groups:
            merge_screens(result, {'extraScreens': {group: {'review-studio-accessibility': '0' * 64}}})
        self.assertEqual(set(result['extraScreens']), set(groups))
        for key in ('captures', 'extraScreens', 'partialScreens'):
            with self.assertRaisesRegex(ValueError, 'Duplicate screenshot group'):
                merge_screens(result, {key: {'studio-phone': {'review-studio-accessibility': '0' * 64}}})

    def test_review_png_matches_actual_rotation_and_scale(self):
        import struct
        from review_native import check_capture
        def header(w, h):
            return b'\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR' + struct.pack('>II', w, h)
        for w, h, scale in ((375, 667, 2), (402, 874, 3), (440, 956, 3), (1032, 1376, 2)):
            display = {'science-tall': (w, h, scale), 'science-wide': (h, w, scale)}
            tall, wide = header(w * scale, h * scale), header(h * scale, w * scale)
            check_capture(tall, 'science-tall', display)
            check_capture(wide, 'science-wide', display)
            for bad in (tall, wide[:23], header(w * scale, w * scale), header(h * scale - 1, w * scale)):
                with self.assertRaises(ValueError):
                    check_capture(bad, 'science-wide', display)
            for wrong in ({}, display, {'science-tall': (h, w, scale)}):
                with self.assertRaises(ValueError):
                    check_capture(wide, 'science-tall', wrong)

    def test_independent_groups_keep_failure_and_run_neighbor(self):
        from contextlib import nullcontext
        import subprocess
        from unittest.mock import Mock, patch
        from review_native import Review
        for error in (SystemExit('xcode'), ValueError('capture'), subprocess.CalledProcessError(1, 'tool')):
            review = Review.__new__(Review)
            review.device = 'disposable'
            review.fresh = nullcontext
            review.xcode = Mock(side_effect=[error, None])
            with patch('review_native.simctl'), redirect_stdout(io.StringIO()):
                failed = review.independent_ui({'UI/UI/testFirst', 'UI/UI/testSecond'})
            self.assertEqual(failed, ['testFirst'])
            self.assertEqual([c.args[0] for c in review.xcode.call_args_list], ['testFirst', 'testSecond'])

    def test_priority_paths_run_first_without_losing_independent_neighbors(self):
        from contextlib import nullcontext
        from unittest.mock import Mock
        from review_native import Review, PASSWORD_ROUTE
        priorities = {
            'setup': [PASSWORD_ROUTE, 'testSetupKeyboardAndValidationAtLargeText', 'testSetupKeyboardAndValidation'],
            'journey': ['journey', 'testHiddenPreviewConsentEndsAtLock'],
        }
        with patch.dict(os.environ, CALC84_SPLIT_QA='1', CALC84_SINGLE_RUNTIME='1'), \
                patch('review_native.simctl'), patch('review_native.time.sleep'), redirect_stdout(io.StringIO()):
            for phase, prefix in priorities.items():
                with self.subTest(phase=phase):
                    session = Review.__new__(Review)
                    session.phase, session.device = phase, 'disposable'
                    session.fresh = Mock(side_effect=nullcontext)
                    session.navigation = Mock()
                    session.product_path = Mock(return_value='sample.app')
                    session.record_extra = Mock()
                    independent = setup_cases(phase)
                    planned = independent | ({JOURNEY} if phase == 'journey' else set())
                    # Even when the first check fails, schedule every remaining
                    # journey once and fail the phase at the end.
                    session.xcode = Mock(side_effect=[ValueError('fixture')] + [None] * (len(planned) - 1))
                    with self.assertRaisesRegex(ValueError, 'Failed .*' + prefix[0]):
                        getattr(session, phase)()
                    calls = session.xcode.call_args_list
                    self.assertEqual([c.args[0] for c in calls[:len(prefix)]], prefix)
                    self.assertCountEqual([m for c in calls for m in c.args[1]], planned)
                    self.assertEqual(session.fresh.call_count, len(independent))
                    self.assertEqual(session.navigation.call_count, int(phase == 'setup'))

    def test_viewer_keeps_synthetic_scopes_separate(self):
        from contextlib import nullcontext
        from unittest.mock import Mock, call, patch
        from review_native import Review
        review = Review.__new__(Review)
        review.device, review.report = 'disposable', {}
        review.fresh = nullcontext
        review.xcode = Mock(side_effect=[None, 'light', 'dark'])
        review.record_extra = Mock()
        review.independent_ui = Mock(return_value=[])
        review.navigation = Mock()
        with patch('review_native.simctl'), patch('review_native.verify_screens') as verify:
            review.viewer()
            verify.assert_called_once()
        review.navigation.assert_called_once()
        review.independent_ui.assert_called_once_with({UI + '/' + UI + '/testHiddenPreviewConsentEndsAtLock'})
        self.assertEqual(review.xcode.call_args_list[1:],
                         [call('viewer-light', {REVIEW}), call('viewer-dark', {REVIEW})])
        self.assertEqual(review.record_extra.call_args_list,
                         [call('viewer-' + m, m, ['viewer', 'details', 'metadata']) for m in ('light', 'dark')])
        review.xcode = Mock(side_effect=[None, ValueError('light'), 'dark'])
        with patch('review_native.simctl'), self.assertRaisesRegex(ValueError, 'viewer-light'):
            review.viewer()
        self.assertEqual(review.xcode.call_args_list[-1], call('viewer-dark', {REVIEW}))
        self.assertEqual(review.navigation.call_count, 2)

    def test_focused_calculator_evidence(self):
        from review_native import ROTATION_METHODS, ROTATION_SCREENS, check_rotation
        self.assertEqual(len(ROTATION_METHODS), 6)
        self.assertLessEqual(ROTATION_METHODS, expected(UI))
        self.assertEqual(set(ROTATION_SCREENS), {'basic-tall', 'basic-wide', 'science-tall', 'science-wide',
                                                 'scientific', 'scientific-wide', 'history'})
        images = {'review-' + state: '0' * 64 for state in ROTATION_SCREENS}
        display = {s: [956, 440, 3] if s.endswith('-wide') else [440, 956, 3] for s in ROTATION_SCREENS}
        report = dict(passed=sorted(ROTATION_METHODS), runs={'rotation': 6}, activityExtension=True,
                      history={'rotation': 'QA_HISTORY 440x956 top=464'},
                      display={'rotation': display}, extraScreens={'rotation': images})
        check_rotation(report)
        for change in (dict(passed=report['passed'][:-1]), dict(runs={'rotation': 5}),
                       dict(history={}), dict(activityExtension=False),
                       dict(extraScreens={'rotation': {}})):
            with self.assertRaises(ValueError):
                check_rotation(dict(report, **change))
        for wrong in ([402, 874, 3], [874, 402, 2], [402, 402, 3]):
            display['basic-wide'] = wrong
            with self.assertRaises(ValueError):
                check_rotation(report)

    def test_candidate_uses_only_the_reference_phone(self):
        import os
        from unittest.mock import patch
        from review_native import device_choices
        from review_gates import check_devices
        candidate = (ROOT / '.github/workflows/candidate.yml').read_text()
        self.assertIn("CALC84_SPLIT_QA: '1'", candidate)
        self.assertIn("CALC84_SINGLE_RUNTIME: '1'", candidate)
        self.assertIn('max-parallel: 4', candidate)
        self.assertIn('fail-fast: false', candidate)
        self.assertEqual([line.strip() for line in candidate.splitlines() if line.strip().startswith('- {phase:')], [
            '- {phase: setup, second: appearance, host: macos-15}',
            '- {phase: journey, second: designs, host: macos-26}',
            '- {phase: walkthrough, second: devices, host: macos-26}',
            '- {phase: media, second: multi, host: macos-15}',
        ])
        self.assertIn('com.apple.CoreSimulator.SimRuntime.iOS-26-2', candidate)
        self.assertNotIn('26-5', candidate)
        self.assertNotIn('26.5', candidate)
        focused = (ROOT / '.github/workflows/calculator.yml').read_text()
        self.assertIn('--phase rotation', focused)
        self.assertNotIn('device layouts', focused)
        for context in ({}, {'GITHUB_REF': 'refs/heads/codex/calc84-finish-41'},
                        {'CALC84_SPLIT_QA': '1', 'GITHUB_REF': 'refs/heads/review/native-36'}):
            with patch.dict(os.environ, context, clear=True):
                self.assertEqual(device_choices(), {'phone': ['iPhone 17 Pro Max']})
        phone = {'phone': 'iPhone 17 Pro Max'}
        check_devices(phone, current_only=True)
        for other in ({}, {'phone': 'iPhone 17 Pro'}, dict(phone, tablet='iPad')):
            with self.assertRaises(ValueError):
                check_devices(other, current_only=True)
        with self.assertRaises(ValueError):
            check_devices(phone, current_only=False)
        with patch.dict(os.environ, CALC84_SPLIT_QA='0', GITHUB_REF='refs/heads/review/native-36'):
            self.assertEqual(set(device_choices()), {'compact', 'large', 'tablet'})

    def test_device_project_contains_production_targets_only(self):
        import runpy
        import shutil
        import sys
        from unittest.mock import patch
        with tempfile.TemporaryDirectory() as tmp:
            # Exercise the same symlinked temp-root setup as macOS /var.
            root = Path(tmp) / 'workspace'
            actual = Path(tmp) / 'project'
            actual.mkdir()
            root.symlink_to(actual, target_is_directory=True)
            script = root / 'Scripts/prepare_simulator.py'
            script.parent.mkdir()
            shutil.copyfile(ROOT / 'Scripts' / script.name, script)
            for name in ('Package.swift', 'Sources', 'AppIcon.png', 'Activity', 'Icons'):
                (root / name).symlink_to(ROOT / name)
            with patch.object(sys, 'argv', [str(script), '--device-project']), \
                    patch('prepare_math.build_math') as build, patch('subprocess.run') as command, \
                    self.assertRaises(SystemExit) as stopped:
                runpy.run_path(str(script))
            self.assertEqual(stopped.exception.code, 0)
            command.assert_called_once()
            self.assertEqual(command.call_args.args[0][:2], ['xcodegen', 'generate'])
            output = root / '.build/device'
            build.assert_called_once_with((output / 'Engine').resolve(strict=True), 'aarch64-apple-ios')
            spec = json.loads((output / 'project.json').read_text())
            self.assertEqual(set(spec['targets']), {'Calc84', 'CalculatorActivity'})
            self.assertIn({'target': 'CalculatorActivity', 'embed': True}, spec['targets']['Calc84']['dependencies'])
            self.assertEqual(spec['settings']['base']['CODE_SIGNING_ALLOWED'], 'NO')
            self.assertEqual(spec['settings']['base']['SDKROOT'], 'iphoneos')
            self.assertEqual(spec['options']['defaultConfig'], 'Release')
            self.assertNotIn('.testTarget(', (output / 'Engine/Package.swift').read_text())
            self.assertTrue((output / 'AppAssets/Resources/Calc84Icon.png').is_file())
            self.assertFalse((output / 'Picker').exists())

    def test_current_ios_review_scope(self):
        workflow = (ROOT / '.github/workflows/ipa.yml').read_text()
        self.assertNotIn('matrix.runtime', workflow)
        self.assertNotIn('needs: [core, older', workflow)
        self.assertNotIn('upgrade', PHASES)
        self.assertEqual(set(PHASES), {'media', 'setup', 'journey', 'designs', 'devices'})
        candidate = (ROOT / '.github/workflows/candidate.yml').read_text()
        for token in ('upgrade30', 'upgrade40', 'reference41', 'build_ipa', '--ipa', 'secrets.', 'contents: write'):
            self.assertNotIn(token, candidate)
        self.assertIn('contents: read', candidate)

    def test_review_upload_allowlist(self):
        review = (ROOT / '.github/workflows/ipa.yml').read_text()
        self.assertIn('review/native-36', review)
        self.assertIn('Scripts/seal_ipa.py', review)
        self.assertIn('Scripts/verify_release.py --ipa', review)
        self.assertIn('phase: [' + ', '.join(PHASES) + ']', review)
        self.assertNotIn('Releases/', review)
        self.assertNotIn('contents: write', review)
        allowed = {'.build/review/' + chr(36) + '{{ matrix.phase }}.json',
                   '.build/review/screens/*/review-*.png', '.build/review/native-review.json',
                   '.build/sealed/Calc84.ipa.enc', '.build/sealed/summary.json'}
        lines = review.splitlines()
        selected = set()
        for i, line in enumerate(lines):
            if 'uses: actions/upload-artifact' not in line:
                continue
            for j in range(i + 1, len(lines)):
                key = lines[j].strip()
                if not key.startswith('path:'):
                    continue
                item = key.removeprefix('path:').strip()
                if item == '|':
                    for value in lines[j + 1:]:
                        if not value.startswith('            '):
                            break
                        selected.add(value.strip())
                else:
                    selected.add(item)
                break
        self.assertEqual(allowed, selected)


if __name__ == '__main__':
    unittest.main()
