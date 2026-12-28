"""Builds the Android patch of a -fix release from its APK: all of its code, without the parts that must not change.

    python3 tools/hotfix/android_patch.py NEW.apk OUT.patch 3.0.0=OLD.apk [3.0.0-fix=OLDER.apk ...]

The result is a gzipped APK signed with the release key (KEYSTORE_FILE and friends); the app refuses any other
signature. Versions whose icons, layouts, resource numbers or manifest differ are left out; without any left,
no patch is written.
"""
import gzip
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from zipfile import ZIP_DEFLATED, ZIP_STORED, ZipFile, ZipInfo

SIGNATURE = re.compile(r'META-INF/(MANIFEST\.MF|.*\.(SF|RSA|DSA|EC))')


def tool(name):
    sdk = Path(os.environ.get('ANDROID_HOME') or os.environ.get('ANDROID_SDK_ROOT') or Path.home() / 'Android/Sdk')
    found = [path for path in (sdk / 'build-tools').glob(f'*/{name}') if re.fullmatch(r'[\d.]+', path.parent.name)]
    return str(max(found, key=lambda path: tuple(map(int, path.parent.name.split('.')))))


def manifest(apk):
    text = subprocess.run([tool('aapt2'), 'dump', 'xmltree', '--file', 'AndroidManifest.xml', str(apk)],
                          check=True, capture_output=True, text=True).stdout
    return [re.sub(r'\(line=\d+\)', '', line) for line in text.splitlines() if ':versionCode(' not in line and ':versionName(' not in line]


def differences(old, new):
    """What an installed `old` would be missing if it ran the code of `new`."""
    found = []
    if old.read('resources.arsc') != new.read('resources.arsc'):
        found.append('resource numbers')
    crc = [{i.filename: i.CRC for i in apk.infolist() if i.filename.startswith('res/')} for apk in (old, new)]
    if crc[0] != crc[1]:
        found.append('files in res/')
    libraries = [{i.filename for i in apk.infolist() if i.filename.startswith('lib/')} for apk in (old, new)]
    if libraries[0] != libraries[1]:
        found.append('native libraries')
    return found


def contents(new, bases):
    """Name and stored-or-deflated for everything that goes into the patch."""
    old = [{i.filename: i.CRC for i in base.infolist()} for base in bases]
    for info in new.infolist():
        name = info.filename
        if info.is_dir() or name.startswith(('res/', 'lib/', 'assets/dexopt/')) or SIGNATURE.fullmatch(name):
            continue
        if name.startswith('assets/') and all(base.get(name) == info.CRC for base in old):
            continue
        # Uncompressed code is mapped from the file instead of being unpacked into memory.
        yield name, ZIP_STORED if name.endswith(('.dex', '.arsc')) else ZIP_DEFLATED


def pack(new, bases, target):
    with ZipFile(target, 'w') as out:
        for name, method in contents(new, bases.values()):
            out.writestr(ZipInfo(name), new.read(name), method)
        out.writestr(ZipInfo('hotfix-from'), '\n'.join(bases) + '\n')


def sign(source, target):
    aligned = source.with_suffix('.aligned')
    subprocess.run([tool('zipalign'), '-f', '4', str(source), str(aligned)], check=True)
    subprocess.run([tool('apksigner'), 'sign', '--ks', os.environ['KEYSTORE_FILE'], '--ks-pass', 'env:KEYSTORE_PASSWORD',
                    '--ks-key-alias', os.environ['KEY_ALIAS'], '--key-pass', 'env:KEY_PASSWORD',
                    '--min-sdk-version', '29', '--v1-signing-enabled', 'false', '--out', str(target), str(aligned)], check=True)


def main(new_path, target, *pairs):
    target = Path(target)
    usable = {}
    new_manifest = manifest(new_path)
    with ZipFile(new_path) as new:
        for pair in pairs:
            version, path = pair.split('=', 1)
            old = ZipFile(path)
            found = differences(old, new) + ([] if manifest(path) == new_manifest else ['the manifest'])
            if found:
                print(f'android: {version} needs a full install, different: {", ".join(found)}', file=sys.stderr)
            else:
                usable[version] = old
        if not usable:
            print('android: no patch', file=sys.stderr)
            return
        with tempfile.TemporaryDirectory() as folder:
            unsigned, signed = Path(folder) / 'patch.zip', Path(folder) / 'patch.apk'
            pack(new, usable, unsigned)
            sign(unsigned, signed)
            target.write_bytes(gzip.compress(signed.read_bytes(), 9, mtime=0))
    target.with_name(target.name + '.from').write_text('\n'.join(usable) + '\n')
    print(f'{target.name}: {target.stat().st_size} bytes, from {", ".join(usable)}')


if __name__ == '__main__':
    main(*sys.argv[1:])
