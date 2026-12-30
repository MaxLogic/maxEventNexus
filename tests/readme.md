# Testing EventNexus

Run commands from the repository root after `git submodule update --init --recursive`. Windows and native Linux64 use the same [DUnitX runner](MaxEventNexusTests.dpr). It fails on an empty selection or an ignored test. The `RunLegacySuite` test groups several published methods under one DUnitX result, so the reported test count understates the number of cases.

See [Linux64 line and branch coverage](../docs/verification/runtime-coverage.md) for the measured gaps and replay commands.

## Sustained load

Run `tests\MaxEventNexusTests.exe --sustained` separately from the suite under a four-minute process timeout so a blocked producer fails the run. Each of ten rounds creates a bus, starts four publishers and drains 1,000 short-lived subscriptions while they post. Publishers reserve a batch for each registration. Every transient receiver must see at least one post before we drain it. The permanent receiver must see every event ID exactly once. We then fill a 64-slot mailbox, cancel its receiver and pump the queued callbacks. We leave another receiver subscribed with work queued, release the bus and pump again. The run fails on unexpected drops, missing or duplicate events, failed drains or callbacks after shutdown.

Expect `SUSTAINED PASS posts=2000000 drains=10000 mailbox_drops=1920 late=0`. Compare the resident memory and thread samples after warmup. These snapshots can show growth across rounds but miss short peaks. A stable working set alone cannot rule out a leak.

## Measuring delayed work

After building the tests, run `tests\MaxEventNexusTests.exe --deadline-probe`. Each adapter gets 2,000 callbacks due in 1.5 seconds, an ordinary job and a 20 ms timer. Check `async_ms` and `near_ms` against the long delay. The probe counts process threads before and after submission. A guard stops the run early if the first 128 requests add more than 96 threads. The probe fails on early or missing callbacks, a short job stuck behind the long ones, or a truncated run.

## Windows

With Delphi 12 and DUnitX on the unit search path, run the following in a Windows command prompt.

```bat
.\build-tests.bat
tests\MaxEventNexusTests.exe
```

If a batch file can't find `build-delphi.bat` on a machine with `NoDefaultCurrentDirectoryInExePath` set, run `set "PATH=%CD%;%PATH%"` from the trusted repository root and try again. This changes only the current command prompt's search path.

A normal DUnitX run deletes and recreates `tests\logs` at startup. Save any logs you need before rerunning. To narrow a failure, pass a fixture name or run the stress checks separately.

```bat
tests\MaxEventNexusTests.exe --run:MaxEventNexus.Shutdown.Tests.TTestShutdown
tests\MaxEventNexusTests.exe --run:MaxEventNexus.MailboxIdentity.Tests.TTestMailboxIdentity
tests\MaxEventNexusTests.exe --stress-suite
.\run-stress.bat
```

`.\run-stress.bat` builds the test project first and exits with the build error code if compilation fails.

The [platform probe](PlatformLifetimeProbe.dpr) checks live and destroyed weak targets, owner-thread mailbox delivery, and [receiver cleanup](LateReceiver.pas) after the bus unit finalizes. Both PASS lines and exit code zero are required. Compile it for the OS you want to test.

## Integrated checks

Run `.\build-and-run-tests.bat` on Windows or `bash ./build-and-run-tests.sh` from WSL. Both run the Windows executable. Use the [Linux64 command](#native-linux64-in-wsl) to test Linux behavior.

The integrated command builds the tests, runs DUnitX and checks the scheduler and framework benchmark CSV files. It then runs static analysis, checks complexity limits and scans for API references. Prepare the [comparison sources](../bench/readme.md#benchmark-prerequisites), FixInsight and Pascal Analyzer first. Set `STATIC_ANALYSIS_SKILL_DIR` to the directory containing `doctor.bat` and `analyze.bat` if those helpers aren't in `%USERPROFILE%\.codex\skills\delphi-static-analysis`.

- The [diagnostics policy](../build/diagnostics-policy.regex) lists the compiler warnings and hints the build accepts. A new diagnostic outside that list fails the build.
- `.\build-static-analysis.bat` generates the reports under `build\analysis`. The complexity check is a separate step when running analysis by itself.
- `build\report-api-test-coverage.bat -EnforceTarget` searches the runner and test units for [API names](../build/api-test-coverage.tokens). A match can appear in a comment or cover only one overload. The percentage tells you how many names occur in the sources. It says nothing about line or branch coverage.

## FixInsight complexity checks

Run `build\check-analysis-thresholds.bat build\analysis\summary.md` on Windows or `bash build/check-analysis-thresholds.sh build/analysis/summary.md` in WSL after static analysis. Both invoke Windows PowerShell and read the full `fixinsight.txt` beside the summary. Run the check in the same checkout that produced the report.

The [StrUtils baseline](../build/check-analysis-thresholds.psd1) pins the SHA-256 of the CRLF checkout of `lib/MaxLogicFoundation/MaxLogic.StrUtils.pas` and its exact counts of 26 C101 and 10 C103 findings. The [ordinary limits](../build/analysis/analysis-thresholds.csv) remain 20 C101 and 14 C103 for all other files combined. The checker verifies the report totals before passing. It fails if the hash or either dependency count changes. Review the dependency diff and the individual findings before updating the baseline.

Run `Invoke-Pester ./tests/AnalysisThresholds.Tests.ps1` with Pester 5 on Windows to check the gate itself.

## Native Linux64 in WSL

From the checkout on a Windows drive, run the following in WSL.

```bash
./build-and-run-tests-linux.sh
./build-and-run-tests-linux.sh --run:MaxEventNexus.PlatformLifetime.Tests.TTestPlatformLifetime
./build-and-run-tests-linux.sh --sustained
```

Any extra arguments (such as `--sustained`, `--stress-suite` or `--deadline-probe`) are passed through to the Linux64 test executable.

The [build helper](../build/Build-LinuxTests.ps1) cross-compiles on Windows. It needs PowerShell 7.3 or later, the Delphi 12 Linux64 compiler with its bundled DUnitX units, the Ubuntu 22.04 SDK and the pinned MaxLogicFoundation checkout.

WSL needs Windows interop, Bash, GNU `timeout` and access to `/proc`. The script runs the ELF executable in a private Linux temporary directory with a two-minute limit. Both child probes run natively with 15-second limits. The script removes the compiler output and temporary test directory on exit.

A missing prerequisite, compiler warning, timeout, empty selection, ignored test or failed test fails the run. Windows-only static analysis and comparison benchmarks remain part of the Windows command.
