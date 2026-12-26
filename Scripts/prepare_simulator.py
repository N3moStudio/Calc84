"""Generate a simulator-only Xcode host from the production sources, without test bypasses.

The normal IPA remains built by xtool. This host uses the real MEGA simulator
slice, real encryption and normal setup UI; no mock provider or unlock hook.
"""
from pathlib import Path
import json
import os
import argparse
import plistlib
import shutil
import subprocess
from home_icons import catalog, ALTERNATES, PRIMARY

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--variant', choices=['A', 'B'], default='A')
parser.add_argument('--build-only', action='store_true', help='Generate a second project without creating another simulator')
parser.add_argument('--device-only', action='store_true', help='Use another disposable simulator with this generated project.')
options = parser.parse_args()
output = root / ('.build/simulator-B' if options.variant == 'B' else '.build/simulator')


def create_device():
    inventory = json.loads(subprocess.check_output(['xcrun', 'simctl', 'list', '--json']))
    runtime = os.environ['CALC84_SIMULATOR_RUNTIME']
    assert any(r['identifier'] == runtime and r.get('isAvailable') for r in inventory['runtimes']), 'Required iOS simulator runtime unavailable'
    # Use a disposable device, not a runner-image device with stale migration state.
    device_type = next(d for d in inventory['devicetypes'] if d['name'] == 'iPhone 17 Pro')
    udid = subprocess.check_output(['xcrun', 'simctl', 'create', 'Calc84 CI', device_type['identifier'], runtime], text=True).strip()
    device = {'name': 'Calc84 CI (iPhone 17 Pro)', 'udid': udid, 'deviceTypeIdentifier': device_type['identifier']}
    (output / 'device.json').write_text(json.dumps({'runtime': runtime, **device}, indent=2))
    (output / 'device-id.txt').write_text(device['udid'])
    print('Simulator:', device['name'], runtime)


if options.device_only:
    assert not options.build_only and options.variant == 'A'
    assert (output / 'Calc84Simulator.xcodeproj').is_dir()
    create_device()
    raise SystemExit(0)

engine = output / 'Engine'
engine.mkdir(parents=True, exist_ok=True)
for directory in ('Sources', 'Vendor', 'Tests'):
    (engine / directory).symlink_to(root / directory, target_is_directory=True)

# Reuse the production core/native dependency targets. Calc84 is compiled by the
# Xcode app target so XCTest can launch it as a real application, not a library.
manifest = (root / 'Package.swift').read_text()
start = manifest.index('    products: [')
end = manifest.index('    dependencies: cryptoPackages,', start)
manifest = manifest[:start] + '    products: [.library(name: "Engine", targets: ["CalcCore", "CalcMega"])],\n' + manifest[end:]
start = manifest.index('        .target(\n            name: "Calc84"')
end = manifest.index('        .target(name: "MEGACore"', start)
manifest = manifest[:start] + manifest[end:]
(engine / 'Package.swift').write_text(manifest)

# A root Resources directory makes Apple's bundle classifier treat the app as
# a different bundle layout. Keep the exact resource-relative paths one level
# below SimulatorAssets. This adapter is only in the generated simulator host.
assets = output / 'SimulatorAssets'
shutil.copytree(root / 'Sources/Calc84/Resources', assets / 'Resources')
(output / 'SimulatorResources.swift').write_text('''import Foundation
struct SimulatorResources {
    var resourceURL: URL? { Bundle.main.resourceURL?.appendingPathComponent("SimulatorAssets") }
    func url(forResource name: String, withExtension ext: String, subdirectory: String) -> URL? {
        resourceURL?.appendingPathComponent(subdirectory).appendingPathComponent(name).appendingPathExtension(ext)
    }
}
extension Bundle { static let module = SimulatorResources() }
''')
info = plistlib.loads((root / 'Sources/Calc84/Info.plist').read_bytes())
info.update(CFBundleIdentifier='$(PRODUCT_BUNDLE_IDENTIFIER)', CFBundleExecutable='$(EXECUTABLE_NAME)',
            CFBundleName='Calc84', CFBundleIconFile='AppIcon', CFBundlePackageType='APPL', CFBundleInfoDictionaryVersion='6.0')
with (output / 'Info.plist').open('wb') as stream:
    plistlib.dump(info, stream)

sample_info = dict(CFBundleIdentifier='$(PRODUCT_BUNDLE_IDENTIFIER)', CFBundleExecutable='$(EXECUTABLE_NAME)',
                   CFBundleName='FilesSampleExporter', CFBundleDisplayName='Calc84 Samples', CFBundlePackageType='APPL',
                   CFBundleInfoDictionaryVersion='6.0', CFBundleShortVersionString='1.0', CFBundleVersion='1',
                   UILaunchScreen={}, UIFileSharingEnabled=True, LSSupportsOpeningDocumentsInPlace=True)
with (output / 'SampleInfo.plist').open('wb') as stream:
    plistlib.dump(sample_info, stream)

settings = {'SWIFT_VERSION': '5.0', 'IPHONEOS_DEPLOYMENT_TARGET': '17.0',
            'CODE_SIGN_IDENTITY': '-', 'CODE_SIGNING_ALLOWED': 'YES', 'TARGETED_DEVICE_FAMILY': '1,2'}
