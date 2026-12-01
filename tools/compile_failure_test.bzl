"""A test that a Swift source fails to compile, with the errors it must report.

`swift_compile_failure_test` type-checks `src` against the modules of `deps` (their swiftmodules and
clang module maps, from SwiftInfo) with the compiler plugins those modules carry loaded, as a
`swift_library` depending on `deps` loads them, so a fixture that depends on a module declaring a
macro (or on an umbrella that re-exports it) expands the macro. It passes
when the compiler fails and its output holds every string in `expected_errors`; it fails when the
source compiles, or the output lacks one, and prints the output. Checking the text, not just the
failure, keeps a fixture that fails for another reason (a missing module, a typo) from passing.
With no `expected_errors` it passes only when the source compiles: a control, which shows that
the search paths and the plugins work.

`ios_simulator_minimum_os`, when set (`"18.0"`), type-checks the fixture for the arm64 iOS
simulator (`xcrun --sdk iphonesimulator swiftc -target arm64-apple-ios<version>-simulator`),
against `deps` built for it with that minimum OS, so a fixture can use code under
`#if canImport(UIKit)`: a swiftmodule built for the Mac can't be imported there. Such a test runs
on macOS alone, so give it `target_compatible_with = ["@platforms//os:macos"]`.

`copts` are compiler flags, passed after the search paths in both modes, so a fixture type-checks
under the settings of the target it stands for (`["-default-isolation", "MainActor"]`,
`["-enable-upcoming-feature", "InferIsolatedConformances"]`). `error_count`, when set, is how many
`error:` lines the output must hold, for a fixture whose rule is that nothing adds a second; it
needs `expected_errors`.

Fixtures and their tests live in `Tests/CompileFailures` (hand-written BUILD.bazel), which the root
BUILD.bazel leaves out of the test bundles by name and no Package.swift target holds:

    swift_compile_failure_test(
        name = "NonCodableProperty",
        size = "small",
        src = "NonCodableProperty.swift",
        expected_errors = ["error: ..."],
        tags = ["debug-only"],
        deps = ["//Sources/<Module>"],
    )

The compiler is the host's: `xcrun swiftc` on macOS (the Xcode that xcode-select names, which builds
the deps too), `swiftc` on the PATH elsewhere, as in CI's image. It is a test rather than a build
action because a build action that must fail can't be cached as an output.
"""

load("@rules_swift//swift:providers.bzl", "SwiftInfo")

_SCRIPT = """#!/bin/sh
set -u
if [ -n "%s" ]; then
    swiftc="xcrun --sdk iphonesimulator swiftc -target arm64-apple-ios%s-simulator"
elif command -v xcrun >/dev/null 2>&1; then
    swiftc="xcrun swiftc"
else
    swiftc="swiftc"
fi
cache="${TEST_TMPDIR:-/tmp}/module-cache"
# The clang modules' module maps and headers, linked at their paths from the execution root: a
# generated module map names its headers relative to its own place there (bazel-out/...), which
# the runfiles tree doesn't keep.
root="$(mktemp -d "${TEST_TMPDIR:-/tmp}/execroot.XXXXXX")"
while IFS='	' read -r path short_path; do
    [ -n "$path" ] || continue
    mkdir -p "$root/$(dirname "$path")"
    ln -sf "$PWD/$short_path" "$root/$path"
done <<'CLANG_FILES'
%s
CLANG_FILES
# -disable-sandbox: on macOS the compiler runs a plugin in a sandbox of its own, which can't start
# inside Bazel's.
output="$($swiftc -typecheck -swift-version 6 -disable-sandbox -module-cache-path "$cache" %s "%s" 2>&1)"
status=$?
if [ -z "$(printf '%%s' '%s' | tr -d '[:space:]')" ]; then
    [ "$status" -eq 0 ] && exit 0
    echo "%s must compile, but:"
    echo "$output"
    exit 1
fi
if [ "$status" -eq 0 ]; then
    echo "%s compiled, but it must fail to."
    exit 1
fi
missing=0
while IFS= read -r expected; do
    [ -n "$expected" ] || continue
    case "$output" in
        *"$expected"*) ;;
        *) echo "The compiler's output lacks: $expected"; missing=1 ;;
    esac
done <<'EXPECTED'
%s
EXPECTED
count="$(printf '%%s\n' "$output" | grep -cE '(^|: )error: ')"
if [ %d -ne 0 ] && [ "$count" -ne %d ]; then
    echo "The compiler reported $count errors, not %d."
    missing=1
fi
if [ "$missing" -ne 0 ]; then
    echo
    echo "$output"
    exit 1
fi
"""

def _quote(text):
    return "'" + text.replace("'", "'\\''") + "'"

