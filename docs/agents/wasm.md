# 32-bit `Int` (WebAssembly)

watchOS's arm64_32 and wasm32 have a 32-bit `Int`. `just wasi-test` (`scripts/wasi_test.py`)
builds the SwiftPM test targets with `swift build --build-tests --swift-sdk
swift-6.4.3-RELEASE_wasm` through swiftly into `.build/wasm`, then runs each test binary (one
`<Target>-test-runner.wasm` per target, or an older toolchain's one `<Project>PackageTests.xctest`)
with `wasmtime run --dir . --dir <checkout>::<checkout> --argv0 <binary's path> <binary>
--testing-library swift-testing`, logs in `.build/wasm/logs`. The checkout at its own path and the
binary's path as `argv[0]` are where SwiftPM's `Bundle.module` looks for a module's resource bundle
(an absolute build path with the `.xctest`, beside `Bundle.main` with the per-target runners, which
WASI's Foundation takes from `argv[0]`). `-c release` builds with `-enable-testing`, so suites that
`@testable import` build in release too. A `--targets` name that isn't a test target is refused
before anything builds, and a group fails when its build wrote no runner for one of its targets.
Needs swiftly's 6.4.3 toolchain, its WebAssembly SDK (`swift sdk list`; swift.org's "Getting
Started with Swift SDKs for WebAssembly" has the install command) and `brew install wasmtime`. If
the toolchain crashes on the manifest against a newer Xcode's SDK, pass `--xcode
/Applications/Xcode-<older>.app`. `--no-swiftly` builds with the `swift` on the PATH, which must
be the SDK's release.

CI runs it too: `.github/workflows/WASI.yml`, which CI.yml calls on every branch but main and so
Release before it releases. It runs in the `swift:6.4.3` container with `--no-swiftly`, installs
the SDK from `WASM_SDK_URL` (checked against `WASM_SDK_SHA256`) and wasmtime `WASMTIME_VERSION`
(checked against `WASMTIME_SHA256`), runs the executables again with `--executables -c release`,
and keeps `.build/wasm/logs` as the run's `wasi-logs` artifact when it fails. A new `SWIFT_TOOLCHAIN` needs that release's SDK URL and checksum there.

## Executables

WASI's test runners can't start a child process, so `TEST_EXECUTABLES` doesn't reach an
executable there. List it in `WASI_EXECUTABLES` (`scripts/modules.py`) with what it must print
and its exit status: `{"<Executable>": {"stdout": "start\nexit\n", "exit": 0}}`. After the test
groups, a run without `--targets` builds each one alone (`--product`, every target declared), runs
it under wasmtime from the checkout, and fails when standard output or the exit status differs,
or when it is still running after 60 seconds. Standard error passes through unchecked.
`--executables` runs the table without the test groups, `--executables A,B` only those rows, and
a name the table lacks is refused before anything builds. Run them with `-c release` too after a
change to an executable that finds code at run time, such as records the release linker could strip.

A program on WASI ends as soon as every task is waiting and none has work left: with no signal or
timer that could wake it, it exits 0 at once, after whatever ran before the first wait. WASI has
no signals, so a program that waits for one elsewhere (a service group waiting for SIGTERM) exits
there, and output that stops early is the only sign. Give it work that keeps it running and then
ends it, such as a service whose completion shuts the group down, and pin the whole output in
`WASI_EXECUTABLES`: the exit 0 alone proves nothing.

## Limits

- One binary of every target can pass wasmtime's limit of a million functions, so targets run in
  groups (`<PROJECT>_WASI_TESTS`, the project's name in capitals, makes `Package.swift` declare
  only those).
- Not run on WASI: files with exit tests (no child processes; the manifest leaves them out), and
  anything needing threads or Dispatch (`#if canImport(Dispatch)`). `//:package_swift_test` fails
  when a target's `wasi: [...]` list names a file that no longer holds an exit test, or misses one
  that does; run `just modules` after adding, renaming or deleting one.
- WASI runs every task on one thread, and a sleep that is cancelled still holds it until its
  deadline. In parallel, one test's sleep stalls the tasks another is waiting on, so
  `just wasi-test` passes `--serial` (Swift Testing's `--no-parallel`). A time limit's timer is
  such a sleep: run one at a time, each would cost its whole limit, so
  `Tests/AfluentTests/TestHelpers/TimeLimitOnWASI.swift` turns `.timeLimit` off there. The script
  then fails a run on a runner's exit code and on any issue, a time limit's included (one means
  that overload stopped winning), where the template's copy excuses time limits. These three
  (`--serial`, the overload, the stricter failure in `group_failed`) are Afluent's own; keep them
  on `just template-update`. A test that sleeps on the real clock while waiting on other work sits
  under `#if !os(WASI)`; one that cancels a real-clock sleep waits it out, which is one more reason
  code takes its clock from `Container` and tests advance a `TestClock`.
- The body of a time-limited test that is still waiting when its limit passes runs on in a
  cancelled task. Code that checks cancellation then takes another path: a cancelled read of an
  Afluent subject returns `nil` even with a value waiting, so a test over subjects fails on WASI
  alone. That is the other reason for the overload, which on WASI turns `.timeLimit(.minutes(n))`
  into `.enabled(if: true)`. Each test target needs its own copy, a performance target included
  (`Tests/AfluentTests/Performance/TimeLimitOnWASI.swift`). Without the limit a hang on WASI holds
  the run until `--timeout` (an hour by default) rather than looking like a pass; when code may
  hang only there, prove it through an executable (Executables, above), which fails at 60 seconds.
- Without wasm tail calls, an await that doesn't suspend deepens both stacks. The script links a
  64 MB stack and gives wasmtime a 256 MB one, enough for a 10,000-deep chain of such awaits; a
  deeper one traps or hangs on WASI alone.
- Foundation on WASI drops the last character of a resource's file name when the lookup names a
  subdirectory: `Bundle.module.url(forResource: "sample", withExtension: "txt", subdirectory:
  "Fixtures")` returns `Fixtures/sample.tx`, which doesn't exist, and so do
  `path(forResource:ofType:inDirectory:)`, `urls(forResourcesWithExtension:subdirectory:)` and a
  name holding the directory. Look up the directory itself, then append the file:
  `Bundle.module.url(forResource: "Fixtures", withExtension: nil)?.appending(path: "sample.txt")`.
- A dependency that doesn't build for WASI (NIOPosix and what sits on it) fails the whole build.
  List its package in `NON_WASI_PACKAGES` (`scripts/modules.py`), and put the code and tests that
  use it under `#if canImport(<its module>)`.
- A module that can't build for WASI at all (a network client on swift-nio-ssl, code calling
  `pthread_self`) goes in `NON_WASI_TARGETS` (`scripts/modules.py`), with its test targets and
  everything that depends on it; `just modules` refuses a dependent left out of the list. The
  WebAssembly run then leaves them out of the manifest with their products and performance tests,
  the umbrella imports them under `#if !os(WASI)`, and `just wasi-test` runs none of their tests.
  Bazel and every other platform still build them. A README example test that uses one goes in the
  list too. Prefer this to wrapping whole files in `#if !os(WASI)`, which leaves empty test runners
  reporting no tests.
