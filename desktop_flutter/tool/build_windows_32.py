"""Build the 32-bit Windows bundles (windows-arm, windows-x86) on Linux with llvm-mingw.

The Flutter tool has no 32-bit Windows targets, but Dart kernel files and assets do not depend on the CPU.
So this starts from a normal `flutter build windows --release`: it turns that build's app.dill into 32-bit
code with the gen_snapshot from the 32-bit engine package, then builds the runner, the plugins and the
native libraries with CMake.

Dart cannot compile ahead of time for x86. That bundle carries a kernel file instead, which the engine
compiles while it runs. It is compiled from the sources again, because app.dill went through the
optimizations for ahead-of-time compilers.
"""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

from check_artifact import JIT_ASSETS, JIT_TARGETS, verify_bundle


ROOT = Path(__file__).resolve().parents[1]
SUPPORT = ROOT / "native/windows32"
TRIPLETS = {"windows-arm": "armv7-w64-mingw32", "windows-x86": "i686-w64-mingw32"}
# Its CMake rules download 64-bit libmpv and ANGLE archives; the engine package has the 32-bit ones.
PREBUILT_PLUGINS = {"media_kit_libs_windows_video"}
INCLUDE = re.compile(r'^[ \t]*#[ \t]*include[ \t]*[<"]([A-Za-z0-9_./]+)[>"]', re.MULTILINE)


def plugin_class(pubspec):
    """flutter.plugin.platforms.windows.pluginClass, without needing a YAML parser."""
    path, found = [], None
    for line in pubspec.splitlines():
        match = re.match(r"^( *)([A-Za-z_]\w*):\s*(.*?)\s*$", line)
        if not match:
            continue
        indent, key, value = len(match[1]), match[2], match[3]
        path = [entry for entry in path if entry[0] < indent] + [(indent, key)]
        if [entry[1] for entry in path] == ["flutter", "plugin", "platforms", "windows", "pluginClass"]:
            found = value.strip("'\"")
    return None if found in (None, "", "none") else found


def native_plugins(dependencies):
    plugins = []
    for entry in json.loads(dependencies.read_text(encoding="utf-8"))["plugins"].get("windows", []):
        directory = Path(entry["path"])
        name = plugin_class((directory / "pubspec.yaml").read_text(encoding="utf-8"))
        if name and entry.get("native_build", True) and (directory / "windows").is_dir():
            plugins.append((entry["name"], directory, name))
    return plugins


def patched(plugins, destination):
    """Copy the plugins that need changes for Clang and libc++, and apply the patches from native/windows32/patches."""
    result = []
    for name, directory, cls in plugins:
        patch = SUPPORT / "patches" / (name + ".patch")
        if patch.is_file():
            copy = destination / name
            shutil.rmtree(copy, ignore_errors=True)
            shutil.copytree(directory, copy, ignore=shutil.ignore_patterns("example", "test", ".dart_tool"))
            run(["patch", "-p1", "--batch", "--forward", "-i", patch], cwd=copy)
            directory = copy
        result.append((name, directory, cls))
    return result


def registrant(plugins):
    headers = "".join(f"#include <{name}/{re.sub(r'(?<!^)(?=[A-Z])', '_', cls).lower()}.h>\n" for name, _, cls in plugins)
    calls = "".join(f'  {cls}RegisterWithRegistrar(\n      registry->GetRegistrarForPlugin("{cls}"));\n' for _, _, cls in plugins)
    return ('#include "generated_plugin_registrant.h"\n\n' + headers
            + "\nvoid RegisterPlugins(flutter::PluginRegistry* registry) {\n" + calls + "}\n")


REGISTRANT_HEADER = """#ifndef GENERATED_PLUGIN_REGISTRANT_
#define GENERATED_PLUGIN_REGISTRANT_

#include <flutter/plugin_registry.h>

void RegisterPlugins(flutter::PluginRegistry* registry);

#endif  // GENERATED_PLUGIN_REGISTRANT_
"""


