"""Portable synthetic IPA validation tests. No app builds, signing material or device data."""
import hashlib
from pathlib import Path
import plistlib
import stat
import struct
import tempfile
import unittest
import warnings
import zipfile

from inspect_device import (APP, APP_PROMPTS, WIDGET, EXECUTABLES, RESOURCES, SOURCE, ALTERNATES,
                            InvalidPackage, inspect, source_resources)


def binary(platform=2, sdk=0x1a0200, minimum=0x110000, cpu=0x0100000c, signature=b''):
    load = struct.pack('<6I', 0x32, 24, platform, minimum, sdk, 0)
    load += struct.pack('<II16s48x', 0x19, 72, b'__TEXT') + struct.pack('<IIQQ', 0x80000028, 24, 152, 0)
    text = b'\0'.join((*APP_PROMPTS, b'nooo come back and do sum mathhh', b'studio.n3mo.calc84.camera.control'))
    if signature:
        load += struct.pack('<4I', 0x1d, 16, 32 + len(load) + 16 + len(text), len(signature))
    header = struct.pack('<8I', 0xfeedfacf, cpu, 0, 2, 3 + bool(signature), len(load), 0, 0)
    return header + load + text + signature


def metadata(widget):
    info = plistlib.loads((SOURCE / 'Info.plist').read_bytes())
    name = 'CalculatorActivity' if widget else 'Calc84'
    info.update(CFBundleIdentifier='studio.n3mo.calc84' + ('.activity' if widget else ''),
                CFBundleName=name, CFBundleExecutable=name, CFBundlePackageType='XPC!' if widget else 'APPL',
                DTSDKName='iphoneos26.2', DTPlatformName='iphoneos', UIDeviceFamily=[1, 2],
                CFBundleSupportedPlatforms=['iPhoneOS'], MinimumOSVersion='17.0')
    if widget:
        info['NSExtension'] = {'NSExtensionPointIdentifier': 'com.apple.widgetkit-extension'}
        for key in list(info):
            if key.endswith('UsageDescription'):
                del info[key]
    else:
        for key in ('CFBundleIcons', 'CFBundleIcons~ipad'):
            info[key] = {'CFBundlePrimaryIcon': {'CFBundleIconName': 'AppIcon'},
                         'CFBundleAlternateIcons': {n: {'CFBundleIconName': n} for n in ALTERNATES}}
    return info


class InspectionTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.path = Path(temporary.name) / 'sample.ipa'
        self.files = {n: p.read_bytes() for n, p in source_resources().items()}
        self.files.update({APP + 'Assets.car': b'BOMStore synthetic',
                           WIDGET + 'Assets.car': b'BOMStore synthetic',
                           APP + 'PrivacyInfo.xcprivacy': (SOURCE / 'PrivacyInfo.xcprivacy').read_bytes(),
                           APP + 'AppIcon60x60@2x.png': self.files[APP + 'AppIcon.png'],
                           APP + 'PkgInfo': b'APPL????'})
        for folder, executable in zip((APP, WIDGET), EXECUTABLES):
            self.files[executable] = binary()
            self.files[folder + 'Info.plist'] = plistlib.dumps(metadata(folder == WIDGET), fmt=plistlib.FMT_BINARY)
            self.files[folder + 'Metadata.appintents/version.json'] = b'{"version":1}'
            self.files[folder + 'Metadata.appintents/extract.actionsdata'] = (
                b'{"actions":["OpenCameraIntent","CameraWidgetSettings"]}' if folder == WIDGET
                else b'{"actions":["OpenCameraIntent"]}')

    def package(self, replacements=None, mode=None, duplicate=False):
        files = {**self.files, **(replacements or {})}
        with zipfile.ZipFile(self.path, 'w') as archive:
            for name, data in files.items():
                if data is None:
                    continue
                entry = zipfile.ZipInfo(name)
                default = stat.S_IFREG | (0o755 if name in EXECUTABLES else 0o644)
                entry.external_attr = (mode or {}).get(name, default) << 16
                archive.writestr(entry, data)
            if duplicate:
                with warnings.catch_warnings():
                    warnings.simplefilter('ignore', UserWarning)
                    archive.writestr(APP + 'Info.plist', b'duplicate')
        return self.path

    def test_only_restore_existing_unsigned_resource_files(self):
        from stage_device_resources import stage
        folder = self.path.parent
        for name, source in source_resources().items():
            path = folder / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(source.read_bytes())
        self.assertEqual(stage(folder), [])
        mark = WIDGET + 'Division.png'
        original = (folder / mark).read_bytes()
        (folder / mark).write_bytes(b'changed')
        self.assertEqual(stage(folder), [mark])
        self.assertEqual((folder / mark).read_bytes(), original)
        signature = folder / APP / '_CodeSignature'
        signature.mkdir()
        with self.assertRaises(InvalidPackage):
            stage(folder)
        signature.rmdir()
        (folder / mark).unlink()
        with self.assertRaises(InvalidPackage):
            stage(folder)
        (folder / mark).symlink_to(folder / APP / 'AppIcon.png')
        with self.assertRaises(InvalidPackage):
            stage(folder)

    def test_byte_exact_read_only_digest(self):
        path = self.package()
        original = path.read_bytes()
        report = inspect(path)
        self.assertEqual(report['ipaSHA256'], hashlib.sha256(original).hexdigest())
        self.assertEqual(report['signingState'], {'Calc84': 'unsigned', 'CalculatorActivity': 'unsigned'})
        self.assertEqual(path.read_bytes(), original)
        self.assertEqual(list(path.parent.iterdir()), [path])

    def test_required_prompts_exist_in_the_app_and_cannot_be_omitted(self):
        source = b'\n'.join(p.read_bytes() for p in SOURCE.rglob('*.swift'))
        for prompt in APP_PROMPTS:
            with self.subTest(prompt=prompt):
                self.assertIn(prompt, source)
                incomplete = binary().replace(prompt, b'')
                with self.assertRaisesRegex(InvalidPackage, 'Missing expected app features'):
                    inspect(self.package({EXECUTABLES[0]: incomplete}))

    def test_backup_picker_does_not_offer_retired_share_routes(self):
        for message in (b'Receive Backup from Files', b'Receive without the Picker',
                        b'Or share from Files', b'Sharing from Files is also available.'):
            with self.subTest(message=message), self.assertRaisesRegex(InvalidPackage, 'Retired share UI'):
                inspect(self.package({EXECUTABLES[0]: binary() + message}))

    def test_camera_is_a_control_inside_the_original_extension(self):
        stripped = binary().replace(b'studio.n3mo.calc84.camera.control', b'')
        with self.assertRaisesRegex(InvalidPackage, 'Missing camera control'):
            inspect(self.package({EXECUTABLES[1]: stripped}))
        with self.assertRaisesRegex(InvalidPackage, 'Missing compiled icon catalog'):
            inspect(self.package({WIDGET + 'Assets.car': b'wrong'}))
        info = metadata(False)
        info['NSUserActivityTypes'] = ['other']
        with self.assertRaisesRegex(InvalidPackage, 'Invalid application metadata'):
            inspect(self.package({APP + 'Info.plist': plistlib.dumps(info)}))
        for key in ('NSCameraUsageDescription', 'NSMicrophoneUsageDescription',
                    'NSPhotoLibraryUsageDescription', 'NSPhotoLibraryAddUsageDescription'):
            with self.subTest(key=key), self.assertRaisesRegex(InvalidPackage, 'foreground application'):
                inspect(self.package({WIDGET + 'Info.plist': plistlib.dumps({**metadata(True), key: 'camera'})}))

    def test_only_the_two_generated_camera_intent_files_per_bundle(self):
        for bundle in (APP, WIDGET):
            prefix = bundle + 'Metadata.appintents/'
            for suffix, data in (('version.json', None), ('extract.actionsdata', None),
                                 ('extra.json', b'{}'), ('version.json', b'broken'),
                                 ('version.json', b'[]'), ('version.json', b'{}'),
                                 ('extract.actionsdata', b'{"actions":["OtherIntent"]}'),
                                 ('extract.actionsdata', b'OpenCameraIntent CameraWidgetSettings UpgradeWitness')):
                with self.subTest(bundle=bundle, name=suffix, data=data), self.assertRaises(InvalidPackage):
                    inspect(self.package({prefix + suffix: data}))
        with self.assertRaisesRegex(InvalidPackage, 'configurable camera'):
            inspect(self.package({WIDGET + 'Metadata.appintents/extract.actionsdata':
                                  self.files[APP + 'Metadata.appintents/extract.actionsdata']}))

    def test_no_extra_payload_even_when_disguised(self):
        for name in ['other.app/Info.plist', '../data', 'embedded.mobileprovision', 'recipient.pem',
                     'qa-video.mp4', 'profile.der', 'Folders/credentials', 'plugIns/Other.appex/Info.plist',
                     'PlugIns/Calc84AppTests.xctest/x', 'FilesSampleExporter.app/Info.plist']:
            with self.subTest(name=name), self.assertRaises(InvalidPackage):
                inspect(self.package({APP + name: b'unexpected'}))
        for marker in (b'UpgradeWitness', b'Calc84UITests', b'-----BEGIN PRIVATE KEY-----\n' + b'x' * 48):
            with self.assertRaises(InvalidPackage):
                inspect(self.package({EXECUTABLES[1]: binary() + marker}))

    def test_link_duplicate_permission_and_crc(self):
        for mode in (stat.S_IFLNK | 0o777, stat.S_IFREG | 0o644):
            with self.assertRaises(InvalidPackage):
                inspect(self.package(mode={EXECUTABLES[1]: mode}))
        with self.assertRaises(InvalidPackage):
            inspect(self.package(duplicate=True))
        path = self.package()
        path.write_bytes(path.read_bytes().replace(b'BOMStore synthetic', b'BOMStore corrupted'))
        with self.assertRaises(zipfile.BadZipFile):
            inspect(path)

    def test_require_source_assets_notices_and_seven_marks(self):
        for name in [APP + 'PrivacyInfo.xcprivacy', APP + 'Assets.car', APP + 'AppIcon.png',
                     RESOURCES + 'ThirdParty/Calc84-Notice.txt', RESOURCES + 'NativeSettingsKit/Elsepin-MIT.txt',
                     RESOURCES + 'Icons/Folded84.png', RESOURCES + 'Calc84Icon.png',
                     *(WIDGET + n + '.png' for n in ('Division', *ALTERNATES))]:
            with self.subTest(name=name), self.assertRaises(InvalidPackage):
                inspect(self.package({name: None}))
        with self.assertRaises(InvalidPackage):
            inspect(self.package({WIDGET + 'Classic.png': self.files[WIDGET + 'Division.png']}))

    def test_identity_capabilities_and_alternate_icons(self):
        for folder, key, value in [(WIDGET, 'CFBundleIdentifier', 'wrong'), (WIDGET, 'NSExtension', {}),
                                   (APP, 'CFBundleVersion', '0'), (WIDGET, 'DTSDKName', 'iphoneos26.0'),
                                   (APP, 'UIFileSharingEnabled', True), (APP, 'CFBundleIcons~ipad', {}),
                                   (APP, 'CFBundleDocumentTypes', [{}]), (APP, 'UTExportedTypeDeclarations', [])]:
            info = metadata(folder == WIDGET)
            info[key] = value
            with self.subTest(key=key), self.assertRaises(InvalidPackage):
                inspect(self.package({folder + 'Info.plist': plistlib.dumps(info)}))

    def test_camera_microphone_and_photos_descriptions_survive_packaging(self):
        for key in ('NSCameraUsageDescription', 'NSMicrophoneUsageDescription',
                    'NSPhotoLibraryUsageDescription', 'NSPhotoLibraryAddUsageDescription'):
            for value in (None, '', 'unapproved text'):
                info = metadata(False)
                if value is None:
                    info.pop(key)
                else:
                    info[key] = value
                with self.subTest(key=key, value=value), self.assertRaisesRegex(InvalidPackage, 'application metadata'):
                    inspect(self.package({APP + 'Info.plist': plistlib.dumps(info)}))

    def test_both_binaries_must_target_arm64_ios_17_sdk_26_2(self):
        for name in EXECUTABLES:
            for data in (binary(platform=7), binary(sdk=0x1a0100), binary(minimum=0x120000),
                         binary(cpu=0x01000007), binary()[:40], binary()[:36] + bytes(8)):
                with self.subTest(name=name), self.assertRaises(InvalidPackage):
                    inspect(self.package({name: data}))

    def test_only_plain_linker_adhoc_accepted(self):
        def signature(flags=2, slot=0, count=1, team=0):
            return struct.pack('>9I32xI', 0xfade0cc0, 72, count, slot, 20, 0xfade0c02, 52, 0x20200, flags, team)
        report = inspect(self.package({EXECUTABLES[0]: binary(signature=signature())}))
        self.assertEqual(report['signingState']['Calc84'], 'adhoc')
        for bad in (signature(flags=0), signature(team=1), signature(slot=5), signature(count=2), b'invalid'):
            with self.assertRaises(InvalidPackage):
                inspect(self.package({EXECUTABLES[1]: binary(signature=bad)}))


if __name__ == '__main__':
    unittest.main()
