"""Install the approved raw files into a fresh, unsigned Xcode staging tree."""
from pathlib import Path
from inspect_device import APP, WIDGET, ROOT, require, source_resources


def stage(root):
    # Xcode may re-encode standalone artwork. Keep the original exports for
    # app lookups and for the seven extension marks. Leave Assets.car alone.
    root = root.resolve(strict=True)
    for name in (APP, WIDGET):
        folder = root / name
        require(folder.is_dir() and folder.resolve() == folder, 'Missing or linked bundle')
        for path in ('_CodeSignature', 'embedded.mobileprovision'):
            require(not (folder / path).exists(), 'Refusing to stage a signed bundle')
    resources = source_resources()
    destinations = {}
    for name, source in resources.items():
        dest = root / name
        require(dest.is_file() and dest.resolve() == dest and dest.stat().st_nlink == 1,
                'Missing or linked Xcode resource')
        require(source.resolve() == source and source.is_file(), 'Invalid source resource')
        destinations[dest] = source
    changed = []
    for dest, source in destinations.items():
        original = source.read_bytes()
        if dest.read_bytes() != original:
            # Copy via a new file in the staging directory to avoid editing
            # a potentially shared build output or following a symbolic link.
            temp = dest.with_suffix(dest.suffix + '.staging')
            with temp.open('xb') as stream:
                stream.write(original)
            temp.replace(dest)
            changed.append(str(dest.relative_to(root)))
        require(dest.read_bytes() == original, 'Resource staging failed')
    return changed


if __name__ == '__main__':
    for name in stage(ROOT / '.build/device'):
        print('Restored original resource', name)
