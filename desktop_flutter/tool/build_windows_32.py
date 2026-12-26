"""Build the 32-bit Windows bundles (windows-arm, windows-x86) with llvm-mingw.

This starts from a normal `flutter build windows --release`: it turns that build's app.dill into 32-bit
code with the gen_snapshot from the 32-bit engine package, then builds the runner, the plugins and the
native libraries with CMake. windows-x86 carries a kernel file instead, see bundle_32.dart_code.
"""
import argparse
from pathlib import Path
import re
import shutil
import subprocess
import sys

from bundle_32 import ROOT, add_arguments, add_licenses, dart_code, engine_package, generated_config, header_name, native_plugins, plugin_rules, run
from check_artifact import verify_bundle


SUPPORT = ROOT / "native/windows32"
TRIPLETS = {"windows-arm": "armv7-w64-mingw32", "windows-x86": "i686-w64-mingw32"}
# Its CMake rules download 64-bit libmpv and ANGLE archives; the engine package has the 32-bit ones.
PREBUILT_PLUGINS = {"media_kit_libs_windows_video"}
INCLUDE = re.compile(r'^[ \t]*#[ \t]*include[ \t]*[<"]([A-Za-z0-9_./]+)[>"]', re.MULTILINE)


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
    headers = "".join(f"#include <{name}/{header_name(cls)}.h>\n" for name, _, cls in plugins)
    calls = "".join(f'  {cls}RegisterWithRegistrar(\n      registry->GetRegistrarForPlugin("{cls}"));\n' for _, _, cls in plugins)
    return ('#include "generated_plugin_registrant.h"\n\n' + headers
            + "\nvoid RegisterPlugins(flutter::PluginRegistry* registry) {\n" + calls + "}\n")


REGISTRANT_HEADER = """#ifndef GENERATED_PLUGIN_REGISTRANT_
#define GENERATED_PLUGIN_REGISTRANT_

#include <flutter/plugin_registry.h>

void RegisterPlugins(flutter::PluginRegistry* registry);

#endif  // GENERATED_PLUGIN_REGISTRANT_
"""


def generated_plugins(plugins):
    lines = ["set(PLUGIN_BUNDLED_LIBRARIES)"]
    if any(name in PREBUILT_PLUGINS for name, _, _ in plugins):
        lines += [
            'file(COPY "${NEKO_ENGINE_DIR}/libmpv/" DESTINATION "${CMAKE_BINARY_DIR}/libmpv")',
            "set(MEDIA_KIT_LIBS_AVAILABLE TRUE)",
            'list(APPEND PLUGIN_BUNDLED_LIBRARIES "${NEKO_ENGINE_DIR}/libmpv/libmpv-2.dll")',
        ]
    lines += plugin_rules([plugin for plugin in plugins if plugin[0] not in PREBUILT_PLUGINS], "windows")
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


def build(arguments):
    build_directory = arguments.build_directory.resolve()
    engine = engine_package(arguments)
    application, data = dart_code(arguments, engine, build_directory)

    plugins = patched(native_plugins(arguments.plugins.resolve(), "windows"), build_directory / "plugins")
    managed = build_directory / "flutter"
    shutil.rmtree(managed, ignore_errors=True)
    shutil.copytree(SUPPORT / "flutter", managed)
    (managed / "generated_config.cmake").write_text(generated_config(engine, application, data))
    (managed / "generated_plugins.cmake").write_text(generated_plugins(plugins))
    built = [plugin for plugin in plugins if plugin[0] not in PREBUILT_PLUGINS]
    (managed / "generated_plugin_registrant.cc").write_text(registrant(built))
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
    add_licenses(engine, bundle)
    print(f"Verified {len(verify_bundle(arguments.target, bundle, require_decoders=(engine / 'decoder').is_dir()))} binaries in {bundle}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    add_arguments(parser, "windows")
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
