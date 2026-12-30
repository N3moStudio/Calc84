"""Generate an Xcode project from the production app, core and Activity sources.

Use prepare_mega.py --simulator for the default simulator host. For an unsigned
Release device project, run prepare_mega.py without flags in a clean checkout
and then pass --device-project here. Both paths use the production MEGA SDK.
"""
from pathlib import Path
import json
import os
import argparse
import plistlib
import shutil
import subprocess
from home_icons import catalog, ALTERNATES, PRIMARY
from review_gates import PHONE
from prepare_math import build_math

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--variant', choices=['A', 'B'], default='A')
parser.add_argument('--build-only', action='store_true', help='Generate a second project without creating another simulator')
parser.add_argument('--device-only', action='store_true', help='Use another disposable simulator with this generated project.')
parser.add_argument('--device-project', action='store_true', help='Generate the unsigned arm64 iPhone/iPad project without test targets.')
options = parser.parse_args()
if options.device_project:
    if options.build_only or options.device_only or options.variant != 'A':
        parser.error('--device-project cannot be combined with simulator options')
    output = root / '.build/device'
else:
    output = root / ('.build/simulator-B' if options.variant == 'B' else '.build/simulator')


def create_device():
    inventory = json.loads(subprocess.check_output(['xcrun', 'simctl', 'list', '--json']))
    runtime = os.environ['CALC84_SIMULATOR_RUNTIME']
    assert any(r['identifier'] == runtime and r.get('isAvailable') for r in inventory['runtimes']), 'Required iOS simulator runtime unavailable'
    # Use a disposable device, not a runner-image device with stale migration state.
    device_type = next(d for d in inventory['devicetypes'] if d['name'] == PHONE)
    udid = subprocess.check_output(['xcrun', 'simctl', 'create', 'Calc84 CI', device_type['identifier'], runtime], text=True).strip()
    device = {'name': f'Calc84 CI ({PHONE})', 'udid': udid, 'deviceTypeIdentifier': device_type['identifier']}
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
for directory in ('Sources', 'Vendor') if options.device_project else ('Sources', 'Vendor', 'Tests'):
    (engine / directory).symlink_to(root / directory, target_is_directory=True)

build_math(engine, 'aarch64-apple-ios' if options.device_project else 'aarch64-apple-ios-sim')

# Reuse the production core/native dependency targets. Calc84 is compiled by the
# Xcode app target so XCTest can launch it as a real application, not a library.
manifest = (root / 'Package.swift').read_text()
start = manifest.index('    products: [')
end = manifest.index('    dependencies: cryptoPackages,', start)
manifest = manifest[:start] + '    products: [.library(name: "Engine", targets: ["CalcCore", "CalcMega"])],\n' + manifest[end:]
start = manifest.index('        .target(\n            name: "Calc84"')
end = manifest.index('        .target(name: "MEGACore"', start)
manifest = manifest[:start] + manifest[end:]
if options.device_project:
    # Keep every production target, even if a prior local test exported
    # CALC84_CORE_ONLY. Omit the test target and the test-only target filter.
    start = manifest.index('        .testTarget(')
    end = manifest.index('    swiftLanguageModes:', start)
    manifest = manifest[:start] + '    ],\n' + manifest[end:]
(engine / 'Package.swift').write_text(manifest)

# A root Resources directory makes Apple's bundle classifier treat the app as
# a different bundle layout. Keep the exact resource-relative paths one level
# below the asset folder for Bundle.module lookups in both Xcode hosts.
assets = output / ('AppAssets' if options.device_project else 'SimulatorAssets')
resource_type = 'AppResources' if options.device_project else 'SimulatorResources'
adapter = output / (resource_type + '.swift')
shutil.copytree(root / 'Sources/Calc84/Resources', assets / 'Resources')
adapter.write_text(f'''import Foundation
struct {resource_type} {{
    var resourceURL: URL? {{ Bundle.main.resourceURL?.appendingPathComponent("{assets.name}") }}
    func url(forResource name: String, withExtension ext: String, subdirectory: String) -> URL? {{
        resourceURL?.appendingPathComponent(subdirectory).appendingPathComponent(name).appendingPathExtension(ext)
    }}
}}
extension Bundle {{ static let module = {resource_type}() }}
''')
info = plistlib.loads((root / 'Sources/Calc84/Info.plist').read_bytes())
info.update(CFBundleIdentifier='$(PRODUCT_BUNDLE_IDENTIFIER)', CFBundleExecutable='$(EXECUTABLE_NAME)',
            CFBundleName='Calc84', CFBundleIconFile='AppIcon', CFBundlePackageType='APPL', CFBundleInfoDictionaryVersion='6.0')
