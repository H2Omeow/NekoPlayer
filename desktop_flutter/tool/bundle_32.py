"""What the 32-bit Windows and Linux builds have in common.

The Flutter tool has no 32-bit desktop targets, but Dart kernel files and assets do not depend on the
processor. So both builds start from a normal 64-bit release build and take the engine from a package.
"""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess

from check_artifact import JIT_ASSETS, JIT_TARGETS


ROOT = Path(__file__).resolve().parents[1]


def run(arguments, **options):
    print("+", " ".join(map(str, arguments)), flush=True)
    subprocess.run([str(argument) for argument in arguments], check=True, **options)


def plugin_class(pubspec, platform):
    """flutter.plugin.platforms.<platform>.pluginClass, without needing a YAML parser."""
    path, found = [], None
    for line in pubspec.splitlines():
        match = re.match(r"^( *)([A-Za-z_]\w*):\s*(.*?)\s*$", line)
        if not match:
            continue
        indent, key, value = len(match[1]), match[2], match[3]
        path = [entry for entry in path if entry[0] < indent] + [(indent, key)]
        if [entry[1] for entry in path] == ["flutter", "plugin", "platforms", platform, "pluginClass"]:
            found = value.strip("'\"")
    return None if found in (None, "", "none") else found


def native_plugins(dependencies, platform):
    plugins = []
    for entry in json.loads(dependencies.read_text(encoding="utf-8"))["plugins"].get(platform, []):
        directory = Path(entry["path"])
        name = plugin_class((directory / "pubspec.yaml").read_text(encoding="utf-8"), platform)
        if name and entry.get("native_build", True) and (directory / platform).is_dir():
            plugins.append((entry["name"], directory, name))
    return plugins


def header_name(cls):
    """MediaKitVideoPlugin -> media_kit_video_plugin, as the Flutter tool names the plugin headers."""
    return re.sub(r"(?<!^)(?=[A-Z])", "_", cls).lower()


def plugin_rules(plugins, platform):
    """The part of generated_plugins.cmake that builds the plugins."""
    lines = []
    for name, directory, _ in plugins:
        lines += [
            f'add_subdirectory("{(directory / platform).as_posix()}" plugins/{name})',
            f"target_link_libraries(${{BINARY_NAME}} PRIVATE {name}_plugin)",
            f"list(APPEND PLUGIN_BUNDLED_LIBRARIES $<TARGET_FILE:{name}_plugin>)",
            f"list(APPEND PLUGIN_BUNDLED_LIBRARIES ${{{name}_bundled_libraries}})",
        ]
    return lines


def flutter_version():
    version = re.search(r"^version: ((\d+)\.(\d+)\.(\d+)[^+\s]*\+(\d+))$", (ROOT / "pubspec.yaml").read_text(), re.MULTILINE)
    if not version:
        raise ValueError("pubspec.yaml has no version with a build number")
    return version.groups()


def generated_config(engine, application, data):
    values = {
        "NEKO_ENGINE_DIR": engine, "FLUTTER_ICU_DATA_FILE": data / "icudtl.dat",
        "AOT_LIBRARY": application, "PROJECT_BUILD_DIR": f"{data}/",
    }
    names = ("FLUTTER_VERSION", *(f"FLUTTER_VERSION_{part}" for part in ("MAJOR", "MINOR", "PATCH", "BUILD")))
    values.update(zip(names, flutter_version()))
    return "".join(f'set({name} "{value}")\n' for name, value in values.items())


def flutter_sdk(path):
    """The Flutter checkout that `flutter` on PATH belongs to, unless one was given."""
    if path:
        return path.resolve()
    program = shutil.which("flutter")
    if not program:
        raise ValueError("Flutter is not on PATH; pass --flutter with the path of the SDK")
    return Path(program).resolve().parents[1]


