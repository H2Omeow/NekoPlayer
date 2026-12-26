"""Build the 32-bit Linux bundles (linux-arm, linux-x86).

This starts from a normal `flutter build linux --release`: it turns that build's app.dill into 32-bit
code with the gen_snapshot from the 32-bit engine package, then builds the runner, the plugins and the
native libraries with CMake. linux-x86 carries a kernel file instead, see bundle_32.dart_code.

With --sysroot (see linux_sysroot.py) this builds on a 64-bit computer with Clang. Without it, the
compiler of this computer must already produce 32-bit programs.
"""
import argparse
from pathlib import Path
import shutil
import subprocess
import sys

from bundle_32 import ROOT, add_arguments, add_licenses, dart_code, engine_package, generated_config, header_name, native_plugins, plugin_rules, run
from check_artifact import verify_bundle


SUPPORT = ROOT / "native/linux32"


def registrant(plugins):
    headers = "".join(f"#include <{name}/{header_name(cls)}.h>\n" for name, _, cls in plugins)
    calls = "".join(f"  g_autoptr(FlPluginRegistrar) {name}_registrar =\n"
                    f'      fl_plugin_registry_get_registrar_for_plugin(registry, "{cls}");\n'
                    f"  {header_name(cls)}_register_with_registrar({name}_registrar);\n" for name, _, cls in plugins)
    return ('#include "generated_plugin_registrant.h"\n\n' + headers
            + "\nvoid fl_register_plugins(FlPluginRegistry* registry) {\n" + calls + "}\n")


REGISTRANT_HEADER = """#ifndef GENERATED_PLUGIN_REGISTRANT_
#define GENERATED_PLUGIN_REGISTRANT_

#include <flutter_linux/flutter_linux.h>

void fl_register_plugins(FlPluginRegistry* registry);

#endif  // GENERATED_PLUGIN_REGISTRANT_
"""


def build(arguments):
    build_directory = arguments.build_directory.resolve()
    engine = engine_package(arguments)
    application, data = dart_code(arguments, engine, build_directory)

    plugins = native_plugins(arguments.plugins.resolve(), "linux")
    managed = build_directory / "flutter"
    shutil.rmtree(managed, ignore_errors=True)
    shutil.copytree(SUPPORT / "flutter", managed)
    (managed / "generated_config.cmake").write_text(generated_config(engine, application, data))
    (managed / "generated_plugins.cmake").write_text("\n".join(["set(PLUGIN_BUNDLED_LIBRARIES)", *plugin_rules(plugins, "linux")]) + "\n")
    (managed / "generated_plugin_registrant.cc").write_text(registrant(plugins))
    (managed / "generated_plugin_registrant.h").write_text(REGISTRANT_HEADER)

    bundle = arguments.output.resolve()
    shutil.rmtree(bundle, ignore_errors=True)
    cmake = build_directory / "cmake"
    # The runner does not link mimalloc, so there is no need to download and compile it for media_kit.
    options = ["-DCMAKE_BUILD_TYPE=Release", "-DMIMALLOC_USE_STATIC_LIBS=OFF", f"-DFLUTTER_TARGET_PLATFORM={arguments.target}",
               f"-DFLUTTER_MANAGED_DIR={managed}", f"-DCMAKE_INSTALL_PREFIX={bundle}"]
    if arguments.sysroot:
        options += [f"-DCMAKE_TOOLCHAIN_FILE={SUPPORT / 'toolchain.cmake'}", f"-DNEKO_TARGET={arguments.target}",
                    f"-DNEKO_SYSROOT={arguments.sysroot.resolve(strict=True)}"]
    if (engine / "decoder").is_dir():
        options += [f"-DNEKO_DECODER_DIR={engine / 'decoder'}", "-DNEKO_REQUIRE_DECODERS=ON"]
    run(["cmake", "-S", ROOT / "linux", "-B", cmake, "-G", "Ninja", *options, *arguments.cmake])
    run(["cmake", "--build", cmake, "--", "-k", "0"])
    run(["cmake", "--install", cmake, "--component", "Runtime"])
    add_licenses(engine, bundle)
    print(f"Verified {len(verify_bundle(arguments.target, bundle, require_decoders=(engine / 'decoder').is_dir()))} binaries in {bundle}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    add_arguments(parser, "linux")
    parser.add_argument("--sysroot", type=Path, help="headers and libraries of the target system, from linux_sysroot.py")
    arguments = parser.parse_args()
    arch = arguments.target.split("-")[1]
    arguments.build_directory = arguments.build_directory or ROOT / f"build/linux32/{arch}"
    arguments.output = arguments.output or ROOT / f"build/linux/{arch}/release/bundle"
    try:
        build(arguments)
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        sys.exit(f"32-bit Linux build failed: {error}")


if __name__ == "__main__":
    main()
