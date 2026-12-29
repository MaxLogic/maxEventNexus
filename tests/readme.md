# EventNexus Tests

The same DUnitX suite runs on Windows and Linux64. For the integrated checks, prepare the [benchmark dependencies](../bench/readme.md#benchmark-prerequisites) and install FixInsight and Pascal Analyzer.

From the project root, run `build-tests.bat` for the test executable or `build-and-run-tests.bat` for the full suite, benchmark smoke checks, static analysis and API coverage proxy. The proxy looks for fixed strings in the runner and test units. It cannot establish execution, assertion quality, overload coverage, line coverage or branch coverage.

After building, run `tests\MaxEventNexusTests.exe --run:MaxEventNexus.Shutdown.Tests.TTestShutdown` to check receiver shutdown. The separate [platform probe](PlatformLifetimeProbe.dpr) exercises live and destroyed weak targets and mailbox delivery on the owner thread. Compile it for the target OS to verify native behavior.

- Runner project: `tests/MaxEventNexusTests.dpr`
- Build script: `./build-tests.sh`
- Build + run script: `./build-and-run-tests.sh`
- Static analysis baseline: `./build-static-analysis.sh`
- Executable: `tests/MaxEventNexusTests.exe`
- Diagnostics gate: `build-delphi.bat` is invoked with `-enforce-diagnostics-policy -diagnostics-policy build/diagnostics-policy.regex` by default in test build scripts.

The suite includes our compatibility fixture that executes published-method tests through DUnitX so existing behavioral tests remain active while we migrate/add native fixture coverage.

Mailbox coverage notes:

- `TTestMailbox` pins owner-thread pumping, FIFO per mailbox, typed `SubscribeIn<T>` receiver affinity, unsubscribe skipping queued work, `Clear` purge, `Close(True)` discard, and timeout behavior.
- Mailbox coverage uses the portable mailbox implementation only; it does not depend on Windows messages or other platform-specific wakeup mechanisms.

## Native Linux64 in WSL

From the checkout on a Windows drive, run the following in WSL.

```bash
./build-and-run-tests-linux.sh
./build-and-run-tests-linux.sh --run:MaxEventNexus.PlatformLifetime.Tests.TTestPlatformLifetime
```

The [build helper](../build/Build-LinuxTests.ps1) uses PowerShell 7.3 or later on Windows, the Delphi 12 Linux64 compiler, its bundled DUnitX units, the installed Ubuntu 22.04 SDK and the pinned MaxLogicFoundation checkout. WSL needs Windows interop, Bash, GNU timeout and access to /proc. The script runs the ELF executable in a private Linux temporary directory with a two-minute limit. Both child probes also run natively with 15-second limits. Compiler output and the temporary test directory are removed on exit.

A missing prerequisite, compiler warning, timeout, empty selection, ignored test or failed test fails the run. Windows-only static analysis and comparison benchmarks remain part of the Windows command.