with (output / 'Info.plist').open('wb') as stream:
    plistlib.dump(info, stream)

settings = {'SWIFT_VERSION': '5.0', 'IPHONEOS_DEPLOYMENT_TARGET': '17.0',
            'CODE_SIGN_IDENTITY': '-', 'CODE_SIGNING_ALLOWED': 'YES', 'TARGETED_DEVICE_FAMILY': '1,2'}
settings['LIBRARY_SEARCH_PATHS'] = ['$(inherited)', str(engine / '.build/math/ios')]
spec = {'name': 'Calc84Simulator', 'options': {'deploymentTarget': {'iOS': '17.0'}},
        'settings': {'base': settings, 'configs': {
            'Debug': {'SWIFT_ACTIVE_COMPILATION_CONDITIONS': '$(inherited) DEBUG'}}},
        'packages': {'Engine': {'path': str(engine)}},
        'targets': {
            'Calc84': {'type': 'application', 'platform': 'iOS',
                'sources': [{'path': str(root / 'Sources/Calc84'), 'excludes': ['Info.plist', 'Resources', 'PrivacyInfo.xcprivacy']},
                            {'path': str(adapter)},
                            {'path': str(root / 'AppIcon.png'), 'buildPhase': 'resources'},
                            {'path': str(assets), 'type': 'folder', 'buildPhase': 'resources'},
                            {'path': str(root / 'Sources/Calc84/PrivacyInfo.xcprivacy'), 'buildPhase': 'resources'}],
                'dependencies': [{'package': 'Engine', 'product': 'Engine'}],
                'settings': {'base': {'PRODUCT_BUNDLE_IDENTIFIER': 'studio.n3mo.calc84',
                                     'INFOPLIST_FILE': str(output / 'Info.plist')}}}},
        'schemes': {'Calc84': {'build': {'targets': {'Calc84': 'all'}}}}}
if options.device_project:
    spec['name'] = 'Calc84Device'
    spec['options']['defaultConfig'] = 'Release'
    spec['settings'] = {'base': dict(settings, ARCHS='arm64', ONLY_ACTIVE_ARCH='NO',
        SDKROOT='iphoneos', SUPPORTED_PLATFORMS='iphoneos', ENABLE_TESTABILITY='NO', COMPRESS_PNG_FILES='NO',
        CODE_SIGN_IDENTITY='', CODE_SIGNING_ALLOWED='NO', CODE_SIGNING_REQUIRED='NO')}
else:
    sample_info = dict(CFBundleIdentifier='$(PRODUCT_BUNDLE_IDENTIFIER)', CFBundleExecutable='$(EXECUTABLE_NAME)',
                       CFBundleName='FilesSampleExporter', CFBundleDisplayName='Calc84 Samples', CFBundlePackageType='APPL',
                       CFBundleInfoDictionaryVersion='6.0', CFBundleShortVersionString='1.0', CFBundleVersion='1',
                       UILaunchScreen={}, UIFileSharingEnabled=True, LSSupportsOpeningDocumentsInPlace=True)
    with (output / 'SampleInfo.plist').open('wb') as stream:
        plistlib.dump(sample_info, stream)
    spec['targets'].update({
            'FilesSampleExporter': {'type': 'application', 'platform': 'iOS',
                'sources': [str(root / 'Tests/FilesSampleExporter')],
                'dependencies': [{'package': 'Engine', 'product': 'Engine'}],
                'settings': {'base': {'PRODUCT_BUNDLE_IDENTIFIER': 'studio.n3mo.files-sample-exporter',
                                     'INFOPLIST_FILE': str(output / 'SampleInfo.plist')}}},
            'Calc84AppTests': {'type': 'bundle.unit-test', 'platform': 'iOS',
                'sources': [str(root / 'Tests/Calc84AppTests'), str(root / 'Activity/ActivityViews.swift')],
                'dependencies': [{'target': 'Calc84'}, {'package': 'Engine', 'product': 'Engine'}],
                'settings': {'base': {'PRODUCT_BUNDLE_IDENTIFIER': 'studio.n3mo.calc84.apptests',
                                     'SWIFT_ACTIVE_COMPILATION_CONDITIONS': '$(inherited) CALC84_WIDGET_VIEWS_TEST',
                                     'GENERATE_INFOPLIST_FILE': 'YES', 'TEST_HOST': '$(BUILT_PRODUCTS_DIR)/Calc84.app/Calc84',
                                     'BUNDLE_LOADER': '$(TEST_HOST)'}}},
            'Calc84UITests': {'type': 'bundle.ui-testing', 'platform': 'iOS',
                'sources': [str(root / 'Tests/Calc84UITests'),
                            {'path': str(root / 'AppIcon.png'), 'buildPhase': 'resources'}],
                'dependencies': [{'target': 'Calc84'}],
                'settings': {'base': {'PRODUCT_BUNDLE_IDENTIFIER': 'studio.n3mo.calc84.uitests',
                                     'GENERATE_INFOPLIST_FILE': 'YES', 'TEST_TARGET_NAME': 'Calc84'}}}})
    scheme = spec['schemes']['Calc84']
    scheme['build']['targets'].update({name: ['test'] for name in ('FilesSampleExporter', 'Calc84UITests', 'Calc84AppTests')})
    scheme['test'] = {'targets': ['Calc84AppTests', 'Calc84UITests'], 'gatherCoverageData': False}
