"""Package only a successful, unchanged, source-bound verification run."""
from pathlib import Path
import argparse
import hashlib
import json
import plistlib
import shutil
import struct
import zipfile
from review_gates import check_native
from home_icons import ALTERNATES, validate as validate_icons
from verify_release import ROOT, source_manifest, sha

def packed_version(value):
    parts = [int(part) for part in value.split('.')]
    assert 1 <= len(parts) <= 3 and 0 < parts[0] <= 65535, 'Invalid SDK version'
    parts += [0] * (3 - len(parts))
    assert all(0 <= part <= 255 for part in parts[1:]), 'Invalid SDK version'
    return (parts[0] << 16) | (parts[1] << 8) | parts[2]

def main():
    if not __debug__:
        raise SystemExit('Package validation cannot use optimized Python')
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--evidence',type=Path,required=True)
    args=parser.parse_args()
    evidence=args.evidence.resolve()
    result=json.loads(evidence.read_text())
    assert result.get('completedAt'), 'Verification is incomplete'
    assert result['sourceFiles']==source_manifest(), 'Source differs from tested input'
    check_native(result['nativeReview'])
    for group in ('coreTests', 'independentRecoveryTests'):
        assert result[group]['passed'] > 0 and not result[group].get('skipped') and not result[group]['failed']
    for name in ('core-tests','recovery-tests','ios-build','icon-catalog','brand-check'):
        assert result['steps'][name]['exitCode']==0, name
        assert sha(evidence.parent/(name+'.log'))==result['steps'][name]['logSHA256'], name
    brand=json.loads((ROOT/'Brand.json').read_text())
    ipa=ROOT/'xtool'/(brand['productName']+'.ipa')
    assert sha(ipa)==result['ipaSHA256'], 'IPA differs from verified build'
    with zipfile.ZipFile(ipa) as archive:
        assert archive.testzip() is None
        app='Payload/'+brand['productName']+'.app/'
        info=plistlib.loads(archive.read(app+'Info.plist'))
        for key,expected in [('CFBundleIdentifier',brand['bundleIdentifier']),('CFBundleDisplayName',brand['displayName']),
                             ('CFBundleExecutable',brand['productName']),
                             ('CFBundleShortVersionString',brand['version']),('CFBundleVersion',brand['build'])]:
            assert info[key]==expected,(key,info.get(key))
        assert not info.get('NSAppTransportSecurity')
        assert info['UIFileSharingEnabled'] is False and info['LSSupportsOpeningDocumentsInPlace'] is False
        assert info['UTExportedTypeDeclarations'][0]['UTTypeIdentifier']=='studio.n3mo.calc84.backup'
        extensions=info['UTExportedTypeDeclarations'][0]['UTTypeTagSpecification']['public.filename-extension']
        assert extensions[0]=='calc84backup' and {'c84backup', 'arithenbackup'} <= set(extensions)
        assert not info.get('CFBundleDocumentTypes'), 'Incoming Share/Open In registration must remain removed'
        assert any(n.endswith('PrivacyInfo.xcprivacy') for n in archive.namelist()), 'Privacy manifest absent'
        assert info['CFBundleIconFile']=='AppIcon'
        assert archive.read(app+'AppIcon.png')==(ROOT/'AppIcon.png').read_bytes(), 'Home Screen icon differs from approved export'
        validate_icons(info, {n[len(app):] for n in archive.namelist() if n.startswith(app)},
                       result['buildEnvironment']['host']=='Darwin')
        for icon in ALTERNATES:
            preview='/Resources/Icons/'+icon+'.png'
            icon_files=[n for n in archive.namelist() if n.endswith(preview)]
            assert len(icon_files)==1 and archive.read(icon_files[0])==(ROOT/('Sources/Calc84'+preview)).read_bytes()
        identity_icons=[n for n in archive.namelist() if n.endswith('/Resources/Calc84Icon.png')]
        assert len(identity_icons)==1, 'Expected one packaged Calc84 identity icon'
        assert archive.read(identity_icons[0])==(ROOT/'Sources/Calc84/Resources/Calc84Icon.png').read_bytes()
        resources=ROOT/'Sources/Calc84/Resources'
        for directory in ('ThirdParty','NativeSettingsKit'):
            notices=[p for p in (resources/directory).rglob('*') if p.is_file()]
            assert notices, 'Missing third-party notices'
            for notice in notices:
                suffix='/Resources/'+notice.relative_to(resources).as_posix()
                members=[n for n in archive.namelist() if n.endswith(suffix)]
                assert len(members)==1 and archive.read(members[0])==notice.read_bytes(), suffix
        assert len(set(archive.namelist())) == len(archive.namelist()), 'Duplicate archive member'
        assert not any(name.endswith(('.mobileprovision','.p12','.p8','.pem','.key','.xcresult','.log','.swift',
                                   '.xctest','.c84backup','.calc84backup','.c84cloud','.env','.xcconfig')) or
                       '.xctest/' in name or 'FilesSampleExporter.app/' in name or '..' in Path(name).parts or
                       '/qa-' in name or 'UpgradeWitness' in name or 'recipient.pub' in name
                       for name in archive.namelist()), 'Unwanted release content'
        binary=archive.read(app+info['CFBundleExecutable'])
        # Swift can encode short enum labels as instruction immediates rather
        # than contiguous strings. Layout availability/defaults have core tests;
        # inspect longer UI literals here and bind their source to the report.
        for prompt in ('Choose Backup File', 'Original capture date unavailable.', 'Use Received Backup', 'Save Your New Recovery Key', 'Add Backup to Setup', 'Create Library from Backups'):
            assert prompt.encode() in binary, 'Missing expected recovery/viewer UI: '+prompt
        for prompt in ('Importing Backup',):
            assert prompt.encode() in binary, 'Missing expected motion/progress UI: '+prompt
        for prompt in ('Reset Appearance', 'Import from Files'):
            assert prompt.encode() in binary, 'Missing expected appearance UI: '+prompt
        # Largest Items' short title is exercised by simulator UI tests. Its
        # longer accessibility label survives optimized small-string encoding.
        for prompt in ('Your backup copies', 'No recovery check recorded for this backup',
                       'Index New Photos', 'Move Selected to Recently Deleted',
                       'Tags, separated by commas'):
            assert prompt.encode() in binary, 'Missing expected library UI: '+prompt
        for prompt in ('Receive Backup from Files', 'Receive without the Picker', 'Or share from Files'):
            assert prompt.encode() not in binary, 'Retired incoming-share UI remains: '+prompt
        assert binary[:4]==bytes.fromhex('cffaedfe') and int.from_bytes(binary[4:8],'little')==0x0100000C
        commands=struct.unpack_from('<I',binary,16)[0]; position=32; min_version=None; sdk=None
        for _ in range(commands):
            command,size=struct.unpack_from('<II',binary,position); assert size>=8
            if command==0x32:
                platform,min_version,sdk=struct.unpack_from('<III',binary,position+8); assert platform==2
            position+=size
        assert min_version==(17<<16)
        sdk_version = result.get('buildEnvironment', {}).get('iosSDKVersion', '27.1')
        assert sdk == packed_version(sdk_version), f'IPA SDK {sdk:#x} differs from selected SDK {sdk_version} ({packed_version(sdk_version):#x})'
        # A simulator signature or a local developer identity must never reach the delivery path.
        assert not any(n.endswith('.mobileprovision') for n in archive.namelist())
        assert not any((file.external_attr >> 16) & 0o170000 == 0o120000 for file in archive.infolist())
        if result['buildEnvironment']['host'] == 'Darwin':
            import subprocess
            import tempfile
            with tempfile.TemporaryDirectory() as tmp:
                executable = Path(tmp) / info['CFBundleExecutable']
                executable.write_bytes(binary)
                signing = subprocess.run(['codesign','-dvvv',str(executable)], capture_output=True, text=True)
                details = signing.stderr
                if signing.returncode == 0:
                    assert 'Signature=adhoc' in details and 'Authority=' not in details, 'Unexpected signer'
                    ent = subprocess.run(['codesign','-d','--entitlements','-',str(executable)],
                                         capture_output=True, check=True)
                    assert not ent.stdout or not plistlib.loads(ent.stdout), 'Unexpected entitlements'
                    state = 'adhoc'
                else:
                    assert 'not signed at all' in details, 'Signing state could not be verified'
                    state = 'unsigned'
                result['signingState'] = state
    product=brand['productName']
    output=ROOT/'Releases'/(product+'-'+brand['version']+'-test-'+result['ipaSHA256'][:8])
    output.mkdir(parents=True,exist_ok=True)
    artifact=output/(product+'-'+brand['version']+'-'+brand['build']+'-test.ipa'); shutil.copy2(ipa,artifact)
    with zipfile.ZipFile(output/(product+'-source.zip'),'w',zipfile.ZIP_DEFLATED) as archive:
        files=set(result['sourceFiles'])
        files.update(p.relative_to(ROOT).as_posix() for p in ROOT.glob('*.md'))
        files.update(p.relative_to(ROOT).as_posix() for p in (ROOT/'Docs').rglob('*') if p.is_file())
        files.update(['LICENSE','Recover Vault.cmd','.gitignore','.gitattributes'])
        for relative in sorted(files): archive.write(ROOT/relative,Path(product)/relative)
    for name in ('core-tests','recovery-tests','ios-build'):
        shutil.copy2(evidence.parent/(name+'.log'),output/(name+'.log'))
    shutil.copy2(ROOT/'DEVICE-CHECKS.md',output/'TEST-ON-YOUR-IPHONE.md')
    result.update({'app':brand['displayName'],'version':brand['version'],'build':brand['build'],'releaseStage':'test',
                   'architecture':'arm64','minimumIOS':'17.0','sdk':sdk_version,'ipa':artifact.name})
    (output/'BUILD-RESULT.json').write_text(json.dumps(result,indent=2)+'\n',encoding='utf-8')
    (output/'START-HERE.txt').write_text(
        product+' '+brand['version']+' test build\n\n'
        'Update using the same signing identity and data container. Do not uninstall your current library.\n'
        'Follow the setup instructions on your device.\n'
        'The app retains the bundle identifier and reads older backup formats.\n'
        'Sign this device package with your existing SideStore or other signing setup.\n'
        f"Fresh checks: {result['coreTests']['passed']} Swift tests; {result['independentRecoveryTests']['passed']} independent Python recovery tests; iOS arm64 build.\n"
        'Phone installation and live MEGA/Koofr transfers need separate verification.\n'
        'Follow TEST-ON-YOUR-IPHONE.md with disposable media before relying on this build.\n',encoding='utf-8')
    print('Test kit: '+str(output))

if __name__=='__main__': main()
