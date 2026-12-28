"""What the 32-bit Windows and Linux builds have in common.

The Flutter tool has no 32-bit desktop targets, but Dart kernel files and assets do not depend on the
processor. So both builds take them from the 64-bit release build, and the engine from a package.
"""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tarfile

from check_artifact import JIT_ASSETS, JIT_TARGETS
from download import fetch_verified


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
    version = re.search(r"^version: ((\d+)\.(\d+)\.(\d+)[^+\s]*\+(\d+))$", (ROOT / "pubspec.yaml").read_text(encoding="utf-8"), re.MULTILINE)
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


def assemble(sdk, platform, directory):
    """Compile the Dart code and collect the assets, like a 64-bit release build for "linux" or "windows".

    Only this part of such a build is needed, and it runs anywhere: the Windows code can be compiled on Linux.
    Returns app.dill and the data directory. Without a platform only the latter is of use.
    """
    host = "windows" if os.name == "nt" else "linux"
    shutil.rmtree(directory, ignore_errors=True)
    directory.mkdir(parents=True)

    def make(system, rule, output):
        run([sdk / "bin" / ("flutter.bat" if os.name == "nt" else "flutter"), "assemble", "--no-version-check", f"--output={output}",
             f"-dTargetPlatform={system}-x64", "-dBuildMode=release", "-dTargetFile=lib/main.dart", "-dTreeShakeIcons=false", rule], cwd=ROOT)
        # Intermediate files stay in a directory that Flutter names after the options, and records here.
        return ROOT / ".dart_tool/flutter_build" / (output / ".last_build_id").read_text(encoding="utf-8").strip() / "app.dill"

    data = directory / "data"
    kernel = make(host, f"release_bundle_{host}-x64_assets", data)
    if platform not in (None, host):
        # The assets are the same for both. The code is not: Platform.isWindows and the like are constants in it.
        kernel = make(platform, "kernel_snapshot_program", directory / "kernel")
    shutil.copy2(sdk / f"bin/cache/artifacts/engine/{host}-x64/icudtl.dat", data)
    return kernel, data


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


def download_engine(target, directory):
    """The engine package that native/engine32.json pins. How they are made: tools/engine32/README.md."""
    pins = json.loads((ROOT / "native/engine32.json").read_text(encoding="utf-8"))
    checksum = pins["sha256"][target]
    # Named after the checksum, so that a new package never mixes with an old one.
    unpacked = directory / checksum[:16]
    if not (unpacked / target / "BUILD-INFO.json").is_file():
        archive = fetch_verified(pins["url"].format(target=target), directory / f"engine-{target}.tar.xz", checksum)
        shutil.rmtree(unpacked, ignore_errors=True)
        with tarfile.open(archive) as packed:
            packed.extractall(unpacked, filter="data")
    return unpacked / target


def engine_package(arguments):
    engine = arguments.engine.resolve() if arguments.engine else download_engine(arguments.target, ROOT / "build/engine32")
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
    kernel = arguments.kernel
    if arguments.data:
        data = arguments.data.resolve()
    else:
        ahead_of_time = arguments.target not in JIT_TARGETS
        assembled, data = assemble(flutter_sdk(arguments.flutter), arguments.target.split("-")[0] if ahead_of_time else None,
                                   build_directory / "dart")
        kernel = kernel or (assembled if ahead_of_time else None)
    if not (data / "flutter_assets/AssetManifest.bin").is_file():
        raise ValueError(f"{data} is not the data directory of a Flutter desktop build")
    build_directory.mkdir(parents=True, exist_ok=True)
    if arguments.target in JIT_TARGETS:
        staged = build_directory / "data"
        shutil.rmtree(staged, ignore_errors=True)
        shutil.copytree(data / "flutter_assets", staged / "flutter_assets")
        shutil.copy2(data / "icudtl.dat", staged)
        blob = staged.parent / JIT_ASSETS[0]
        if kernel:
            shutil.copy2(kernel, blob)
        else:
            compile_kernel(flutter_sdk(arguments.flutter), blob)
        return "", staged
    if not kernel:
        raise ValueError("--data needs --kernel with it: the app.dill of the same 64-bit build")
    application = build_directory / ("libapp.so" if arguments.target.startswith("linux-") else "app.so")
    snapshot = engine / "gen_snapshot" / ("windows-x64/gen_snapshot.exe" if os.name == "nt" else "linux-x64/gen_snapshot")
    run([snapshot, "--deterministic", "--snapshot_kind=app-aot-elf", f"--elf={application}", "--strip", kernel.resolve()])
    return application, data


def add_licenses(engine, bundle):
    """The license texts of the prebuilt libraries, and where to find their sources."""
    if (engine / "licenses").is_dir():
        shutil.copytree(engine / "licenses", bundle / "licenses", dirs_exist_ok=True)


def add_arguments(parser, platform):
    parser.add_argument("target", choices=(f"{platform}-arm", f"{platform}-x86"))
    parser.add_argument("--engine", type=Path, help="unpacked 32-bit engine package, downloaded if missing")
    parser.add_argument("--flutter", type=Path, help="Flutter SDK that compiles the Dart code, by default the one on PATH")
    parser.add_argument("--data", type=Path, help="use the data directory of a finished 64-bit release bundle (flutter_assets, icudtl.dat)")
    parser.add_argument("--kernel", type=Path, help="arm: app.dill from .dart_tool/flutter_build/*/ of that 64-bit build; "
                                                    "x86: a ready kernel_blob.bin, compiled from the sources if missing")
    parser.add_argument("--plugins", type=Path, default=ROOT / ".flutter-plugins-dependencies")
    parser.add_argument("--build-directory", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("cmake", nargs="*", help="extra CMake options after --")
