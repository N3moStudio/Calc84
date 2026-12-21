"""Share the icon catalog between the Xcode application target and the unsigned xtool build."""
import argparse
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
PRIMARY = 'AppIcon'
ALTERNATES = ('Folded84', 'FourKeys', 'CEquals', 'TwinBars', 'Split84', 'Classic')
SOURCES = {PRIMARY: ROOT/'AppIcon.png', **{key: ROOT/'Icons'/(key + '.png') for key in ALTERNATES}}
PREFIX = 'Payload/Calc84.app/'


def catalog(folder):
    assets = folder / 'HomeIcons.xcassets'
    assets.mkdir()
    metadata = {'version': 1, 'author': 'xcode'}
    (assets/'Contents.json').write_text(json.dumps({'info': metadata}))
    for key, path in SOURCES.items():
        group = assets / (key + '.appiconset')
        group.mkdir()
        shutil.copyfile(path, group / path.name)
        entry = dict(idiom='universal', platform='ios', size='1024x1024', filename=path.name)
        (group/'Contents.json').write_text(json.dumps(dict(info=metadata, images=[entry])))
    return assets


def compile_icons(folder):
    """xtool uses SwiftPM resources, so run the Apple asset compiler for its top-level catalog."""
    if sys.platform != 'darwin':
        # Standalone PNG entries keep the cross-build route usable without Apple's asset compiler.
        def entry(key):
            return {'CFBundleIconFiles': [key]}
        icons = dict(CFBundlePrimaryIcon=entry(PRIMARY),
                     CFBundleAlternateIcons={key: entry(key) for key in ALTERNATES})
        return {'CFBundleIcons': icons, 'CFBundleIcons~ipad': icons}, {
            SOURCES[key].name: SOURCES[key].read_bytes() for key in ALTERNATES}
    assets = catalog(folder)
    partial = folder/'compiled.plist'
    output = folder/'icons'
    output.mkdir()
    command = ['xcrun', '--sdk', 'iphoneos', 'actool', str(assets), '--compile', str(output),
               '--platform', 'iphoneos', '--minimum-deployment-target', '17.0',
               '--target-device', 'iphone', '--target-device', 'ipad',
               '--app-icon', PRIMARY, '--output-partial-info-plist', str(partial)]
    for name in ALTERNATES:
        command.extend(['--alternate-app-icon', name])
    subprocess.run(command, check=True)
    contents = plistlib.loads(partial.read_bytes())
    keys = {k: v for k, v in contents.items() if k in ('CFBundleIcons', 'CFBundleIcons~ipad')}
    files = {p.name: p.read_bytes() for p in output.iterdir()
             if p.is_file() and (p.name == 'Assets.car' or p.suffix == '.png')}
    assert files.get('Assets.car'), 'Missing compiled app icon catalog'
    return keys, files


def validate(info, files, compiled):
    for key in ('CFBundleIcons', 'CFBundleIcons~ipad'):
        icons = info[key]
        assert set(icons['CFBundleAlternateIcons']) == set(ALTERNATES), key
        for name, entry in {PRIMARY: icons['CFBundlePrimaryIcon'], **icons['CFBundleAlternateIcons']}.items():
            if compiled and entry.get('CFBundleIconName'):
                assert entry['CFBundleIconName'] == name
            else:
                assert entry.get('CFBundleIconFiles'), name
                for stem in entry['CFBundleIconFiles']:
                    assert any(p.startswith(stem) and p.endswith('.png') for p in files), stem
    if compiled:
        assert 'Assets.car' in files


def package(path):
    with tempfile.TemporaryDirectory(dir=path.parent) as tmp:
        folder = Path(tmp)
        entries, icons = compile_icons(folder)
        final = folder / 'Calc84.ipa'
        with zipfile.ZipFile(path) as original:
            names = original.namelist()
            assert len(set(names)) == len(names) and all(n.startswith(PREFIX) or n == 'Payload/' for n in names)
            assert not any('/_CodeSignature/' in n or n.endswith('.mobileprovision') for n in names)
            assert not any(PREFIX + name in names for name in icons), 'Icon resource collision'
            info = plistlib.loads(original.read(PREFIX + 'Info.plist'))
            assert info['CFBundleIdentifier'] == 'studio.n3mo.calc84'
            assert original.read(PREFIX + 'AppIcon.png') == SOURCES[PRIMARY].read_bytes()
            info.update(entries)
            validate(info, set(icons) | {'AppIcon.png'}, sys.platform == 'darwin')
            with zipfile.ZipFile(final, 'x', zipfile.ZIP_DEFLATED) as out:
                for member in original.infolist():
                    content = original.read(member)
                    if member.filename == PREFIX + 'Info.plist':
                        content = plistlib.dumps(info, fmt=plistlib.FMT_BINARY)
                    out.writestr(member, content)
                for name, data in icons.items():
                    out.writestr(PREFIX + name, data)
        with zipfile.ZipFile(final) as archive:
            assert archive.testzip() is None
            validate(plistlib.loads(archive.read(PREFIX + 'Info.plist')),
                     {n[len(PREFIX):] for n in archive.namelist()}, sys.platform == 'darwin')
        os.replace(final, path)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('ipa', type=Path)
    package(parser.parse_args().ipa)