spec = {'name': 'Calc84Simulator', 'options': {'deploymentTarget': {'iOS': '17.0'}},
        'settings': {'base': settings, 'configs': {
            'Debug': {'SWIFT_ACTIVE_COMPILATION_CONDITIONS': '$(inherited) DEBUG'}}},
        'packages': {'Engine': {'path': str(engine)}},
        'targets': {
            'Calc84': {'type': 'application', 'platform': 'iOS',
                'sources': [{'path': str(root / 'Sources/Calc84'), 'excludes': ['Info.plist', 'Resources', 'PrivacyInfo.xcprivacy']},
                            {'path': str(output / 'SimulatorResources.swift')},
                            {'path': str(root / 'AppIcon.png'), 'buildPhase': 'resources'},
                            {'path': str(assets), 'type': 'folder', 'buildPhase': 'resources'},
                            {'path': str(root / 'Sources/Calc84/PrivacyInfo.xcprivacy'), 'buildPhase': 'resources'}],
                'dependencies': [{'package': 'Engine', 'product': 'Engine'}],
                'settings': {'base': {'PRODUCT_BUNDLE_IDENTIFIER': 'studio.n3mo.calc84',
                                     'INFOPLIST_FILE': str(output / 'Info.plist')}}},
            'FilesSampleExporter': {'type': 'application', 'platform': 'iOS',
                'sources': [str(root / 'Tests/FilesSampleExporter')],
                'dependencies': [{'package': 'Engine', 'product': 'Engine'}],
                'settings': {'base': {'PRODUCT_BUNDLE_IDENTIFIER': 'studio.n3mo.files-sample-exporter',
                                     'INFOPLIST_FILE': str(output / 'SampleInfo.plist')}}},
            'Calc84AppTests': {'type': 'bundle.unit-test', 'platform': 'iOS',
                'sources': [str(root / 'Tests/Calc84AppTests')],
                'dependencies': [{'target': 'Calc84'}, {'package': 'Engine', 'product': 'Engine'}],
                'settings': {'base': {'PRODUCT_BUNDLE_IDENTIFIER': 'studio.n3mo.calc84.apptests',
                                     'GENERATE_INFOPLIST_FILE': 'YES', 'TEST_HOST': '$(BUILT_PRODUCTS_DIR)/Calc84.app/Calc84',
                                     'BUNDLE_LOADER': '$(TEST_HOST)'}}},
            'Calc84UITests': {'type': 'bundle.ui-testing', 'platform': 'iOS',
                'sources': [str(root / 'Tests/Calc84UITests'),
                            {'path': str(root / 'AppIcon.png'), 'buildPhase': 'resources'}],
                'dependencies': [{'target': 'Calc84'}],
                'settings': {'base': {'PRODUCT_BUNDLE_IDENTIFIER': 'studio.n3mo.calc84.uitests',
                                     'GENERATE_INFOPLIST_FILE': 'YES', 'TEST_TARGET_NAME': 'Calc84'}}}},
        'schemes': {'Calc84': {'build': {'targets': {'Calc84': 'all', 'FilesSampleExporter': ['test'], 'Calc84UITests': ['test'], 'Calc84AppTests': ['test']}},
                    'test': {'targets': ['Calc84AppTests', 'Calc84UITests'], 'gatherCoverageData': False}}}}
# Embed a native WidgetKit extension, sharing only the ActivityKit public schema.
widget_info = dict(CFBundleIdentifier='$(PRODUCT_BUNDLE_IDENTIFIER)', CFBundleExecutable='$(EXECUTABLE_NAME)',
                   CFBundleDisplayName='Calc84', CFBundleName='$(PRODUCT_NAME)', CFBundlePackageType='XPC!',
                   CFBundleInfoDictionaryVersion='6.0', CFBundleVersion=info['CFBundleVersion'],
                   CFBundleShortVersionString=info['CFBundleShortVersionString'],
                   NSExtension={'NSExtensionPointIdentifier': 'com.apple.widgetkit-extension'})
(output / 'ActivityInfo.plist').write_bytes(plistlib.dumps(widget_info))
spec['targets']['CalculatorActivity'] = {
    'type': 'app-extension', 'platform': 'iOS',
    'sources': [str(root / 'Activity'), str(root / 'Sources/Calc84/ActivityTypes.swift')],
    'settings': {'base': {'PRODUCT_BUNDLE_IDENTIFIER': 'studio.n3mo.calc84.activity',
                          'INFOPLIST_FILE': str(output / 'ActivityInfo.plist'),
                          'APPLICATION_EXTENSION_API_ONLY': 'YES', 'SKIP_INSTALL': 'YES'}}}
spec['targets']['Calc84']['dependencies'].append({'target': 'CalculatorActivity', 'embed': True})
# Build the same icon sets that the device package compiles with actool.
target = spec['targets']['Calc84']
target['sources'].append({'path': str(catalog(output)), 'buildPhase': 'resources'})
target['settings']['base'].update(ASSETCATALOG_COMPILER_APPICON_NAME=PRIMARY,
                                  ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES=' '.join(ALTERNATES))
# Use the same synthetic picker fixture as the old app independently of its Home Screen icon.
fixture = output / 'Picker' / 'AppIcon.png'
fixture.parent.mkdir()
shutil.copyfile(root / 'Icons/Classic.png', fixture)
spec['targets']['Calc84UITests']['sources'][-1]['path'] = str(fixture)
if options.variant == 'B':
    # Isolate the comparison style to simulator builds only.
    for name in ['Calc84', 'Calc84UITests']:
        spec['targets'][name]['settings']['base']['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] = '$(inherited) CALC84_REVIEW_B'
for fixture in sorted((root / '.build/media').glob('qa-*.mp4')):
    spec['targets']['Calc84AppTests']['sources'].append({'path': str(fixture), 'buildPhase': 'resources'})
(output / 'project.json').write_text(json.dumps(spec, indent=2))
subprocess.run(['xcodegen', 'generate', '--spec', str(output / 'project.json'), '--project', str(output)], check=True)
if options.build_only:
    raise SystemExit(0)
create_device()
