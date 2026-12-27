"""Build one small, dependency-free calculator library for the selected Swift package."""
from pathlib import Path
import argparse
import os
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def build_math(package, target=None):
    # Xcode generates distinct Engine packages for simulator and device. A host
    # test library must never satisfy an iOS link, or vice versa.
    output = package / '.build' / 'math' / ('ios' if target else 'host')
    output.mkdir(parents=True, exist_ok=True)
    source = package / 'Sources/CalcMath/evaluator.rs'
    options = ['--target', target] if target else []
    with tempfile.TemporaryDirectory(dir=output) as tmp:
        folder = Path(tmp)
        archive = folder / 'math.a'
        subprocess.run(['rustc', '--edition=2021', '--crate-type=staticlib', *options,
                        '-Cpanic=abort', '-Copt-level=3', '-Clto=fat', '-Ccodegen-units=1',
                        str(source), '-o', str(archive)], check=True,
                       env=dict(os.environ, IPHONEOS_DEPLOYMENT_TARGET='17.0'))
        # LTO produces a single object including core. Use the platform compiler
        # runtime already linked by Swift, avoiding duplicate Rust builtins.
        ar = shutil.which('llvm-ar') or 'ar'
        members = subprocess.check_output([ar, '-t', archive], text=True).splitlines()
        obj, = [name for name in members if name.endswith('.o') and 'evaluator.' in name]
        with (folder / 'math.o').open('wb') as stream:
            subprocess.run([ar, '-p', archive, obj], stdout=stream, check=True)
        lib = folder / 'libcalc84_math.a'
        subprocess.run([ar, 'rcs', lib, folder / 'math.o'], check=True)
        lib.replace(output / lib.name)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--device', action='store_true')
    args = parser.parse_args()
    build_math(ROOT, 'aarch64-apple-ios' if args.device else None)
