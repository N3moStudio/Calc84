"""One isolated upgrade on one disposable device. No external reports or fixtures."""
from pathlib import Path
from hashlib import sha256
import json
import os
import platform
import plistlib
import re
import subprocess
import sys
import uuid

SECOND = '3fec7ed7f11879849df98b7ff7fc5993171f2f20'
ROOT = Path(__file__).resolve().parents[1]
BUNDLE = 'studio.n3mo.calc84'
PHONE = 'com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max'
RUNTIME = 'com.apple.CoreSimulator.SimRuntime.iOS-26-2'
STAGES = ('intermediate', 'candidate')
VERSIONS = ('41', '42')


def require(value):
    if not value:
        raise ValueError('Continuity check failed')


def command(*args, cwd=ROOT, required=True):
    process = subprocess.run(args, cwd=cwd, stdin=subprocess.DEVNULL,
                             stdout=subprocess.PIPE, stderr=(subprocess.STDOUT if
                             args[0] == 'xcodebuild' else subprocess.DEVNULL))
    if required and process.returncode != 0:
        # Only report fixed categories and source positions from disposable fixtures.
        log = process.stdout.decode(errors='replace')
        for name, line in sorted(set(re.findall(r'/(Seed|Reopen)\.swift:(\d+)', log))):
            print(name, line, flush=True)
        for kind in ('crashed', 'SIGABRT', 'SIGSEGV', 'EXC_BAD_ACCESS', 'Fatal error', 'Test Failed', 'error:'):
            if kind in log:
                print(kind, flush=True)
        raise ValueError('Failed tool')
    return process.stdout.decode(errors='replace').strip()


def simulator(*args, required=True):
    return command('xcrun', 'simctl', *args, required=required)


def prepare(root, index):
    """Use a hosted seed followed by a UI test on the same simulator."""
    command(sys.executable, 'Scripts/prepare_mega.py', '--simulator', cwd=root)
    command(sys.executable, 'Scripts/prepare_simulator.py', '--build-only', cwd=root)
    directory = root / '.build/simulator'
    project = directory / 'project.json'
    spec = json.loads(project.read_text())
    chosen = ('Calc84AppTests', 'Calc84UITests')[index]
    for target in ('FilesSampleExporter', 'Calc84UITests', 'Calc84AppTests'):
        if target != chosen:
            del spec['targets'][target]
            del spec['schemes']['Calc84']['build']['targets'][target]
    test = ROOT / 'Scripts/UnlockReview' / ('Seed.swift', 'Reopen.swift')[index]
    spec['targets'][chosen]['sources'] = [str(test)]
    spec['schemes']['Calc84']['test']['targets'] = [chosen]
    if index:
        spec['targets']['Calc84']['settings']['base'].update(
            SWIFT_OPTIMIZATION_LEVEL='-O', SWIFT_COMPILATION_MODE='wholemodule')
    project.write_text(json.dumps(spec))
    command('xcodegen', 'generate', '--spec', project, '--project', directory, cwd=root)
    return directory


def identity(app, version):
    info = plistlib.loads((app / 'Info.plist').read_bytes())
    require(info['CFBundleIdentifier'] == BUNDLE and info['CFBundleVersion'] == version)
    image = app / 'Calc84.debug.dylib'
    if not image.exists():
        image = app / info['CFBundleExecutable']
    values = re.findall(r'UUID: ([a-fA-F0-9-]+) \(arm64\)', command('xcrun', 'dwarfdump', '--uuid', image))
    require(len(values) == 1)
    return uuid.UUID(values[0])


def verify_install(device, version, expected, snapshot):
    installed = Path(simulator('get_app_container', device, BUNDLE, 'app'))
    require(identity(installed, version) == expected)
    data = Path(simulator('get_app_container', device, BUNDLE, 'data'))
    saved = data / 'Library/Application Support/UpgradeWitness/snapshot.json'
    if snapshot is None:
        require(not saved.exists())
        return
    current = sha256(saved.read_bytes()).digest()
    if snapshot:
        require(snapshot == current)
    return current