# Embed a native WidgetKit extension, sharing only the ActivityKit public schema.
widget_info = dict(CFBundleIdentifier='$(PRODUCT_BUNDLE_IDENTIFIER)', CFBundleExecutable='$(EXECUTABLE_NAME)',
                   CFBundleDisplayName='Calc84', CFBundleName='$(PRODUCT_NAME)', CFBundlePackageType='XPC!',
                   CFBundleInfoDictionaryVersion='6.0', CFBundleVersion=info['CFBundleVersion'],
                   CFBundleShortVersionString=info['CFBundleShortVersionString'],
                   NSExtension={'NSExtensionPointIdentifier': 'com.apple.widgetkit-extension'})
(output / 'ActivityInfo.plist').write_bytes(plistlib.dumps(widget_info))
spec['targets']['CalculatorActivity'] = {
    'type': 'app-extension', 'platform': 'iOS',
    'sources': [str(root / 'Activity'), str(root / 'Sources/Calc84/ActivityTypes.swift'),
                str(root / 'Sources/Calc84/CameraShortcut.swift'), str(root / 'Sources/Calc84/CameraIcon.swift'),
                {'path': str(root / 'Icons/CameraIcons.xcassets'), 'buildPhase': 'resources'}],
    'settings': {'base': {'PRODUCT_BUNDLE_IDENTIFIER': 'studio.n3mo.calc84.activity',
                          'INFOPLIST_FILE': str(output / 'ActivityInfo.plist'),
                          'APPLICATION_EXTENSION_API_ONLY': 'YES', 'SKIP_INSTALL': 'YES'}}}
spec['targets']['Calc84']['dependencies'].append({'target': 'CalculatorActivity', 'embed': True})
# Build the same icon sets that the device package compiles with actool.
target = spec['targets']['Calc84']
target['sources'].append({'path': str(root / 'Icons/CameraIcons.xcassets'), 'buildPhase': 'resources'})
target['sources'].append({'path': str(catalog(output)), 'buildPhase': 'resources'})
target['settings']['base'].update(ASSETCATALOG_COMPILER_APPICON_NAME=PRIMARY,
                                  ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES=' '.join(ALTERNATES))
if not options.device_project:
    # Use the same synthetic picker fixture as the old app independently of its Home Screen icon.
    fixture = output / 'Picker' / 'AppIcon.png'
    fixture.parent.mkdir()
    shutil.copyfile(root / 'Icons/Classic.png', fixture)
    spec['targets']['Calc84UITests']['sources'][-1]['path'] = str(fixture)
    # Generated contact sheet used only by the disposable gallery test window.
    spec['targets']['Calc84AppTests']['sources'].append({
        'path': str(root / 'Tests/Fixtures/Scenery.jpg'), 'buildPhase': 'resources'})
    if options.variant == 'B':
        # Isolate the comparison style to simulator builds only.
        for name in ['Calc84', 'Calc84UITests']:
            spec['targets'][name]['settings']['base']['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] = '$(inherited) CALC84_REVIEW_B'
    for fixture in sorted((root / '.build/media').glob('qa-*.mp4')):
        spec['targets']['Calc84AppTests']['sources'].append({'path': str(fixture), 'buildPhase': 'resources'})
(output / 'project.json').write_text(json.dumps(spec, indent=2))
subprocess.run(['xcodegen', 'generate', '--spec', str(output / 'project.json'), '--project', str(output)], check=True)
if options.build_only or options.device_project:
    raise SystemExit(0)
create_device()
