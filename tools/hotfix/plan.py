"""Decides which installed versions can move to a -fix release with a small patch instead of a full install.

A patch only carries the compiled app code (plus, on Android, a few text assets). It fits an installed version
only if nothing else has changed since: no icons, layouts, permissions, native code, libraries or Flutter version.
Every path that is not known to be harmless counts as such a change, so a new kind of file means a full install.

    python3 tools/hotfix/plan.py              what this commit could patch, and what is in the way
"""
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
DESKTOP_TARGETS = ('windows-x64', 'windows-arm64', 'windows-arm', 'linux-x64', 'linux-arm64', 'linux-arm')
VERSION = re.compile(r'(\d+\.\d+\.\d+)(?:-fix(?:\.(\d+))?)?')

# Never part of what users install.
UNSHIPPED = ('docs/', 'deploy/', 'tools/', 'i18n/', 'kitkat/', 'desktop/', 'app/src/test/', 'app/src/kitkat/',
             'desktop_flutter/test/', 'shared_assets/test_data/', 'desktop_flutter/tool/test_', 'desktop_flutter/README', 'README', 'LICENSE',
             'THIRD_PARTY_NOTICES.md', '.gitignore', '.gitattributes', 'app/version.properties')
ALLOWED = {
    # Avatar frames are loaded straight from the installed package, all other assets go through Hotfix.open.
    'android': UNSHIPPED + ('app/src/main/java/', 'app/src/modern/', 'app/src/main/assets/', 'shared_assets/',
                            '.github/', 'desktop_flutter/'),
    'desktop': UNSHIPPED + ('desktop_flutter/lib/', 'app/', 'gradle', 'build.gradle.kts', 'settings.gradle.kts',
                            '.github/workflows/publish.yml',
                            '.github/workflows/release.yml', '.github/workflows/checks.yml'),
}
BLOCKED = {'android': ('shared_assets/assets/frames/',), 'desktop': ()}


def order(version):
    """3.0.0 < 3.0.0-fix < 3.0.0-fix.2; None for anything that is not a stable or fix version."""
    match = VERSION.fullmatch(version)
    if not match:
        return None
    return match[1], 0 if '-fix' not in version else int(match[2] or 1)


def bases(version, tags):
    """Released versions with the same number that are older than this one, oldest first."""
    core, serial = order(version) or (None, 0)
    if not serial:
        return []
    found = [(order(tag[1:])[1], tag[1:]) for tag in tags if tag.startswith('v') and (order(tag[1:]) or ('',))[0] == core]
    return [name for number, name in sorted(found) if number < serial]


def blocking(platform, paths):
    return [path for path in paths
            if path.startswith(BLOCKED[platform]) or not path.startswith(ALLOWED[platform])]


def git(*arguments):
    return subprocess.run(('git', '-C', str(ROOT)) + arguments, check=True, capture_output=True, text=True).stdout


def changed(base):
    paths = git('diff', '--name-only', '--no-renames', f'v{base}', 'HEAD').splitlines()
    pubspec = 'desktop_flutter/pubspec.yaml'
    if pubspec in paths:
        # The version number itself always changes.
        without = [re.sub(r'(?m)^version: .*$', '', git('show', f'{revision}:{pubspec}')) for revision in (f'v{base}', 'HEAD')]
        if without[0] == without[1]:
            paths.remove(pubspec)
    return paths


def plan(version):
    """{'android': [...], 'desktop': [...]}: the installed versions a patch for `version` works on."""
    result = {'android': [], 'desktop': []}
    for base in bases(version, git('tag', '--list', 'v*').split()):
        paths = changed(base)
        for platform in result:
            if not (stop := blocking(platform, paths)):
                result[platform].append(base)
            else:
                print(f'{platform}: {base} needs a full install because of {", ".join(stop[:5])}'
                      + (f' and {len(stop) - 5} more' if len(stop) > 5 else ''), file=sys.stderr)
    return result


def write_index(version, directory, possible=None):
    """Writes hotfix.json for the patches in `directory` and deletes those no installed version can use.

    Returns the names that belong to the release: nothing at all for a normal release."""
    directory = Path(directory)
    possible = plan(version) if possible is None else possible
    index = {'version': version}
    for target in ('android',) + DESKTOP_TARGETS:
        path = directory / f'NekoPlayer-v{version}-{target}.patch'
        if not path.exists():
            continue
        # The Android patch says itself which versions it was built for (tools/hotfix/android_patch.py).
        listed = path.with_name(path.name + '.from')
        usable = possible['android' if target == 'android' else 'desktop']
        if listed.exists():
            usable = [base for base in listed.read_text().split() if base in usable]
            listed.unlink()
        if not usable:
            path.unlink()
            continue
        data = path.read_bytes()
        index[target] = {'from': usable, 'name': path.name, 'size': len(data), 'sha256': hashlib.sha256(data).hexdigest()}
    if len(index) == 1:
        return set()
    (directory / 'hotfix.json').write_text(json.dumps(index, indent=1) + '\n')
    return {entry['name'] for entry in index.values() if isinstance(entry, dict)} | {'hotfix.json'}


def current_version():
    values = dict(line.split('=', 1) for line in (ROOT / 'app/version.properties').read_text().splitlines() if '=' in line)
    return values['versionName']


if __name__ == '__main__':
    version = sys.argv[1] if len(sys.argv) > 1 else current_version()
    print(json.dumps({'version': version, **plan(version)}))
