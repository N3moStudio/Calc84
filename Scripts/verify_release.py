"""Run fresh checks sequentially, bind evidence to source hashes, then package.

macOS with Xcode/xtool or Linux with Swift/xtool/Darwin SDK supports --ipa.
No Apple/GitHub password is used. The IPA is for an existing signing installer.
"""
from pathlib import Path
import argparse
import datetime
import hashlib
import json
import os
import platform
import plistlib
import re
import shutil
import subprocess
import sys
import uuid

from review_gates import check_native, diagnostics, expected, verify_methods

ROOT = Path(__file__).resolve().parents[1]

def sha(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()

def source_manifest():
    paths = [p for directory in ('Sources', 'Tests', 'Scripts', 'Icons', 'Activity') for p in (ROOT / directory).rglob('*')
             if p.is_file() and '__pycache__' not in p.parts]
    paths += [ROOT / p for p in ('Package.swift','rust-toolchain.toml','xtool.yml','AppIcon.png','Brand.json')]
    paths += [ROOT / p for p in ('LICENSE', 'NOTICE.md', 'Docs/LEGACY-MIT-LICENSE.txt',
                                  'UI/NativeSettingsKit/PROVENANCE.md', 'UI/NativeSettingsKit/DESIGN.md',
                                  'UI/NativeSettingsKit/ADOPTION.md')]
    paths += list((ROOT/'UI/NativeSettingsKit/LICENSES').glob('*.txt'))
    paths += list((ROOT / '.github' / 'workflows').glob('*.yml'))
    return {p.relative_to(ROOT).as_posix(): sha(p) for p in sorted(paths)}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--ipa', action='store_true')
    parser.add_argument('--python', default=sys.executable)
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    if args.ipa:
        native = json.loads((ROOT / '.build/review/native-review.json').read_text())
        check_native(native)
    subprocess.run([sys.executable, str(ROOT/'Scripts/check_brand.py')], cwd=ROOT, check=True)
    # Fail before an expensive native build if release identity files drift.
    brand = json.loads((ROOT / 'Brand.json').read_text())
    with (ROOT / 'Sources/Calc84/Info.plist').open('rb') as stream:
        metadata = plistlib.load(stream)
    for key, value in [('CFBundleShortVersionString', brand['version']),
                          ('CFBundleVersion', brand['build']),
                          ('CFBundleDisplayName', brand['displayName'])]:
        if metadata.get(key) != value:
            raise SystemExit(f'Release metadata mismatch: {key}; update Info.plist to match Brand.json')
    run = args.output or ROOT / '.build' / 'verification' / (datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%dT%H%M%SZ')+'-'+uuid.uuid4().hex[:6])
    run = run.resolve(); run.mkdir(parents=True, exist_ok=False)
    # Apple builds use system CryptoKit and have no Swift package dependencies.
    # SwiftPM removes an unused root lockfile there. Keep the Linux pins as a
    # tracked input under Scripts, and materialize them only for Linux builds.
    if sys.platform.startswith('linux'):
        shutil.copyfile(ROOT/'Scripts/Linux-Package.resolved', ROOT/'Package.resolved')
    before = source_manifest()
    info = {'sourceFiles': before, 'headAtStart': subprocess.check_output(['git','rev-parse','HEAD'],cwd=ROOT,text=True).strip(),
            'startedAt':datetime.datetime.now(datetime.timezone.utc).isoformat(), 'steps':{},
            'deviceTested':False, 'liveCloudAccountsTested':False, 'signedForInstallation':False}
    if args.ipa:
        info['nativeReview'] = native
    report = run / 'verification.json'
    def save(): report.write_text(json.dumps(info,indent=2)+'\n',encoding='utf-8')
    def step(name, command, env=None):
        print(f'{name}: started; full log: {run / (name+".log")}',flush=True)
        with (run/(name+'.log')).open('w',encoding='utf-8') as stream:
            result = subprocess.run(command,cwd=ROOT,env=env,stdout=stream,stderr=subprocess.STDOUT)
        info['steps'][name] = {'command':command,'exitCode':result.returncode,'logSHA256':sha(run/(name+'.log'))}
        save()
        if result.returncode:
            log = (run/(name+'.log')).read_text(errors='replace')
            diagnostics(log)
            for location in re.findall(r'File ".*?/([\w.-]+\.py)", line (\d+)', log)[-10:]:
                print('Verification step failed at', *location, flush=True)
            if name in ('core-tests', 'ios-build'):
                for message in re.findall(r'([\w.-]+\.swift:\d+:\d+: error: [^\n]{1,200})', log)[:20]:
                    print(message,flush=True)
            raise SystemExit(result.returncode)
        print(f'{name}: passed',flush=True)
        return re.sub(r'\x1b\[[0-9;]*m','',(run/(name+'.log')).read_text(errors='replace'))
    env = dict(os.environ, CALC84_CORE_ONLY='1', CALC84_CAPACITY_QA=os.environ.get('CALC84_CAPACITY_QA', 'bounded'), C84_FIXTURE_DIR=str(run/'fixtures'))
    step('host-math', [sys.executable, 'Scripts/prepare_math.py'])
    core = step('core-tests',['swift','test','-j','4'],env)
    summary = re.search(r"Test Suite 'All tests' passed[^\n]*\n\s*Executed (\d+) tests?, with "
                        r"(?:(\d+) tests? skipped(?: and|,)? )?0 failures?", core)
    if not summary: raise SystemExit('Missing successful XCTest summary')
    skipped = int(summary[2] or 0)
    methods = expected('CalcCoreTests')
    if int(summary[1]) < len(methods) or skipped:
        raise SystemExit('Missing or skipped core tests')
    verify_methods(core, methods)
    info['coreTests'] = {'passed': int(summary[1]) - skipped, 'failed': 0, 'skipped': skipped}
    recovery = step('recovery-tests',[args.python,'-m','unittest','discover','-s','Scripts','-p','test_recovery.py','-v'],env)
    count = re.search(r'Ran (\d+) tests?',recovery)
    if not count or not int(count[1]) or not re.search(r'^OK$',recovery,re.M): raise SystemExit('Missing successful recovery summary')
    info['independentRecoveryTests'] = {'passed':int(count[1]),'failed':0}
    if args.ipa:
        sdk_version = (subprocess.check_output(['xcrun','--sdk','iphoneos','--show-sdk-version'],text=True).strip()
                       if sys.platform == 'darwin' else '27.1')
        info['buildEnvironment'] = {'host':platform.system(), 'iosSDKVersion':sdk_version,
                                    'swiftVersion':subprocess.check_output(['swift','--version'],text=True).strip()}
        save()
        print(f'iOS SDK: {sdk_version}; host: {platform.system()}',flush=True)
        build_env = dict(os.environ, CALC84_IOS_SDK_VERSION=sdk_version)
        step('device-math', [sys.executable, 'Scripts/prepare_math.py', '--device'])
        step('ios-build',['xtool','dev','build','--configuration','release','--ipa'],build_env)
        brand = json.loads((ROOT/'Brand.json').read_text())
        ipa = ROOT/'xtool'/(brand['productName']+'.ipa')
        if not ipa.is_file(): raise SystemExit('Native build did not produce the expected IPA')
        step('icon-catalog',[sys.executable,str(ROOT/'Scripts/home_icons.py'),str(ipa)])
        step('brand-check',[sys.executable,str(ROOT/'Scripts/check_brand.py'),'--ipa',str(ipa)])
        info['ipaSHA256'] = sha(ipa)
    if source_manifest() != before: raise SystemExit('Source changed during verification; run again with stable source')
    info['completedAt'] = datetime.datetime.now(datetime.timezone.utc).isoformat()
    save()
    if args.ipa:
        step('package-check',[sys.executable,str(ROOT/'Scripts/package_release.py'),'--evidence',str(report)])
        print('Device IPA verified, SHA-256', info['ipaSHA256'])
    print(f'Verification: {report}',flush=True)

if __name__ == '__main__': main()
