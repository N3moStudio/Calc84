"""Inspect a private Xcode device IPA in memory. Does not sign, package or authorize a release."""
import argparse
import hashlib
import io
import json
from pathlib import Path
import plistlib
import re
import stat
import struct
import zipfile

from home_icons import ALTERNATES, PRIMARY, ROOT, validate as validate_icons


APP = 'Payload/Calc84.app/'
WIDGET = APP + 'PlugIns/CalculatorActivity.appex/'
RESOURCES = APP + 'AppAssets/Resources/'
SOURCE = ROOT / 'Sources/Calc84'
SDK = '26.2'
MINIMUM = '17.0'
EXECUTABLES = (APP + 'Calc84', WIDGET + 'CalculatorActivity')
INTENT_METADATA = {bundle + 'Metadata.appintents/' + name for bundle in (APP, WIDGET)
                   for name in ('extract.actionsdata', 'version.json')}
# Use production copy long enough to survive Swift's small-string optimization.
# The date editor explains a missing date while Details shows just "Unknown".
APP_PROMPTS = (
    b'Before updating or removing Calc84, save a backup outside the app.',
    b'Choose Backup File',
    b'The original has no date. Choose when it was taken.',
    b'Create Library from Backups',
    b'These items will move to Recently Deleted. You can restore them there at any time.',
    b'Backup key or file password',
    b'Block new uploads to MEGA and Koofr',
    b'Tap a tag to add it. Tap \xc3\x97 to take it off this snap.',
    b'Find a saved tag',
)
ICON_PNG = re.compile(re.escape(APP) + '(?:' + '|'.join((PRIMARY, *ALTERNATES)) +
                      r')\d+x\d+(?:@[123]x)?(?:~ipad|~iphone)?\.png')
FORBIDDEN = re.compile(
    rb'-----BEGIN (?:[A-Z0-9 ]*PRIVATE KEY|CERTIFICATE)-----\s+[A-Za-z0-9+/]{32}'
    rb'|github_pat_[A-Za-z0-9_]{50}|gh[pousr]_[A-Za-z0-9]{36}'
    rb'|FilesSampleExporter|UpgradeWitness|Calc84(?:UI|App)Tests|XCTest\.framework/'
    rb'|recipient\.(?:pub|pem)|qa-[a-z0-9_-]+\.mp4')


class InvalidPackage(ValueError):
    """Only fixed, non-sensitive diagnostics are safe for public job output."""


def require(condition, message):
    if not condition:
        raise InvalidPackage(message)


def source_resources():
    # Only these paths may be copied. A stray file under Resources must not
    # silently become an approved payload just because it exists on the runner.
    files = {APP + 'AppIcon.png': ROOT / 'AppIcon.png'}
    resources = SOURCE / 'Resources'
    for name in ['README.txt', 'Calc84Icon.png', 'NearbyCities.dat', *('Icons/' + n + '.png' for n in ALTERNATES)]:
        files[RESOURCES + name] = resources / name
    for directory in ('ThirdParty', 'NativeSettingsKit'):
        notices = list((resources / directory).iterdir())
        require(notices and all(p.suffix in ('.txt', '.html') for p in notices), 'Invalid notice inputs')
        for path in notices:
            files[RESOURCES + directory + '/' + path.name] = path
    for name in ('Division', *ALTERNATES):
        files[WIDGET + name + '.png'] = ROOT / 'Activity/Marks' / (name + '.png')
    return files


def validate_layout(archive, resources):
    mandatory = {*resources, *EXECUTABLES, *INTENT_METADATA, APP + 'Assets.car', APP + 'PrivacyInfo.xcprivacy',
                 APP + 'Info.plist', WIDGET + 'Info.plist', WIDGET + 'Assets.car'}
    allowed = mandatory | {APP + 'PkgInfo', WIDGET + 'PkgInfo'}
    directories = {str(p) + '/' for name in allowed for p in Path(name).parents if p != Path('.')}
    names = archive.namelist()
    require(len(names) == len(set(names)) and mandatory <= set(names), 'Missing or duplicate IPA member')
    require(len(names) <= 200 and sum(e.file_size for e in archive.infolist()) <= 512 << 20,
            'Unexpected IPA size')
    for entry in archive.infolist():
        name = entry.filename
        require(name == entry.orig_filename and not entry.comment and not entry.flag_bits & 1,
                'Invalid ZIP metadata')
        mode = entry.external_attr >> 16
        if entry.is_dir():
            require(name in directories and entry.file_size == 0 and stat.S_ISDIR(mode),
                    'Unexpected IPA directory or link')
        else:
            require(name in allowed or ICON_PNG.fullmatch(name), 'Unexpected IPA member')
            require(stat.S_ISREG(mode) and entry.file_size > 0, 'Invalid file or link in IPA')
            if name in EXECUTABLES:
                require(mode & 0o111, 'Executable permission missing')


