# EventNexus Tests

The DUnitX suite runs on Windows. The shell scripts below call the Windows build from WSL. For the integrated checks, prepare the [benchmark dependencies](../bench/readme.md#benchmark-prerequisites) and install FixInsight and Pascal Analyzer.

From the project root, run `build-tests.bat` for the test executable or `build-and-run-tests.bat` for the full suite, benchmark smoke checks, static analysis and API coverage proxy. The proxy checks API names in test source. It does not measure branch coverage.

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
