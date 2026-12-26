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
import subprocess
import sys
import time

from review_gates import (APP, SOURCE_30, BASE, ORIGINAL, HEAVY, PHASES, PROBE, REVIEW, ROOT, SCREEN_NAMES, SEED, UI,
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


def export_screens(folder, target, approved=SCREEN_NAMES):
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
            hashes[name] = hashlib.sha256(final.read_bytes()).hexdigest()
    require(hashes, 'No approved screenshots')
    return hashes


# Keep the original delivery gate for build 30. Candidate QA also checks 40 independently.
JOURNEY_UPDATES = {'30': SOURCE_30}
# A test-only fixture compares the candidate with the build 41 calculator.
SOURCE_41 = 'b11e3debabde2ba97ac62717c5d00c378d18357e'
DIGEST_41 = 'd43bd7ceaa30ff9c7af15ed8ec023c2a80a1e58c88cb4197f7a529bdabf813b4'
DEVICE_SCREENS = ['basic-tall', 'basic-wide', 'science-tall', 'science-wide']
PALETTE = ['palette-' + name for name in
           'bloom glacier alpine afterhours ion ember porcelain blueprint sand petal'.split()] + ['history']
SOURCE_40 = '07aaf8551af6c9144d4c19e477b613c485b96e4b'
DIRECT = {
    '32': '4ec5ca71ae8951b5d1460ae0e9154684359ae468',
    '33': 'f6ebe18c66dbb01567a29a008c85433ac5652c33',
    '34': 'bc254cc2ceea15017965c3fad3aae6fb066c31e4',
    '35': '77f70afb7adceb53566e1c9869aa8a8508264fb3',
    '36': 'afba352db6e3b73790c9b4375f17638bd04b2f39',
    '37': ORIGINAL,
}


def baseline_project(build=None):
    """Prepare the unmodified app from the pinned public revision with candidate tests only."""
    ref = (DIRECT | JOURNEY_UPDATES | {'40': SOURCE_40, '41': SOURCE_41})[build] if build else BASE
    old = ROOT / ('.build/before' + (build or ''))
    old.mkdir()
    def git(*args):
        return subprocess.check_output(['git', *args], cwd=old, text=True).strip()
    git('init', '-q')
    git('fetch', '--depth=1', 'https://github.com/N3moStudio/Calc84.git', ref)
    git('checkout', '--detach', '-q', 'FETCH_HEAD')
    require(git('rev-parse', 'HEAD') == ref, 'Wrong baseline revision')
    (old / 'Vendor').symlink_to(ROOT / 'Vendor', target_is_directory=True)
    product = json.loads((old / 'Brand.json').read_text())['productName']
    if build == '41':
        require(product == 'Calc84' and source_digest(old) == DIGEST_41, 'Unexpected comparison source')
        helper = Path('Tests') / UI / 'ReviewScreenshots.swift'
        marker = '// Matched calculator captures'
        captures = (ROOT / helper).read_text().split(marker)
        require(len(captures) == 2, 'Missing calculator fixture')
        (old / helper).with_name('PaletteJourney.swift').write_text('import XCTest\n' + captures[1])
        subprocess.run([sys.executable, 'Scripts/prepare_simulator.py', '--build-only'], cwd=old, check=True)
        require(not git('diff', '--name-only'), 'Changed comparison app')
        return product, old / '.build/simulator'
    seed = 'UpgradeContinuityTests.swift'
    test = (ROOT / 'Tests' / APP / seed).read_text()
    if build in ('37', '38', '39', '40'):
        require(test.count(', backupCodeEnabled: true') == 1, 'Review fixture enrollment adaptation')
        # The shared-code enrollment parameter was removed in 37. Only change the fixture.
        test = test.replace(', backupCodeEnabled: true', '')
    if build == '30':
        # Use this older build's actual second destination in the synthetic seed.
        # Reading it back must not transfer its choices to the new destination.
        require(test.count('provider: .koofr') == 1, 'Unexpected fixture policy count')
        test = test.replace('provider: .koofr', 'provider: .blomp')
    if build == '37':
        review = old / 'Tests' / UI / 'ReviewScreenshots.swift'
        # Repeat the same rotation sequence against the original app, using its own controls.
        sequence = (ROOT / 'Tests' / UI / review.name).read_text().split(
            '// Scientific comparison begins')[1].split('// Scientific comparison ends')[0]
        anchor = 'try recordReview("review-calculator")'
        original = review.read_text().replace('#if !CALC84_BASELINE', '#if targetEnvironment(simulator)')
        require(original.count(anchor) == 1, 'Missing original calculator capture')
        start = 'app.terminate()\n        openDisposableLibrary()'
        require(original.count(start) == 1, 'Missing original setup')
        original = original.replace(start, 'startReviewLibrary()')
        review.write_text(original.replace(anchor, anchor + sequence.rstrip()))
        helper = 'CalculatorRotation.swift'
        shutil.copyfile(ROOT / 'Tests' / UI / helper, review.parent / helper)
    (old / 'Tests' / (product + 'AppTests') / seed).write_text(
        test.replace('@testable import Calc84', '@testable import ' + product))
    if build:
        if build == '30':
            require(json.loads((old / 'Brand.json').read_text())['build'] == build, 'Wrong old build')
            env = dict(os.environ)
            env[product.upper() + '_SIMULATOR_RUNTIME'] = env['CALC84_SIMULATOR_RUNTIME']
            subprocess.run([sys.executable, 'Scripts/prepare_simulator.py'], cwd=old, env=env, check=True)
            path = old / '.build/simulator'
            simctl('delete', (path / 'device-id.txt').read_text().strip())
            require(not git('diff', '--name-only', '--', 'Sources', 'Brand.json'), 'Old sources changed')
            return product, path
        require(product == 'Calc84' and json.loads((old / 'Brand.json').read_text())['build'] == build,
                'Wrong source build')
        # Only the test target is instrumented. Keep this version's application and storage code.
        subprocess.run([sys.executable, 'Scripts/prepare_simulator.py', '--build-only'], cwd=old, check=True)
        require(not git('diff', '--name-only', '--', 'Sources', 'Brand.json'), 'Previous sources changed')
        return product, old / '.build/simulator'
    review = (ROOT / 'Tests' / UI / 'ReviewScreenshots.swift').read_text()
    with (old / 'Tests' / (product + 'UITests') / (product + 'UITests.swift')).open('a') as file:
        file.write('\n' + review.replace(UI, product + 'UITests') + '\n')
    # Only the XCTest resource uses this file in the baseline project.
    # Both pickers must see the same sample without changing the old app.
    original_generator = (old / 'Scripts/prepare_simulator.py').read_text()
    require(original_generator.count('AppIcon.png') == 1 and
            'AppIcon.png' in original_generator.split("bundle.ui-testing", 1)[-1],
            'Unexpected baseline fixture placement')
    shutil.copyfile(ROOT / 'Icons/Classic.png', old / 'AppIcon.png')
    # Use the same test-only Photos adapter for both generations. The app, data
    # model and encrypted container are the original files at the pinned commit.
    directory = old / 'Tests' / (product + 'UITests')
    shutil.copyfile(ROOT / 'Tests' / UI / 'PickerScreenshot.swift', directory / 'PickerScreenshot.swift')
    harness = directory / (product + 'UITests.swift')
    original = harness.read_text()
    current = (ROOT / 'Tests' / UI / (UI + '.swift')).read_text()
    begin, end = 'func selectSeededPhoto()', 'func back()'
    require(original.count(begin) == current.count(begin) == 1, 'Missing Photos adapter')
    updated = current[current.index(begin):current.index(end)].replace(UI, product + 'UITests')
    harness.write_text(original[:original.index(begin)] + updated + original[original.index(end):])
    env = dict(os.environ)
    env[product.upper() + '_SIMULATOR_RUNTIME'] = env['CALC84_SIMULATOR_RUNTIME']
    subprocess.run([sys.executable, 'Scripts/prepare_simulator.py'], cwd=old, env=env, check=True)
    path = old / '.build/simulator'
    simctl('delete', (path / 'device-id.txt').read_text().strip())
    return product, path


class Review:
    def __init__(self, phase):
        self.phase = phase
        self.device = '' if phase == 'compile' else (SIM / 'device-id.txt').read_text().strip()
        self.runtime = os.environ['CALC84_SIMULATOR_RUNTIME']
        self.path, self.product = SIM, 'Calc84'
        self.report = dict(phase=phase, sha=revision(), source=source_digest(), runtime=self.runtime,
                           passed=[], runs={}, captures={}, devices={}, locale='en_US',
                           defaultDevice='iPhone 17 Pro',
                           xcode=subprocess.check_output(['xcodebuild', '-version'], text=True).strip())

    @contextmanager
    def fresh(self, device_type='com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro'):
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
        if self.product != 'Calc84' or name.startswith('build-before-'):
            flags = '$(inherited) DEBUG CALC84_BASELINE'
            if name in ('build-before-39', 'build-before-40'):
                flags += ' CALC84_LOCK_SEED'
            command.append('SWIFT_ACTIVE_COMPILATION_CONDITIONS=' + flags)
        if name == 'build-reference41':
            command.append('SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) DEBUG CALC84_COMPARISON')
        if not building:
            command.extend(['-testLanguage', 'en', '-testRegion', 'US'])
            require(methods, 'Empty test selection')
            result = self.path / (name + '.xcresult')
            command.extend(['-resultBundlePath', result])
            command.extend('-only-testing:' + m for m in sorted(methods))
        env = dict(os.environ)
        if motion:
            env['TEST_RUNNER_CALC84_MOTION_QA'] = '1'
        print('Running', name, flush=True)
        logfile = self.path / (name + '.log')
        with logfile.open('wb') as stream:
            process = subprocess.run(command, env=env, stdout=stream, stderr=subprocess.STDOUT)
        log = logfile.read_text(errors='replace')
        for state, width, height, scale in re.findall(r'QA_SCREEN ([a-z-]+) (\d{2,4}) (\d{2,4}) ([123])\b', log):
            if (state in PALETTE + DEVICE_SCREENS or 'review-' + state in SCREEN_NAMES or state in {
                    'emergency', 'albums', 'search', 'scientific', 'scientific-wide', 'consent', 'concealed',
                    'delete', 'protected', 'permanent', 'lock', 'icons', 'studio-accessibility', 'size-ultra',
                    'size-extra-compact', 'size-compact', 'size-small', 'size-standard', 'size-large', 'size-largest',
                    'sand', 'alpine', 'petal', 'folder', 'reminders', 'help', 'copies', 'access', 'replace', 'about'}):
                self.report.setdefault('display', {}).setdefault(name, {})[state] = [int(width), int(height), int(scale)]
        for rotation in re.findall(r'QA_ROTATION \d{2,4}x\d{2,4} layout=(?:true|false) equals=(?:true|false)', log):
            self.report.setdefault('rotation', {}).setdefault(name, []).append(rotation)
            print(rotation, flush=True)
        if motion:
            self.report['reduceTransparency'] = ('enabled' if 'QA_OPAQUE_ACTIVE' in log else
                                                 'disabled' if 'QA_OPAQUE_INACTIVE' in log else 'unverified')
        for marker in ('QA_RETURN_LOCKED', 'QA_RETURN_REVIEW'):
            if marker in log:
                print(marker, flush=True)
        if process.returncode:
            diagnostics(log)
            if methods:
                # Keep the first failure, including independent neighbors that
                # completed. These never contribute to the passing phase gate.
                observed = passed_cases(log)
                self.report.setdefault('partialMethods', {})[name] = sorted(
                    method for method in methods if method.split('/', 1)[1] in observed)
            if not building and result.is_dir():
                self.preserve_partial(name, result)
            if name == 'calculator':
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
                if name == 'build' and os.getenv('CALC84_SPLIT_QA') == '1':
                    # Independent phases share the same generated candidate project.
                    # Stop before a second compile if the first build itself failed.
                    (SIM / 'compile-failed').write_text('failed')
                for msg in re.findall(r'([\w.-]+\.swift:\d+:\d+: error: [^\n]{1,200})', log)[:20]:
                    print(msg, flush=True)
            raise SystemExit('Xcode failed during ' + name)
        if building:
            app = self.product_path(self.product)
            require(plistlib.loads((app / 'Info.plist').read_bytes())['CFBundleIdentifier'] == BUNDLE,
                    'Simulator app identifier mismatch')
            if not name.startswith('build-before-') and self.product == 'Calc84' and self.phase != 'reference41':
                extension = app / 'PlugIns/CalculatorActivity.appex'
                widget = plistlib.loads((extension / 'Info.plist').read_bytes())
                require(widget['CFBundleIdentifier'] == BUNDLE + '.activity' and
                        widget['NSExtension']['NSExtensionPointIdentifier'] == 'com.apple.widgetkit-extension'
                        and (extension / widget['CFBundleExecutable']).is_file(), 'Missing activity extension')
                marks = list((ROOT / 'Activity/Marks').glob('*.png'))
                require(len(marks) == 7, 'Expected all seven activity marks')
                for mark in marks:
                    require((extension / mark.name).is_file(), 'Missing activity artwork')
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
        if self.product == 'Calc84' and not name.startswith(('seed-', 'original-')):
            self.report['passed'].extend(sorted(methods))
        print(name, 'passed', len(methods), flush=True)
        if self.phase == 'compatibility' and name == 'calculator':
            self.xcode('scientific', {UI + '/' + UI + '/testCalculatorScientificFunctionsAndLandscape'})
            # Independently verify the installed catalog and UIKit support state.
            self.xcode('icon-catalog', {APP + '/StudioAppearanceTests/testInstalledIconCatalogAndPreviews'})
            self.xcode('icon-switch', {UI + '/' + UI + '/testStudioIconSelectionAndRelaunch'})
            # The older-runtime matrix also checks the previous app, then upgrades
            # this same simulator to the latest available iOS runtime.
            simctl('shutdown', self.device)
            with self.fresh('com.apple.CoreSimulator.SimDeviceType.iPhone-15'):
                self.direct_update('36')
                self.runtime_update()
        return result

    def runtime_update(self):
        available = json.loads(simctl('list', 'runtimes', '--json'))['runtimes']
        versions = {tuple(map(int, r['version'].split('.'))): r['identifier'] for r in available
                    if r['isAvailable'] and '.iOS-' in r['identifier']}
        previous = next(v for v, name in versions.items() if name == self.runtime)
        if max(versions) <= previous:
            print('Runtime update unavailable: no later iOS installed', flush=True)
            return
        target = versions[max(versions)]
        simctl('shutdown', self.device)
        changed = subprocess.run(['xcrun', 'simctl', 'upgrade', self.device, target],
                                 stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        if changed.returncode:
            print('Host does not support this simulator update', self.runtime, target, changed.returncode, flush=True)
            return
        boot(self.device)
        devices = json.loads(simctl('list', 'devices', '--json'))['devices']
        require(any(d['udid'] == self.device for d in devices.get(target, [])), 'Update not applied')
        self.check_opt_outs('after runtime update')
        self.xcode('after-ios-update', {SEED})
        print('Same simulator retained original library after iOS update', self.runtime, target, flush=True)

    def direct_update(self, build):
        def witness():
            # An install can move a container. Check its persistent content, never
            # rely on a hard-coded sandbox path or publish a simulator identifier.
            directory = Path(simctl('get_app_container', self.device, BUNDLE, 'data'))
            file = directory / 'Library/Application Support/UpgradeWitness/snapshot.json'
            require(file.is_file() and file.stat().st_size > 0, 'Missing original data container witness')
            return hashlib.sha256(file.read_bytes()).digest()

        old = baseline_project(build)
        self.product, self.path = old
        self.xcode('build-before-' + build)
        if build == '37':
            # Fresh capture devices keep review images independent of the upgrade seed.
            simctl('shutdown', self.device)
            self.capture('original')
            boot(self.device)
        self.xcode('seed-' + build, {self.product + 'AppTests/UpgradeContinuityTests/testWriteSeed'})
        def installed(version):
            directory = Path(simctl('get_app_container', self.device, BUNDLE, 'app'))
            info = plistlib.loads((directory / 'Info.plist').read_bytes())
            require(info['CFBundleVersion'] == version and info['CFBundleIdentifier'] == BUNDLE,
                    'Installed version mismatch')
            return directory, info
        installed(build)
        original = witness()
        self.check_opt_outs('before ' + build)
        self.product, self.path = 'Calc84', SIM
        simctl('install', self.device, self.product_path(self.product))
        directory, info = installed(json.loads((ROOT / 'Brand.json').read_text())['build'])
        require(directory.name == 'Calc84.app' and info['CFBundleDisplayName'] == 'Calc84'
                and info['CFBundleExecutable'] == 'Calc84' and (directory / 'AppIcon.png').is_file(),
                'Installed candidate identity or icon differs')
        self.report['installed'] = dict(name=info['CFBundleDisplayName'], build=info['CFBundleVersion'])
        require(witness() == original, 'Data container changed on install')
        self.check_opt_outs('installed over ' + build)
        self.xcode('read-' + build, {SEED})
        require(witness() == original, 'Data container changed on launch')
        self.report['sameContainer'] = True
        self.check_opt_outs('reopened ' + build)
        if build in JOURNEY_UPDATES:
            self.report.setdefault('journeyUpdates', {})[build] = JOURNEY_UPDATES[build]
        else:
            self.report.setdefault('directUpdates', {})[build] = SOURCE_40 if build == '40' else DIRECT[build]
        print('Verified photo, movie, document, deleted item, personal code and archives from', build, flush=True)
        shutil.rmtree(old[1] / 'DerivedData')

    def preserve_partial(self, name, result):
        # Keep only explicitly named, guarded synthetic captures completed before
        # a subsequent failure. Never classify an incomplete group as a pass.
        approved = set()
        if re.fullmatch(r'[AB]-(light|dark)(-reboot)?', name):
            approved = SCREEN_NAMES | {'review-scientific', 'review-scientific-wide'}
        elif name in ('compact', 'large', 'tablet'):
            approved = {'review-' + state for state in DEVICE_SCREENS}
        elif name == 'testDoubleEqualsBlocksAcrossLaunchAndNeverAuthenticates':
            approved = {'review-emergency'}
        elif name == 'testHiddenPreviewConsentEndsAtLock':
            approved = {'review-concealed', 'review-consent'}
        elif name == 'journey':
            approved = {'review-delete', 'review-protected', 'review-permanent', 'review-lock'}
        elif re.fullmatch(r'(palette|reference)-(light|dark)', name):
            approved = {'review-' + state for state in PALETTE}
        if not approved:
            return
        folder = self.path / (name + '-partial')
        group = 'partial-' + name
        try:
            subprocess.run(['xcrun', 'xcresulttool', 'export', 'attachments', '--path', result,
                            '--output-path', folder], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
            hashes = export_screens(folder, OUT / 'screens' / group, approved)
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
        hashes = export_screens(folder, OUT / 'screens' / name, approved)
        require(set(hashes) == approved, 'Missing review pictures for ' + name)
        self.report.setdefault('extraScreens', {})[name] = hashes
        print('Recorded', name, len(hashes), 'synthetic PNGs', flush=True)

    def capture(self, variant, modes=('light', 'dark')):
        for mode in modes:
            name = variant + '-' + mode
            try:
                with self.fresh():
                    simctl('ui', self.device, 'appearance', mode)
                    simctl('shutdown', self.device)
                    boot(self.device)
                    time.sleep(5)
                    simctl('addmedia', self.device, ROOT / 'Icons/Classic.png')
                    methods = {REVIEW.replace(UI, self.product + 'UITests')}
                    if variant in ('A', 'B'):
                        methods.add(REVIEW_WIDE)
                    # Run each method once. XCTest can still reach Details when
                    # its independent rotation test fails, and vice versa.
                    result = self.xcode(name, methods)
                folder = self.path / (name + '-raw')
                subprocess.run(['xcrun', 'xcresulttool', 'export', 'attachments', '--path', result,
                                '--output-path', folder], stdout=subprocess.DEVNULL, check=True)
                hashes = export_screens(folder, OUT / 'screens' / name)
                require(set(hashes) == SCREEN_NAMES, 'Missing review screens ' +
                        ', '.join(sorted(SCREEN_NAMES - set(hashes))))
                self.report['captures'][name] = hashes
                if variant in ('A', 'B', 'original'):
                    self.record_extra('calculator-' + name, result, ['scientific', 'scientific-wide'])
                print('Recorded', name, len(hashes), 'approved PNGs', flush=True)
            except SystemExit:
                if variant not in ('A', 'B'):
                    raise
                self.report.setdefault('failedDesigns', []).append(name)
                print('Failed independent design check', name, flush=True)

    def check_opt_outs(self, stage):
        container = Path(simctl('get_app_container', self.device, BUNDLE, 'data'))
        path = container / 'Library/Preferences' / (BUNDLE + '.plist')
        deadline = time.monotonic() + 20
        while True:
            try:
                prefs = plistlib.loads(path.read_bytes())
            except (OSError, plistlib.InvalidFileException):
                prefs = {}
            if all(prefs.get(key) is False for key in ('cloudUseCellular', 'privateBackupReminders')):
                self.report.setdefault('optOutChecks', []).append(stage)
                return
            require(time.monotonic() < deadline, 'Seeded opt-outs missing ' + stage)
            time.sleep(0.25)

    def upgrade(self):
        for build in reversed(DIRECT):
            with self.fresh():
                self.direct_update(build)
        baseline = baseline_project()
        self.product, self.path = baseline
        self.xcode('build-before')
        boot(self.device)
        self.xcode('seed', {self.product + 'AppTests/UpgradeContinuityTests/testWriteSeed'})
        self.product, self.path = 'Calc84', SIM
        self.check_opt_outs('before install')
        # Never uninstall, erase, reset privacy, or change device between the two runs.
        simctl('install', self.device, self.product_path(self.product))
        installed = Path(simctl('get_app_container', self.device, BUNDLE, 'app'))
        info = plistlib.loads((installed / 'Info.plist').read_bytes())
        require(installed.name == 'Calc84.app' and info['CFBundleDisplayName'] == 'Calc84'
                and info['CFBundleExecutable'] == 'Calc84' and info['CFBundleIdentifier'] == BUNDLE
                and info['CFBundleVersion'] == json.loads((ROOT / 'Brand.json').read_text())['build'],
                'Installed app identity differs from the candidate')
        require((installed / 'AppIcon.png').is_file(), 'Missing installed icon')
        self.report['installed'] = dict(name=info['CFBundleDisplayName'], build=info['CFBundleVersion'])
        self.check_opt_outs('after install')
        self.xcode('read', {SEED})
        self.check_opt_outs('after launch')
        self.report.update(baseline=BASE, upgraded=['testWriteSeed', 'testReadSeed'])
        simctl('shutdown', self.device)
        self.product, self.path = baseline
        self.capture('before')

    def details(self):
        self.capture('A', ('dark', 'light'))
        require(not self.report.get('failedDesigns'), 'Incomplete detail comparisons')

    def upgrade30(self):
        self.direct_update('30')

    def upgrade40(self):
        self.direct_update('40')

    def designs(self):
        self.capture('A')
        subprocess.run([sys.executable, 'Scripts/prepare_simulator.py', '--variant', 'B', '--build-only'],
                       check=True)
        self.path = ROOT / '.build/simulator-B'
        self.xcode('build-B')
        self.capture('B')
        require(not self.report.get('failedDesigns'), 'Incomplete design comparisons')

    def reference41(self):
        self.product, self.path = baseline_project('41')
        self.xcode('build-reference41')
        self.report.update(reference=SOURCE_41, referenceSource=DIGEST_41)
        self.palettes()

    def palettes(self):
        failed = []
        for mode in ('light', 'dark'):
            with self.fresh():
                simctl('ui', self.device, 'appearance', mode)
                name = ('reference-' if self.phase == 'reference41' else 'palette-') + mode
                try:
                    result = self.xcode(name, {UI + '/' + UI + '/testCompactPalettesAndSizing'})
                    self.record_extra(name, result, PALETTE)
                except SystemExit:
                    failed.append(name)
        require(not failed, 'Failed palette checks ' + ', '.join(failed))

    def denial(self):
        simctl('addmedia', self.device, ROOT / 'Icons/Classic.png')
        self.xcode('denial', {UI + '/' + UI + '/testOriginalDeletionDenial'})

    def focused(self):
        tests = {case for case in expected(APP) if '/MemoryGridTests/' in case or '/ActivityPrivacyTests/' in case or
                 case.endswith('/testInactiveSceneImmediatelyRevokesAccessWithoutBackgrounding')}
        tests.update(UI + '/' + UI + '/' + case for case in (
            'testCalculatorBasicAndScientificKeySizes', 'testCalculatorAcceptsOffCenterAndRapidKeypadTaps',
            'testCalculatorShortTapEvaluatesWhileHoldPreservesAnOrdinaryExpression',
            'testCalculatorRepeatedEqualsChainsFromTheResultAndDigitsStartFresh'))
        failures = []
        try:
            self.xcode('focused', tests)
        except SystemExit:
            failures.append('focused')
        simctl('shutdown', self.device)
        for name in ('testOriginalDeletionDenial', 'testHiddenPreviewConsentEndsAtLock',
                     'testDoubleEqualsBlocksAcrossLaunchAndNeverAuthenticates',
                     'testSettingsAndRecoveryMenusReturnWithoutChangingTheLibrary', 'testSetupKeyboardAndValidation'):
            with self.fresh():
                simctl('addmedia', self.device, ROOT / 'Icons/Classic.png')
                try:
                    result = self.xcode(name, {UI + '/' + UI + '/' + name})
                    if name == 'testHiddenPreviewConsentEndsAtLock':
                        self.record_extra('hidden', result, ['concealed', 'consent'])
                except SystemExit:
                    failures.append(name)
        require(not failures, 'Failed UI checks ' + ', '.join(failures))

    def journey(self):
        simctl('launch', self.device, 'com.apple.DocumentsApp')
        simctl('addmedia', self.device, ROOT / 'Icons/Classic.png')
        simctl('install', self.device, self.product_path('FilesSampleExporter'))
        result = self.xcode('journey', {JOURNEY})
        self.record_extra('safeguards', result, ['delete', 'protected', 'permanent', 'lock'])
        simctl('shutdown', self.device)
        if os.getenv('CALC84_SPLIT_QA') == '1':
            return  # This workflow validates both independent update reports during collection.
        for build in JOURNEY_UPDATES:
            with self.fresh():
                self.direct_update(build)

    def setup(self):
        remaining = expected(UI) - {REVIEW, REVIEW_WIDE, JOURNEY, PHOTO, MOTION}
        if os.getenv('CALC84_SPLIT_QA') == '1':
            remaining.remove(UI + '/' + UI + '/testCompactPalettesAndSizing')
        # Calculator methods launch a new locked process per test. They don't set up a
        # library. Reserve a separate device for each destructive or setup journey.
        keypad = {method for method in remaining if method.rsplit('/', 1)[1].startswith('testCalculator')}
        require(keypad, 'Missing calculator journeys')
        failed = []

        @contextmanager
        def independent(label):
            # Never mask a failure. Finish unrelated journeys on their own clean
            # simulators so the report identifies all of the work still needed.
            try:
                with self.fresh():
                    yield
            except SystemExit:
                failed.append(label)
                print('Failed independent UI check', label, flush=True)

        with independent('calculator'):
            self.xcode('calculator', keypad)
        # Keep the independent preference journeys first so a later form error
        # cannot hide the UI state or icon results in the summary.
        for method in sorted(remaining - keypad, key=lambda m: ('/testStudio' not in m, m)):
            with independent(method.rsplit('/', 1)[1]):
                simctl('addmedia', self.device, ROOT / 'Icons/Classic.png')
                if method.endswith('/testManualBackupAcrossBackground'):
                    # Initialize the local Files provider before testing its export picker,
                    # matching the setup of the full import/export journey.
                    simctl('launch', self.device, 'com.apple.DocumentsApp')
                    time.sleep(5)
                result = self.xcode(method.rsplit('/', 1)[1], {method})
                if method.endswith('/testDoubleEqualsBlocksAcrossLaunchAndNeverAuthenticates'):
                    self.record_extra('block', result, ['emergency'])
                if method.endswith('/testHiddenPreviewConsentEndsAtLock'):
                    self.record_extra('hidden', result, ['concealed', 'consent'])
                if method.endswith('/testCompactPalettesAndSizing'):
                    self.record_extra('palette', result, PALETTE)
                if method.endswith('/testStudioIconSelectionAndRelaunch'):
                    self.record_extra('icons', result, ['icons'])
                if method.endswith('/testStudioSizeThemesAndRelaunch'):
                    self.record_extra('studio', result, ['size-ultra', 'size-extra-compact', 'size-compact',
                                                         'size-small', 'size-standard', 'size-large',
                                                         'size-largest', 'sand', 'alpine', 'petal'])
                if method.endswith('/testStudioAccessibilityLayout'):
                    self.record_extra('studio-phone', result, ['studio-accessibility'])
                if method.endswith('/testSettingsAndRecoveryMenusReturnWithoutChangingTheLibrary'):
                    self.record_extra('settings', result, ['folder', 'reminders', 'help', 'copies',
                                                           'access', 'replace', 'about'])
        boot(self.device)
        simctl('spawn', self.device, 'defaults', 'write', 'com.apple.Accessibility',
               'ReduceMotionEnabled', '-bool', 'true')
        simctl('spawn', self.device, 'defaults', 'write', 'com.apple.Accessibility',
               'ReduceTransparencyEnabled', '-bool', 'true')
        simctl('shutdown', self.device)
        boot(self.device)
        require(simctl('spawn', self.device, 'defaults', 'read', 'com.apple.Accessibility',
                       'ReduceMotionEnabled') == '1', 'Motion preference was not retained')
        accessibility = {m for m in expected(APP) if '/NativeSelectionAccessibilityTests/' in m}
        require(accessibility, 'Missing UIKit motion check')
        result = self.xcode('motion', accessibility | {MOTION}, motion=True)
        folder = self.path / 'navigation-raw'
        subprocess.run(['xcrun', 'xcresulttool', 'export', 'attachments', '--path', result,
                        '--output-path', folder], stdout=subprocess.DEVNULL, check=True)
        hashes = export_screens(folder, OUT / 'screens/navigation', {'review-albums', 'review-search'})
        require('review-albums' in hashes, 'Missing Albums review')
        self.report.setdefault('extraScreens', {})['navigation'] = hashes
        require(not failed, 'Failed UI checks ' + ', '.join(failed))

    def media(self):
        simctl('addmedia', self.device, ROOT / 'Icons/Classic.png')
        self.xcode('photo-access', {PHOTO})
        methods = {m for m in expected(APP) - {PROBE, SEED}
                   if '/NativeSelectionAccessibilityTests/' not in m}
        require(HEAVY in methods, 'Missing high-bitrate fixture test')
        if shutil.disk_usage(ROOT).free > 28 * 1024**3:
            subprocess.run(['bash', 'Scripts/review_media.sh', self.device], check=True)
            self.report['highBitrate'] = 'available'
        else:
            methods.remove(HEAVY)
            self.report['highBitrate'] = 'unavailable: requires 28 GiB free'
            print('::warning::4 GiB media case unavailable, requires 28 GiB free.', flush=True)
        review_layout = {m for m in methods if '/BackupReviewLayoutTests/' in m}
        layout = self.xcode('review-layout', review_layout)
        self.record_extra('bloom', layout, ['bloom-default', 'bloom-manual'])
        self.xcode('integration', methods - review_layout)
        subprocess.run([sys.executable, 'Scripts/cloud_probe.py', 'loopback'], check=True)
        self.report['loopback'] = True
        self.report['passed'].append(PROBE)

    def devices(self):
        inventory = json.loads(simctl('list', '--json'))
        runtime = next(r for r in inventory['runtimes'] if r['identifier'] == self.runtime)
        supported = {d['identifier'] for d in runtime.get('supportedDeviceTypes', [])}
        types = {d['name']: d['identifier'] for d in inventory['devicetypes']
                 if not supported or d['identifier'] in supported}
        choices = {'compact': ['iPhone SE (3rd generation)', 'iPhone 13 mini', 'iPhone 16e'],
                   'large': ['iPhone 17 Pro Max', 'iPhone 16 Pro Max'],
                   'tablet': ['iPad Pro 13-inch (M5)', 'iPad Pro 13-inch (M4)', 'iPad (A16)']}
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
                try:
                    result = self.xcode(label, {test, rotation, sizing, UI + '/' + UI + '/testCalculatorScientificFunctionsAndLandscape'})
                    self.record_extra('calculator-' + label, result, DEVICE_SCREENS)
                except SystemExit:
                    failed.append(label)
                try:
                    result = self.xcode(label + '-studio', {UI + '/' + UI + '/testStudioAccessibilityLayout'})
                    self.record_extra('studio-' + label, result, ['studio-accessibility'])
                except SystemExit:
                    failed.append(label + '-studio')
        require(not failed, 'Failed device checks ' + ', '.join(failed))

    def run(self):
        try:
            boot(self.device)
            if self.phase != 'reference41':
                self.xcode('build')
            if self.phase in ('reference41', 'devices', 'designs', 'details', 'palettes', 'upgrade', 'setup'):
                simctl('shutdown', self.device)
            getattr(self, self.phase)()
            require(self.report['source'] == source_digest(), 'Source changed during native QA')
            self.report['complete'] = True
        finally:
            simctl('shutdown', self.device, check=False)
            simctl('delete', self.device, check=False)
            (OUT / (self.phase + '.json')).write_text(json.dumps(self.report, indent=2) + '\n')


def validate_candidate_phase(data, phase):
    runtime = '26-5' if phase == 'devices' else '26-2'
    if phase == 'reference41':
        require(data.get('reference') == SOURCE_41 and data.get('referenceSource') == DIGEST_41
                and data['runtime'] == 'com.apple.CoreSimulator.SimRuntime.iOS-26-2'
                and data['runs'] == {'reference-light': 1, 'reference-dark': 1}, 'Invalid baseline comparison')
        for mode in ('light', 'dark'):
            require(set(data['extraScreens']['reference-' + mode]) == {'review-' + name for name in PALETTE},
                    'Missing comparison images')
        return
    require(data['runtime'] == 'com.apple.CoreSimulator.SimRuntime.iOS-' + runtime and
            data.get('activityExtension') is True and data['runs'], 'Wrong runtime, missing widget or empty phase')
    if phase in ('upgrade30', 'upgrade40'):
        build = phase[-2:]
        name, commit = ('directUpdates', SOURCE_40) if build == '40' else ('journeyUpdates', SOURCE_30)
        require(data.get('sameContainer') is True and data.get(name) == {build: commit} and data['runs'] == {'seed-' + build: 1, 'read-' + build: 1}
                and data['passed'] == [SEED], 'Missing independent upgrade assertions')
        require(data['installed'] == dict(name='Calc84', build=json.loads((ROOT / 'Brand.json').read_text())['build']),
                'Incorrect installed update')
    if phase == 'palettes':
        for mode in ('light', 'dark'):
            require(set(data['extraScreens']['palette-' + mode]) == {'review-' + name for name in PALETTE}, 'Incomplete palette evidence')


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


def collect(folder):
    result = dict(sha=revision(), source=source_digest(), phases={}, captures={}, passed=[])
    split = os.getenv('CALC84_SPLIT_QA') == '1'
    phases = (*PHASES, 'palettes', 'upgrade30', 'upgrade40') if split else PHASES
    if split and os.getenv('CALC84_REFERENCE_QA') == '1':
        phases = (*phases, 'reference41')
    for phase in phases:
        paths = list(folder.rglob(phase + '.json'))
        require(len(paths) == 1, 'Missing or duplicate phase ' + phase)
        data = json.loads(paths[0].read_text())
        require(data.get('complete') is True and data['phase'] == phase and data['sha'] == result['sha']
                and data['source'] == result['source'], 'Stale or failed ' + phase)
        if split:
            validate_candidate_phase(data, phase)
            result.setdefault('environments', {})[phase] = {k: data[k] for k in
                ('runtime', 'defaultDevice', 'locale', 'xcode', 'display', 'sameContainer', 'activityExtension', 'reduceTransparency')
                if k in data}
        if phase in PHASES:
            result['phases'][phase] = data['runs']
        else:
            result.setdefault('additionalPhases', {})[phase] = data['runs']
        if phase == 'reference41':
            result.update(reference=SOURCE_41, referenceSource=DIGEST_41)
        else:
            result['passed'].extend(data['passed'])
        result['captures'].update(data['captures'])
        result.setdefault('extraScreens', {}).update(data.get('extraScreens', {}))
        if data.get('partialScreens'):
            result.setdefault('partialScreens', {}).update(data['partialScreens'])
        for name in ('installed', 'baseline', 'directUpdates', 'journeyUpdates', 'upgraded', 'loopback', 'highBitrate', 'devices', 'iconResult'):
            if data.get(name):
                result[name] = data[name]
    result['passed'] = sorted(set(result['passed']))
    require(result.get('journeyUpdates') == JOURNEY_UPDATES, 'Missing journey version check')
    require(set(result['extraScreens'].get('safeguards', {})) ==
            {'review-delete', 'review-protected', 'review-permanent', 'review-lock'}, 'Missing protection review')
    check_native(result)
    if split:
        count = verify_screens(folder / 'screens', result)
        print('Rehashed', count, 'reported synthetic captures')
    (OUT / 'native-review.json').write_text(json.dumps(result, indent=2) + '\n')
    print('Verified', len(result['passed']), 'distinct native XCTest methods across', len(phases), 'phases')
    print('High bitrate media', result['highBitrate'])


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    choice = parser.add_mutually_exclusive_group(required=True)
    choice.add_argument('--phase', choices=(*PHASES, 'reference41', 'upgrade', 'denial', 'focused', 'palettes', 'details', 'upgrade30', 'upgrade40'))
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