def compile_kernel(sdk, destination):
    """Compile the application to the kernel file that a release engine with a JIT loads."""
    cache = sdk / "bin/cache"
    suffix = ".exe" if os.name == "nt" else ""
    frontend = sorted(cache.glob("artifacts/engine/*/frontend_server_aot.dart.snapshot"))
    if not frontend:
        raise ValueError(f"{sdk} has no front end; run a 64-bit release build with it first")
    configuration = ROOT / ".dart_tool/package_config.json"
    # Written by the 64-bit build. It registers the Dart side of the plugins before main() runs.
    registrant = (ROOT / ".dart_tool/flutter_build/dart_plugin_registrant.dart").as_uri()
    destination.parent.mkdir(parents=True, exist_ok=True)
    run([cache / ("dart-sdk/bin/dartaotruntime" + suffix), frontend[0],
         "--sdk-root", f"{(cache / 'artifacts/engine/common/flutter_patched_sdk_product').as_posix()}/",
         "--target=flutter", "--no-print-incremental-dependencies", "--no-embed-source-text",
         "-Ddart.vm.profile=false", "-Ddart.vm.product=true", "--packages", configuration, "--output-dill", destination,
         "--source", registrant, "--source", "package:flutter/src/dart_plugin_registrant.dart",
         f"-Dflutter.dart_plugin_registrant={registrant}", "package:nekoplayer_desktop/main.dart"])


def engine_package(arguments):
    engine = arguments.engine.resolve()
    target = json.loads((engine / "BUILD-INFO.json").read_text(encoding="utf-8"))["target"]
    if target != arguments.target:
        raise ValueError(f"Engine package is for {target}, not {arguments.target}")
    return engine


def dart_code(arguments, engine, build_directory):
    """Make the Dart part of the bundle. Returns the AOT library ("" without one) and the data directory.

    Dart cannot compile ahead of time for x86. That bundle carries a kernel file instead, which the engine
    compiles while it runs. It is compiled from the sources again, because app.dill went through the
    optimizations for ahead-of-time compilers.
    """
    data = arguments.data.resolve()
    if not (data / "flutter_assets/AssetManifest.bin").is_file():
        raise ValueError(f"{data} is not the data directory of a Flutter desktop build")
    build_directory.mkdir(parents=True, exist_ok=True)
    if arguments.target in JIT_TARGETS:
        staged = build_directory / "data"
        shutil.rmtree(staged, ignore_errors=True)
        shutil.copytree(data / "flutter_assets", staged / "flutter_assets")
        shutil.copy2(data / "icudtl.dat", staged)
        blob = staged.parent / JIT_ASSETS[0]
        if arguments.kernel:
            shutil.copy2(arguments.kernel, blob)
        else:
            compile_kernel(flutter_sdk(arguments.flutter), blob)
        return "", staged
    if not arguments.kernel:
        raise ValueError("--kernel is required: the app.dill of the 64-bit build")
    application = build_directory / ("libapp.so" if arguments.target.startswith("linux-") else "app.so")
    snapshot = engine / "gen_snapshot" / ("windows-x64/gen_snapshot.exe" if os.name == "nt" else "linux-x64/gen_snapshot")
    run([snapshot, "--deterministic", "--snapshot_kind=app-aot-elf", f"--elf={application}", "--strip", arguments.kernel.resolve()])
    return application, data


def add_licenses(engine, bundle):
    """The license texts of the prebuilt libraries, and where to find their sources."""
    if (engine / "licenses").is_dir():
        shutil.copytree(engine / "licenses", bundle / "licenses", dirs_exist_ok=True)


def add_arguments(parser, platform):
    parser.add_argument("target", choices=(f"{platform}-arm", f"{platform}-x86"))
    parser.add_argument("--engine", type=Path, required=True, help="unpacked 32-bit engine package")
    parser.add_argument("--kernel", type=Path, help="arm: app.dill from .dart_tool/flutter_build/*/ of the 64-bit build; "
                                                    "x86: a ready kernel_blob.bin, compiled from the sources if missing")
    parser.add_argument("--flutter", type=Path, help="x86: Flutter SDK, by default the one on PATH")
    parser.add_argument("--data", type=Path, required=True, help="data directory of the 64-bit release bundle (flutter_assets, icudtl.dat)")
    parser.add_argument("--plugins", type=Path, default=ROOT / ".flutter-plugins-dependencies")
    parser.add_argument("--build-directory", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("cmake", nargs="*", help="extra CMake options after --")