def check_info(info, brand, widget):
    product = 'CalculatorActivity' if widget else brand['productName']
    fields = dict(CFBundleIdentifier=brand['bundleIdentifier'] + ('.activity' if widget else ''),
                  CFBundleExecutable=product, CFBundleName=product, CFBundleDisplayName=brand['displayName'],
                  CFBundlePackageType='XPC!' if widget else 'APPL', CFBundleVersion=brand['build'],
                  CFBundleShortVersionString=brand['version'], MinimumOSVersion=MINIMUM,
                  DTPlatformName='iphoneos', DTSDKName='iphoneos' + SDK,
                  CFBundleSupportedPlatforms=['iPhoneOS'], UIDeviceFamily=[1, 2])
    if widget:
        fields['NSExtension'] = {'NSExtensionPointIdentifier': 'com.apple.widgetkit-extension'}
        require(not any(k in info for k in ('NSCameraUsageDescription', 'NSMicrophoneUsageDescription',
                    'NSPhotoLibraryUsageDescription', 'NSPhotoLibraryAddUsageDescription')),
                'Only the foreground application may request capture or Photos access')
    else:
        source = plistlib.loads((SOURCE / 'Info.plist').read_bytes())
        for key in ('NSPhotoLibraryAddUsageDescription', 'NSPhotoLibraryUsageDescription',
                    'NSCameraUsageDescription', 'NSMicrophoneUsageDescription'):
            require(isinstance(source.get(key), str) and source[key].strip(),
                    'Missing app usage description for ' + key)
            fields[key] = source[key]
        for key in ('UTExportedTypeDeclarations', 'BGTaskSchedulerPermittedIdentifiers', 'NSUserActivityTypes'):
            fields[key] = source[key]
        require(info.get('NSSupportsLiveActivities') is True and info.get('UIFileSharingEnabled') is False
                and info.get('LSSupportsOpeningDocumentsInPlace') is False, 'Invalid app privacy settings')
    require(all(info.get(k) == v for k, v in fields.items()),
            'Invalid widget metadata' if widget else 'Invalid application metadata')
    require(not any(info.get(k) for k in ('NSAppTransportSecurity', 'CFBundleDocumentTypes',
                                          'CFBundleURLTypes', 'get-task-allow')), 'Unexpected bundle capabilities')
    require(not FORBIDDEN.search(plistlib.dumps(info)), 'Disallowed values in bundle metadata')


def check_intent_metadata(name, data):
    # Xcode emits a separate action table and version for each target. Check
    # the expected intent identifiers without publishing the generated files.
    if name.endswith('/version.json'):
        require(len(data) <= 4096, 'Invalid App Intents version')
        try:
            version = json.loads(data)
        except (ValueError, RecursionError):
            raise InvalidPackage('Invalid App Intents version') from None
        require(isinstance(version, dict) and version, 'Invalid App Intents version')
    else:
        require(0 < len(data) <= 65536 and b'OpenCameraIntent' in data,
                'Missing foreground camera intent')
        if name.startswith(WIDGET):
            require(b'CameraWidgetSettings' in data, 'Missing configurable camera widget')


def check_adhoc(blob):
    # The arm64 linker may append one ad-hoc CodeDirectory. Reject any extra
    # slot (including entitlements, requirements or a CMS identity) on both OSes.
    require(len(blob) >= 20, 'Invalid linker signature')
    magic, length, count, slot, offset = struct.unpack_from('>5I', blob)
    require(magic == 0xfade0cc0 and count == 1 and slot == 0 and offset == 20
            and 20 + 44 <= length <= len(blob) and not any(blob[length:]), 'Unexpected signing material')
    magic, size, version, flags = struct.unpack_from('>4I', blob, offset)
    require(magic == 0xfade0c02 and offset + size == length and flags & 2,
            'Expected an ad-hoc CodeDirectory')
    if version >= 0x20200:
        require(size >= 52 and struct.unpack_from('>I', blob, offset + 48)[0] == 0,
                'Unexpected signing team')