def test(device, root, index, snapshot):
    from review_gates import check_summary, verify_methods
    directory = prepare(root, index)
    version = VERSIONS[index]
    method = ('Calc84AppTests/ExistingLibraryTests/testSeed', 'Calc84UITests/ExistingLibraryTests/testHoldEquals')[index]
    derived = directory / 'DerivedData'
    args = ['-project', directory / 'Calc84Simulator.xcodeproj', '-scheme', 'Calc84',
            '-destination', 'platform=iOS Simulator,id=' + device, '-derivedDataPath', derived,
            '-parallel-testing-enabled', 'NO', 'CODE_SIGN_IDENTITY=-', 'CODE_SIGNING_ALLOWED=YES']
    print('Compiling build', version, flush=True)
    command('xcodebuild', 'build-for-testing', *args, cwd=root)
    app = derived / 'Build/Products/Debug-iphonesimulator/Calc84.app'
    expected = identity(app, version)
    if index:
        require(snapshot and len(snapshot) == 32)
        simulator('terminate', device, BUNDLE, required=False)
    # An ordinary replacement install. Never uninstall, reset, reseed or copy a container.
    simulator('install', device, app)
    verify_install(device, version, expected, snapshot)
    result = directory / 'continuity.xcresult'
    print('Running', method, flush=True)
    log = command('xcodebuild', 'test-without-building', *args, '-testLanguage', 'en',
                  '-testRegion', 'US', '-only-testing:' + method, '-resultBundlePath', result, cwd=root)
    summary = json.loads(command('xcrun', 'xcresulttool', 'get', 'test-results', 'summary', '--path', result))
    check_summary(summary, {method})
    verify_methods(log, {method})
    return verify_install(device, version, expected, snapshot or b'')


def main():
    env = os.environ
    require(platform.machine() == 'arm64' and platform.system() == 'Darwin')
    require(env['GITHUB_REPOSITORY'] == 'N3moStudio/Calc84' and env['GITHUB_REPOSITORY_ID'] == '1430640983')
    require(env['GITHUB_REF'] == 'refs/heads/codex/calc84-finish-41' and env['GITHUB_EVENT_NAME'] == 'push')
    require(env['CALC84_SIMULATOR_RUNTIME'] == RUNTIME)
    require(command('xcodebuild', '-version').splitlines() == ['Xcode 26.2', 'Build version 17C52'])
    roots = [ROOT.parent / name for name in STAGES]
    require(roots[-1] == ROOT and re.fullmatch('[a-f0-9]{40}', env['GITHUB_SHA']))
    for root, ref, version in zip(roots, [SECOND, env['GITHUB_SHA']], VERSIONS):
        require(command('git', 'rev-parse', 'HEAD', cwd=root) == ref)
        require(not command('git', 'status', '--porcelain', '--untracked-files=no', cwd=root))
        info = plistlib.loads((root / 'Sources/Calc84/Info.plist').read_bytes())
        require(info['CFBundleVersion'] == version)
    inventory = json.loads(simulator('list', '--json'))
    require(any(r['identifier'] == RUNTIME and r.get('isAvailable') for r in inventory['runtimes']))
    require(any(d['identifier'] == PHONE and d['name'] == 'iPhone 17 Pro Max' for d in inventory['devicetypes']))
    device = simulator('create', 'Calc84 continuity', PHONE, RUNTIME)
    uuid.UUID(device)
    try:
        simulator('bootstatus', device, '-b')
        snapshot = None
        for index, root in enumerate(roots):
            snapshot = test(device, root, index, snapshot)
            print(('PASS 41 seed', 'PASS updated library unlocked twice')[index], flush=True)
    finally:
        simulator('shutdown', device, required=False)
        simulator('delete', device)


if __name__ == '__main__':
    try:
        main()
    except Exception:
        # Never forward subprocess output, traceback, device paths, metadata or test data.
        sys.exit(1)
