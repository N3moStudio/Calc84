"""Verify the icon suite, or export it with Node.js 20+ and @resvg/resvg-js 2.6.2."""
from pathlib import Path
import argparse
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--check', action='store_true', help='verify artwork without changing any files')
args = parser.parse_args()
subprocess.run(['node', str(Path(__file__).with_name('icon.cjs'))] + (['--check'] if args.check else []), check=True)