def plugin_rules(plugins):
    lines = ["set(PLUGIN_BUNDLED_LIBRARIES)"]
    if any(name in PREBUILT_PLUGINS for name, _, _ in plugins):
        lines += [
            'file(COPY "${NEKO_ENGINE_DIR}/libmpv/" DESTINATION "${CMAKE_BINARY_DIR}/libmpv")',
            "set(MEDIA_KIT_LIBS_AVAILABLE TRUE)",
            'list(APPEND PLUGIN_BUNDLED_LIBRARIES "${NEKO_ENGINE_DIR}/libmpv/libmpv-2.dll")',
        ]
    for name, directory, _ in plugins:
        if name in PREBUILT_PLUGINS:
            continue
        lines += [
            f'add_subdirectory("{(directory / "windows").as_posix()}" plugins/{name})',
            f"target_link_libraries(${{BINARY_NAME}} PRIVATE {name}_plugin)",
            f"list(APPEND PLUGIN_BUNDLED_LIBRARIES $<TARGET_FILE:{name}_plugin>)",
            f"list(APPEND PLUGIN_BUNDLED_LIBRARIES ${{{name}_bundled_libraries}})",
        ]
    return "\n".join(lines) + "\n"


def case_headers(directories, system_include, destination):
    """Windows file names ignore case, Linux ones do not: forward <Windows.h> to <windows.h> and so on."""
    system = {path.relative_to(system_include).as_posix().lower(): path.relative_to(system_include).as_posix()
              for path in system_include.rglob("*.h")}
    destination.mkdir(parents=True, exist_ok=True)
    created = []
    for directory in directories:
        for source in directory.rglob("*"):
            if source.suffix.lower() not in (".h", ".hpp", ".cc", ".cpp", ".c", ".rc"):
                continue
            for name in INCLUDE.findall(source.read_text(encoding="utf-8", errors="replace")):
                actual = system.get(name.lower())
                if actual and actual != name and not (destination / name).exists():
                    (destination / name).parent.mkdir(parents=True, exist_ok=True)
                    (destination / name).write_text(f"#include <{actual}>\n")
                    created.append(name)
    return created


def flutter_version():
    version = re.search(r"^version: ((\d+)\.(\d+)\.(\d+)[^+\s]*\+(\d+))$", (ROOT / "pubspec.yaml").read_text(), re.MULTILINE)
    if not version:
        raise ValueError("pubspec.yaml has no version with a build number")
    return version.groups()


def generated_config(engine, icu, application, assets_parent):
    full, major, minor, patch, build = flutter_version()
    values = {
        "NEKO_ENGINE_DIR": engine, "FLUTTER_VERSION": full, "FLUTTER_VERSION_MAJOR": major,
        "FLUTTER_VERSION_MINOR": minor, "FLUTTER_VERSION_PATCH": patch, "FLUTTER_VERSION_BUILD": build,
        "FLUTTER_ICU_DATA_FILE": icu, "AOT_LIBRARY": application, "PROJECT_BUILD_DIR": f"{assets_parent}/",
    }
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


def run(arguments, **options):
    print("+", " ".join(map(str, arguments)), flush=True)
    subprocess.run([str(argument) for argument in arguments], check=True, **options)


