"""Fails an iOS IPA that App Store Connect would reject for nested bundles.

An app extension must not contain a Frameworks directory, nested framework,
app/extension bundle or dylib; it loads the host app's frameworks through its runpath
(`@executable_path/../../Frameworks`). The host app must embed the Flutter
runtime and the Dart program exactly once.
"""
import sys
import zipfile
from pathlib import PurePosixPath

REQUIRED_HOST_FRAMEWORKS = ('App.framework', 'Flutter.framework')


def validate_entries(names):
    paths = [PurePosixPath(name) for name in names]
    apps = {p.parts[1] for p in paths if len(p.parts) > 1 and p.parts[0] == 'Payload' and p.parts[1].endswith('.app')}
    if len(apps) != 1:
        raise ValueError('IPA must contain exactly one Payload/*.app')
    app = apps.pop()
    problems = []
    for path in paths:
        parts = path.parts
        if len(parts) < 5 or parts[:3] != ('Payload', app, 'PlugIns') or not parts[3].endswith('.appex'):
            continue
        inner = parts[4:]
        if inner[0] == 'Frameworks':
            problems.append(f'{parts[3]} contains a Frameworks directory')
        elif any(part.endswith(('.framework', '.app', '.appex')) for part in inner[:-1]) or path.name.endswith('.dylib'):
            problems.append(f'{parts[3]} contains a nested bundle')
    for framework in REQUIRED_HOST_FRAMEWORKS:
        prefix = ('Payload', app, 'Frameworks', framework)
        if not any(p.parts[:4] == prefix for p in paths):
            problems.append(f'{app} does not embed {framework}')
    if problems:
        raise ValueError('; '.join(sorted(set(problems))))


def main(argv):
    if len(argv) != 2:
        raise SystemExit('usage: verify_ios_ipa.py <path.ipa>')
    with zipfile.ZipFile(argv[1]) as archive:
        validate_entries(archive.namelist())
    print('IPA bundle layout is valid')


if __name__ == '__main__':
    main(sys.argv)
