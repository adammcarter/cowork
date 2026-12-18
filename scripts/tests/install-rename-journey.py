"""The installer's rename step, run by bash against fake built binaries.

The final step of scripts/install.sh (from the --version probe on) runs under
a temporary prefix with a predecessor cowork that says 0.1.0. Installing 0.2.0
moves the predecessor to cowork-v1 and puts the new build at cowork; the
same version installed again replaces cowork by rename and leaves cowork-v1
alone. Nothing outside the temporary prefix is touched.
"""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
installer = (root / 'scripts/install.sh').read_text()
marker = 'version="$("$tmp" --version)"'
assert marker in installer, 'the installer no longer probes the incoming version'
step = installer[installer.index(marker):]
PRELUDE = 'set -euo pipefail\nsay() { :; }\ndie() { echo "$*" >&2; exit 1; }\n'


def fake(path, version):
    path.write_text(f'#!/bin/sh\necho {version}\n')
    path.chmod(0o755)


def version(path):
    return subprocess.run([str(path)], capture_output=True, text=True, check=True).stdout.strip()


def install(bin_dir, version_said):
    incoming = bin_dir / '.cowork.incoming'
    fake(incoming, version_said)
    script = PRELUDE + f'bin="{bin_dir}"\ntmp="{incoming}"\n' + step
    subprocess.run(['/bin/bash', '-c', script], stdout=subprocess.DEVNULL, check=True)


with tempfile.TemporaryDirectory(prefix='cinstall-', dir='/tmp') as temporary:
    bin_dir = Path(temporary) / 'bin'
    bin_dir.mkdir()
    fake(bin_dir / 'cowork', '0.1.0')
    install(bin_dir, '0.2.0')
    assert '0.1.0' in (bin_dir / 'cowork-v1').read_text(), 'a differing predecessor is kept as cowork-v1'
    assert version(bin_dir / 'cowork') == '0.2.0', 'the new build is cowork'
    install(bin_dir, '0.2.0')
    assert '0.1.0' in (bin_dir / 'cowork-v1').read_text(), 'cowork-v1 is never overwritten'
    assert version(bin_dir / 'cowork') == '0.2.0', 'a same version is replaced'

print('install rename: green')