def build(arguments):
    engine, build_directory = arguments.engine.resolve(), arguments.build_directory.resolve()
    information = json.loads((engine / "BUILD-INFO.json").read_text(encoding="utf-8"))
    if information["target"] != arguments.target:
        raise ValueError(f"Engine package is for {information['target']}, not {arguments.target}")
    data = arguments.data.resolve()
    if not (data / "flutter_assets/AssetManifest.bin").is_file():
        raise ValueError(f"{data} is not the data directory of a Flutter Windows build")
    build_directory.mkdir(parents=True, exist_ok=True)

    if arguments.target in JIT_TARGETS:
        application = ""
        staged = build_directory / "data"
        shutil.rmtree(staged, ignore_errors=True)
        shutil.copytree(data / "flutter_assets", staged / "flutter_assets")
        shutil.copy2(data / "icudtl.dat", staged)
        data = staged
        blob = staged.parent / JIT_ASSETS[0]
        if arguments.kernel:
            shutil.copy2(arguments.kernel, blob)
        else:
            compile_kernel(flutter_sdk(arguments.flutter), blob)
    else:
        if not arguments.kernel:
            raise ValueError("--kernel is required: the app.dill of the 64-bit build")
        application = build_directory / "app.so"
        snapshot = engine / "gen_snapshot" / ("windows-x64/gen_snapshot.exe" if os.name == "nt" else "linux-x64/gen_snapshot")
        run([snapshot, "--deterministic", "--snapshot_kind=app-aot-elf", f"--elf={application}", "--strip", arguments.kernel.resolve()])

    plugins = patched(native_plugins(arguments.plugins.resolve()), build_directory / "plugins")
    managed = build_directory / "flutter"
    shutil.rmtree(managed, ignore_errors=True)
    shutil.copytree(SUPPORT / "flutter", managed)
    (managed / "generated_config.cmake").write_text(generated_config(engine, data / "icudtl.dat", application, data))
    (managed / "generated_plugins.cmake").write_text(plugin_rules(plugins))
    built = [plugin for plugin in plugins if plugin[0] not in PREBUILT_PLUGINS]
    (managed / "generated_plugin_registrant.cc").write_text(registrant(plugins if information.get("registersLibraries") else built))
    (managed / "generated_plugin_registrant.h").write_text(REGISTRANT_HEADER)

    triplet = TRIPLETS[arguments.target]
    compiler = shutil.which(triplet + "-clang")
    if not compiler:
        raise ValueError("llvm-mingw is not on PATH; run tool/prepare_windows.py toolchain first")
    system_include = Path(compiler).resolve().parents[1] / triplet / "include"
    case_directory = build_directory / "case"
    created = case_headers([ROOT / "windows", ROOT / "native", *(path / "windows" for _, path, _ in built)], system_include, case_directory)
    print(f"Forwarded {len(created)} header names: {' '.join(sorted(created))}")

    bundle = arguments.output.resolve()
    shutil.rmtree(bundle, ignore_errors=True)
    # Passed as options, not through the environment: CMake would keep the first value in its cache.
    prebuilt = []
    if (engine / "angle").is_dir():
        prebuilt.append(f"-DNEKO_WINDOWS_ANGLE_DIR={engine / 'angle'}")
    if (engine / "decoder").is_dir():
        prebuilt += [f"-DNEKO_DECODER_DIR={engine / 'decoder'}", "-DNEKO_REQUIRE_DECODERS=ON"]
    cmake = build_directory / "cmake"
    options = [f"-DCMAKE_TOOLCHAIN_FILE={SUPPORT / 'toolchain.cmake'}", "-DCMAKE_BUILD_TYPE=Release",
               f"-DNEKO_TRIPLET={triplet}", f"-DNEKO_CASE_DIR={case_directory}",
               f"-DNEKO_WINRT_DIR={engine / 'winrt/include'}", f"-DFLUTTER_TARGET_PLATFORM={arguments.target}",
               f"-DFLUTTER_MANAGED_DIR={managed}", f"-DCMAKE_INSTALL_PREFIX={bundle}"]
    run(["cmake", "-S", ROOT / "windows", "-B", cmake, "-G", "Ninja", *options, *prebuilt, *arguments.cmake])
    run(["cmake", "--build", cmake, "--", "-k", "0"])
    run(["cmake", "--install", cmake, "--component", "Runtime", "--strip"])
    print(f"Verified {len(verify_bundle(arguments.target, bundle, require_decoders=(engine / 'decoder').is_dir()))} binaries in {bundle}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("target", choices=TRIPLETS)
    parser.add_argument("--engine", type=Path, required=True, help="unpacked 32-bit engine package")
    parser.add_argument("--kernel", type=Path, help="windows-arm: app.dill from .dart_tool/flutter_build/*/ of the 64-bit build; "
                                                    "windows-x86: a ready kernel_blob.bin, compiled from the sources if missing")
    parser.add_argument("--flutter", type=Path, help="windows-x86: Flutter SDK, by default the one on PATH")
    parser.add_argument("--data", type=Path, required=True, help="data directory of the 64-bit release bundle (flutter_assets, icudtl.dat)")
    parser.add_argument("--plugins", type=Path, default=ROOT / ".flutter-plugins-dependencies")
    parser.add_argument("--build-directory", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("cmake", nargs="*", help="extra CMake options after --")
    arguments = parser.parse_args()
    arch = arguments.target.split("-")[1]
    arguments.build_directory = arguments.build_directory or ROOT / f"build/windows32/{arch}"
    arguments.output = arguments.output or ROOT / f"build/windows/{arch}/runner/Release"
    try:
        build(arguments)
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        sys.exit(f"32-bit Windows build failed: {error}")


if __name__ == "__main__":
    main()
