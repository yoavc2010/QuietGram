"""Build a separate, ignored project for one Instagram handle."""
from pathlib import Path
import re
import sys
import tempfile

root = Path(__file__).resolve().parent
handle = input('Instagram username (no password or token): ').strip().lower().lstrip('@')
if not re.fullmatch(r'[a-z0-9_](?:[a-z0-9_.]{0,28}[a-z0-9_])?', handle) or '..' in handle:
    sys.exit('Use 1–30 letters, digits, single internal periods or underscores.')
build = root / '.build'
build.mkdir(exist_ok=True)
target = Path(tempfile.mkdtemp(prefix='local-', dir=build))
project = target / 'QuietGram.xcodeproj'
project.mkdir()
(project / 'project.pbxproj').write_bytes((root / 'project.pbxproj').read_bytes())
for src in [*root.glob('*.swift'), root / 'Guard.js']:
    if src.name.endswith('Checks.swift'):
        continue
    lines = src.read_text(encoding='utf-8').splitlines(keepends=True)
    for i, line in enumerate(lines):
        if 'quietgram_example' not in line:
            continue
        value = handle
        if src.name == 'Guard.js' and r'\/quietgram_example' in line or (src.name == 'Guard.js' and r'(?:quietgram_example' in line):
            value = handle.replace('.', r'\.')
        lines[i] = line.replace('quietgram_example', value)
    (target / src.name).write_text(''.join(lines), encoding='utf-8')
print(f'Open this local copy in Xcode: {project}')
