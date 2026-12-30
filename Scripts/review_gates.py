"""Fail-closed predicates shared by native review, packaging and portable tests."""
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
PHONE = 'iPhone 17 Pro Max'
APP = 'Calc84AppTests'
UI = 'Calc84UITests'
PHASES = ('media', 'setup', 'designs', 'journey', 'devices')
SOURCE_30 = 'ff72232c8b33e5ef1435b18bc5b397f3921c52b7'
SCREEN_NAMES = {'review-' + s for s in (
    'calculator long error empty library import settings backup verify restore appearance '
    'selection viewer details metadata').split()}
SCIENTIFIC_NAMES = {'review-scientific', 'review-scientific-wide'}
ORIGINAL = '6e432d283b6e20528e31508f2b05392ac2375e13'
BASE = '5774c88f0d419d297ff7fed1351ef5e71911f598'
REVIEW = UI + '/' + UI + '/testReviewScreenshots'
SEED = APP + '/UpgradeContinuityTests/testReadSeed'
PROBE = APP + '/CloudProbeTests/testConfiguredTransfer'
HEAVY = APP + '/CodexMediaBenchmarks/testMultiGigabyteThirtyMinutePhotoLibraryMovie'


def require(condition, message):
    if not condition:
        raise ValueError(message)


def source_digest(root=ROOT):
    paths = subprocess.check_output(['git', 'ls-files', '-z'], cwd=root).decode().split('\0')
    digest = hashlib.sha256()
    for relative in sorted(p for p in paths if p):
        digest.update(relative.encode() + b'\0')
        digest.update(hashlib.sha256((root / relative).read_bytes()).digest())
    return digest.hexdigest()


def revision():
    return subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=ROOT, text=True).strip()


def expected(target):
    """Enumerate XCTest methods in classes and test class extensions."""
    sources = sorted((ROOT / 'Tests' / target).rglob('*.swift'))
    require(sources, 'No sources in ' + target)
    methods = set()
    for source in sources:
        suite = None
        for line in source.read_text(encoding='utf-8').splitlines():
            declaration = re.search(r'^\s*(?:[\w@]+\s+)*class\s+(\w+)\s*:\s*(?:XCTest\.)?XCTestCase\b|^\s*(?:(?:private|public|internal)\s+)?extension\s+(\w+)\b', line)
            if declaration:
                suite = declaration[1] or declaration[2]
            test = re.search(r'^\s*(?:[\w@]+\s+)*func\s+(test\w+)\s*\(\s*\)', line)
            if test:
                require(suite, 'Missing XCTest class for ' + source.name + '/' + test[1])
                method = '/'.join((target, suite, test[1]))
                if method != APP + '/UpgradeContinuityTests/testWriteSeed':
                    methods.add(method)
    require(methods, 'Zero tests in ' + target)
    return methods


def passed_cases(log):
    # XCTest uses "-[Module.Case method]" on Apple and "Case.method" on Linux.
    return {match[1] + '/' + match[2] for match in re.finditer(
        r"Test Case ['\"](?:-\[)?(?:\w+\.)?(\w+)[ .](test\w+)(?:\(\))?\]?['\"] passed\b", log)}


def check_summary(summary, wanted):
    require(wanted and summary.get('passedTests') == len(wanted)
            and summary.get('skippedTests') == 0 and summary.get('failedTests') == 0
            and summary.get('totalTestCount', len(wanted)) == len(wanted),
            'Unexpected XCTest counts, skips, or failures')


def verify_methods(log, methods):
    expected_names = {case.split('/', 1)[1] for case in methods}
    missing = sorted(expected_names - passed_cases(log))
    require(expected_names and not missing, 'Missing passing XCTest methods ' + ', '.join(missing[:20]))


def check_devices(devices, *, current_only):
    if current_only:
        require(devices == {'phone': PHONE}, 'Expected only ' + PHONE)
    else:
        require({'compact', 'large', 'tablet'} <= set(devices), 'Missing device sizes')


def check_native(report, *, current_only=False):
    require(report['sha'] == revision() and report['source'] == source_digest(),
            'Native QA is for different source')
    require(set(report['phases']) == set(PHASES), 'Incomplete phase list')
    passed = set(report['passed'])
    required = expected(APP) | expected(UI)
    if report.get('highBitrate') == 'unavailable: requires 28 GiB free':
        required.remove(HEAVY)
    if current_only:
        require(report.get('scope') == 'current-only' and not report.get('journeyUpdates'),
                'Expected clean-install evidence for current sources')
        required.remove(SEED)
    else:
        # A development-only run can never authorize delivery.
        require(report.get('journeyUpdates') == {'30': SOURCE_30} and SEED in passed,
                'Missing same-device build 30 upgrade')
    require(passed == required, 'Incomplete suite ' + ', '.join(sorted(required ^ passed)[:20]))
    require(report.get('installed') == dict(name='Calc84', build=json.loads((ROOT / 'Brand.json').read_text())['build']),
            'Unexpected installed candidate')
    require(set(report['extraScreens'].get('safeguards', {})) ==
            {'review-delete', 'review-protected', 'review-permanent', 'review-lock'}, 'Missing photo safety review')
    require(report['loopback'] is True, 'Missing encrypted transfer rehearsal')
    for variant in ('A', 'B'):
        for mode in ('light', 'dark'):
            captures = report['captures'][variant + '-' + mode]
            require(set(captures) == SCREEN_NAMES and all(
                re.fullmatch('[a-f0-9]{64}', digest) for digest in captures.values()),
                'Missing approved screen')
            group = 'calculator-' + variant + '-' + mode
            extra = report.get('extraScreens', {}).get(group, {})
            require(set(extra) == SCIENTIFIC_NAMES and all(
                re.fullmatch('[a-f0-9]{64}', digest) for digest in extra.values()),
                'Missing scientific views for ' + group)
    check_devices(report['devices'], current_only=current_only)


def diagnostics(log):
    # Only print code locations, method names and compiler diagnostics.
    locations = re.findall(r'([\w.-]+\.swift:\d+(?::\d+)?)\s*:\s*(?:fatal )?error:', log)
    # Xcode 26 can include an intervening test identifier before "error".
    locations += re.findall(r'([\w.-]+\.swift:\d+)(?::\d+)?:[^\n]{0,180}?(?:error:|failed|XCTAssert)', log)
    failed = re.findall(r"Test Case ['\"](?:-\[)?(?:\w+\.)?(\w+)[ .](test\w+)\]?['\"] failed", log)
    unique_locations = sorted(set(locations))[:25]
    for label in unique_locations:
        print('Xcode issue in', label, flush=True)
    for suite, method in sorted(set(failed))[:25]:
        print('Failed', suite, method, flush=True)
    for problem in ('No space left on device', 'Unable to find a destination', 'Simulator device failed to boot',
                    'Failed to install', 'Testing failed', 'Undefined symbols', 'No such module',
                    'Early unexpected exit', 'Timed out', 'Failed to launch', 'crashed', 'Lost connection',
                    'Failed to boot', 'Failed to load', 'Lost communication', 'CoreSimulatorService'):
        if problem.lower() in log.lower():
            print(problem, flush=True)
    return unique_locations


if __name__ == '__main__':
    diagnostics(Path(sys.argv[1]).read_text(errors='replace'))