def _swift_compile_failure_test_impl(ctx):
    if ctx.attr.error_count < 0:
        fail("error_count must be 0 (unchecked) or more.")
    if ctx.attr.error_count and not ctx.attr.expected_errors:
        fail("error_count needs expected_errors: a source with none must compile.")
    modules = depset(transitive = [dep[SwiftInfo].transitive_modules for dep in ctx.attr.deps]).to_list()
    files = []
    transitive_files = []
    clang_files = {}
    clang_arguments = []
    directories = {}
    for module in modules:
        if module.swift and module.swift.swiftmodule:
            files.append(module.swift.swiftmodule)
            directories[module.swift.swiftmodule.short_path.rpartition("/")[0]] = None
        if module.clang:
            # Module maps, headers and include paths are named by their paths from the execution
            # root, which the script rebuilds under "$root" (see _SCRIPT).
            module_map = module.clang.module_map
            if module_map and hasattr(module_map, "short_path"):
                files.append(module_map)
                clang_files[module_map.path] = module_map.short_path
                clang_arguments.append('-Xcc "-fmodule-map-file=$root/{}"'.format(module_map.path))
            context = module.clang.compilation_context
            if context:
                transitive_files.append(context.headers)
                for header in context.headers.to_list():
                    clang_files[header.path] = header.short_path
                for include in context.includes.to_list() + context.quote_includes.to_list() + context.system_includes.to_list():
                    clang_arguments.append('-Xcc "-I$root/{}"'.format(include))
    arguments = (["-I " + _quote(directory) for directory in directories] + clang_arguments +
                 [_quote(argument) for argument in ctx.attr.copts])

    # The plugins rules_swift loads for a swift_library on these deps (swift_common.compile: those
    # of its transitive modules), built for the host by the library that lists them, so they run
    # here whatever platform the deps were built for. Once each, sorted, so the command is stable.
    # The executable is all the compiler needs, which is all rules_swift gives its action as well.
    plugins = {}
    for module in modules:
        if module.swift:
            for plugin in module.swift.plugins:
                plugins[plugin.executable.short_path] = plugin
    for path, plugin in sorted(plugins.items()):
        files.append(plugin.executable)
        arguments.append("-load-plugin-executable " + _quote(path + "#" + ",".join(plugin.module_names.to_list())))
    script = ctx.actions.declare_file(ctx.label.name + ".sh")
    ctx.actions.write(
        script,
        _SCRIPT % (
            ctx.attr.ios_simulator_minimum_os,
            ctx.attr.ios_simulator_minimum_os,
            "\n".join([path + "\t" + short_path for path, short_path in sorted(clang_files.items())]),
            " ".join(arguments),
            ctx.file.src.short_path,
            "".join(ctx.attr.expected_errors).replace("'", ""),
            ctx.file.src.short_path,
            ctx.file.src.short_path,
            "\n".join(ctx.attr.expected_errors),
            ctx.attr.error_count,
            ctx.attr.error_count,
            ctx.attr.error_count,
        ),
        is_executable = True,
    )
    runfiles = ctx.runfiles(files = files + [ctx.file.src], transitive_files = depset(transitive = transitive_files))
    return [DefaultInfo(executable = script, runfiles = runfiles)]

# The simulator's platform, which a fixture type-checked for the simulator builds its deps for.
_IOS_SIMULATOR_PLATFORM = str(Label("@build_bazel_apple_support//platforms:ios_sim_arm64"))

def _deps_platform_impl(settings, attr):
    if attr.ios_simulator_minimum_os:
        return {
            "//command_line_option:platforms": [_IOS_SIMULATOR_PLATFORM],
            "//command_line_option:ios_minimum_os": attr.ios_simulator_minimum_os,
        }
    return {
        "//command_line_option:platforms": settings["//command_line_option:platforms"],
        "//command_line_option:ios_minimum_os": settings["//command_line_option:ios_minimum_os"],
    }

# Builds deps for the simulator when the fixture type-checks for it, else leaves them as they are.
_deps_platform = transition(
    implementation = _deps_platform_impl,
    inputs = ["//command_line_option:platforms", "//command_line_option:ios_minimum_os"],
    outputs = ["//command_line_option:platforms", "//command_line_option:ios_minimum_os"],
)

swift_compile_failure_test = rule(
    implementation = _swift_compile_failure_test_impl,
    doc = "Passes when `src` fails to type-check against `deps` with every one of `expected_errors` (and `error_count` errors, when set), or compiles when there are none.",
    attrs = {
        "src": attr.label(allow_single_file = [".swift"], mandatory = True),
        "deps": attr.label_list(providers = [SwiftInfo], cfg = _deps_platform),
        "expected_errors": attr.string_list(doc = "Text the compiler's output must hold; none for a source that must compile."),
        "copts": attr.string_list(doc = "Compiler flags, passed after the search paths whether the source must fail or compile."),
        "ios_simulator_minimum_os": attr.string(doc = "The iOS version to type-check for in the arm64 simulator, against `deps` built for it, or empty for the host."),
        "error_count": attr.int(doc = "How many `error:` lines the compiler's output must hold, or 0 to leave the count unchecked."),
    },
    test = True,
)