def check_binary(data):
    require(len(data) >= 32, 'Truncated Mach-O header')
    magic, cpu, subtype, kind, count, size = struct.unpack_from('<6I', data)
    require((magic, cpu, subtype, kind) == (0xfeedfacf, 0x0100000c, 0, 2),
            'Expected a thin arm64 executable')
    pos, end = 32, 32 + size
    require(end <= len(data) and count <= size // 8, 'Invalid Mach-O command table')
    commands = []
    for _ in range(count):
        require(pos + 8 <= end, 'Truncated Mach-O command')
        cmd, length = struct.unpack_from('<II', data, pos)
        require(length >= 8 and length % 8 == 0 and pos + length <= end, 'Invalid Mach-O command size')
        commands.append(cmd)
        if cmd == 0x32:  # LC_BUILD_VERSION
            require(length >= 24, 'Incomplete build version')
            platform, minimum, sdk, tools = struct.unpack_from('<4I', data, pos + 8)
            require(length == 24 + tools * 8 and platform == 2 and minimum == 17 << 16
                    and sdk == (26 << 16 | 2 << 8), 'Wrong platform, minimum iOS or SDK')
        elif cmd == 0x1d:  # LC_CODE_SIGNATURE
            require(length == 16, 'Invalid code signature command')
            offset, length_bytes = struct.unpack_from('<II', data, pos + 8)
            require(offset >= end and offset + length_bytes == len(data), 'Invalid code signature range')
            check_adhoc(data[offset:])
        pos += length
    require(pos == end and commands.count(0x32) == 1 and commands.count(0x1d) <= 1
            and commands.count(0x80000028) == 1 and 0x19 in commands,
            'Missing or conflicting Mach-O commands')
    return 'adhoc' if 0x1d in commands else 'unsigned'


def inspect(path):
    require(__debug__, 'Do not run this inspector with optimized Python')
    require(0 < path.stat().st_size <= 256 << 20, 'Unexpected package size')
    raw = path.read_bytes()
    require(raw.startswith(b'PK\x03\x04') and raw[-22:-18] == b'PK\x05\x06' and raw.endswith(b'\0\0'),
            'Unexpected ZIP header or trailer')
    brand = json.loads((ROOT / 'Brand.json').read_text())
    require(brand['productName'] == brand['displayName'] == 'Calc84'
            and brand['bundleIdentifier'] == 'studio.n3mo.calc84', 'Incorrect product identity')
    resources = source_resources()
    signing = {}
    with zipfile.ZipFile(io.BytesIO(raw)) as archive:
        validate_layout(archive, resources)
        # Reading every member to EOF verifies its CRC without extracting to disk.
        for entry in archive.infolist():
            name = entry.filename
            data = archive.read(entry)
            require(not FORBIDDEN.search(data), 'Unexpected test data or credential marker')
            if name in resources:
                require(data == resources[name].read_bytes(), 'Bundled artwork or resource differs from source')
            elif name in INTENT_METADATA:
                check_intent_metadata(name, data)
            elif name in EXECUTABLES:
                signing[Path(name).name] = check_binary(data)
                if name == EXECUTABLES[0]:
                    require(all(text in data for text in APP_PROMPTS), 'Missing expected app features')
                    require(not any(text in data for text in (b'Receive Backup from Files',
                                b'Receive without the Picker', b'Or share from Files',
                                b'Sharing from Files is also available.')), 'Retired share UI remains')
                else:
                    require(b'nooo come back and do sum mathhh' in data, 'Missing activity display')
                    require(b'studio.n3mo.calc84.camera.control' in data, 'Missing camera control')
            elif name.endswith('/Info.plist'):
                info = plistlib.loads(data)
                check_info(info, brand, name.startswith(WIDGET))
                if name == APP + 'Info.plist':
                    files = {n[len(APP):] for n in archive.namelist() if n.startswith(APP)}
                    try:
                        validate_icons(info, files, compiled=True)
                    except (AssertionError, KeyError, TypeError, AttributeError):
                        raise InvalidPackage('Invalid primary or alternate icons') from None
            elif name == APP + 'PrivacyInfo.xcprivacy':
                require(plistlib.loads(data) == plistlib.loads((SOURCE / 'PrivacyInfo.xcprivacy').read_bytes()),
                        'Privacy manifest differs from source')
            elif name.endswith('/PkgInfo'):
                require(data == (b'APPL????' if name.startswith(APP + 'PkgInfo') else b'XPC!????'),
                        'Unexpected package information')
            elif name in (APP + 'Assets.car', WIDGET + 'Assets.car'):
                require(data.startswith(b'BOMStore'), 'Missing compiled icon catalog')
            elif ICON_PNG.fullmatch(name):
                require(data.startswith(b'\x89PNG\r\n\x1a\n') and data.endswith(b'IEND\xaeB\x60\x82'),
                        'Invalid compiled PNG')
    return dict(ipaSHA256=hashlib.sha256(raw).hexdigest(), size=len(raw), sdk=SDK, minimumIOS=MINIMUM,
                architecture='arm64', signingState=signing, activityMarks=7, alternateIcons=len(ALTERNATES),
                bundleIdentifier=brand['bundleIdentifier'], version=brand['version'], build=brand['build'])


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('ipa', type=Path)
    args = parser.parse_args()
    try:
        print(json.dumps(inspect(args.ipa), sort_keys=True))
    except InvalidPackage as error:
        raise SystemExit('Device inspection failed: ' + str(error)) from None
    except Exception:
        raise SystemExit('Device inspection failed: unreadable archive, metadata or source inputs') from None
