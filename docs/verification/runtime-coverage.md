# Runtime coverage on Linux64

The full DUnitX run reached **4,074 of 4,326 mapped lines (94.2%)** and **3,707 of 11,094 conditional jump outcomes (33.4%)**. All 133 DUnitX results passed, including the legacy group. None were ignored. This is one instrumented run on 29 December 2026. Timing and scheduling can change the totals.

| Unit | Lines hit / mapped | Branch outcomes hit / possible |
| --- | ---: | ---: |
| Core | 3,529 / 3,731 | 3,510 / 10,754 |
| Mailbox | 245 / 256 | 97 / 154 |
| Threading.Adapter | 7 / 7 | 1 / 2 |
| Threading.Deadlines | 78 / 89 | 26 / 54 |
| Threading.MaxAsync | 105 / 117 | 32 / 58 |
| Threading.RawThread | 57 / 64 | 17 / 32 |
| Threading.TTask | 52 / 61 | 23 / 38 |
| EventNexus | 1 / 1 | 1 / 2 |

## Why the numbers differ

We count a line once if Delphi mapped any linked instruction to it. Executing one such instruction in any specialization marks that line as hit. Debug information sometimes assigns a method prologue to its declaration. A hit does not prove that the statement ran. For example, the compiler mapped a normal jump to the same line as the `raise` at Deadlines line 164. The jump ran once and the re-raise never ran.

For branches we count both the taken and fall-through outcomes of each of the 5,547 mapped x86-64 conditional jump addresses. Each generic specialization gets its own branches. The denominator includes compiler-generated checks and cleanup paths. This makes the branch figure useful for finding untested code, but it does not tell us how many Delphi `if` statements we tested. Unconditional jumps, calls and exception transfers have no separate outcomes here.

Only the test executable's linked `maxLogic.EventNexus*.pas` instructions with line information count. The run excludes Windows code, units absent from this binary (including the optional maxCron bridge), libraries, test units, child-process instructions and separate load probes. The API reference check in the Windows build only checks that test source mentions selected operations.

## What ran and what we missed

- **Delayed cancellation.** In [Core](../../maxLogic.EventNexus.Core.pas) at lines 5042 and 5047, the epoch check rejected 3 of 38 attempts and cancellation stopped 9 of the remaining 35. All 26 surviving calls had an assigned post procedure. The missing-procedure branch at line 5050 never ran.
- **Attributed shutdown.** At line 1913 the group detected one self-wait in 11 calls. At line 1920 three of 26 member waits failed to drain within the budget. The trace also shows one negative remaining budget clamped to zero. This exercises the timeout path without proving every possible interleaving.
- **Errors and lifetime.** The run missed the Linux page-size and memory-protection failure paths at Core lines 1141, 1150 and 1155. It also missed submission during shutdown and cleanup after thread startup failure in [Deadlines](../../maxLogic.EventNexus.Threading.Deadlines.pas) at lines 155 and 163. A useful next test would force thread startup failure and verify that the next submission can still start a timer.

## Replay

Start in a disposable checkout of `f177a7d474db4feb8ab1fedf9b221256265b377c` with its pinned Foundation submodule. Keep [the counter](runtime_coverage.py) from this report available separately. Use the [Linux prerequisites](../../tests/readme.md#native-linux64-in-wsl) and PowerShell 7. We compiled with Delphi 12 (36.0), DWARF symbols and optimizations off. The test binary and all probes share one executable.

```powershell
$run = [IO.Directory]::CreateTempSubdirectory('nexus-coverage-').FullName
$script = Get-Content -Raw build/Build-LinuxTests.ps1
$script.Replace('-B -Q', '-B -Q ''-$D+'' ''-$L+'' ''-$O-'' -V -GD') |
    Set-Content build/Coverage-Local.ps1
./build/Coverage-Local.ps1 -Destination $run
wsl.exe -d Ubuntu-26.04 -e wslpath -au $run
```

In Ubuntu 26.04, change to the directory printed above. We used Valgrind 3.26.0, GNU objdump 2.46 and Python 3.14.4. The runner replaces its own `logs` directory. Keep it in the disposable directory.

The two self-tests normally launch `/proc/<pid>/exe`, which points at Valgrind during instrumentation. This local wrapper substitutes the measured ELF only for those two probes. It preserves their arguments, deadlines and exit status. Both run natively and contribute no instructions to the parent trace.

```bash
cat > timeout <<'SH'
#!/bin/bash
set -eu
if [[ $# == 5 && $1 == -k && $2 == 2s && $3 == 15s && $4 =~ ^/proc/[0-9]+/exe$ && ( $5 == --stress-suite || $5 == --default-async-race-probe ) ]]; then
  echo "Launching $5 from the measured ELF" >&2
  exec /usr/bin/timeout -k 2s 15s ./MaxEventNexusTests "$5"
fi
exec /usr/bin/timeout "$@"
SH
chmod +x timeout MaxEventNexusTests
```

The host has 64 logical processors. Delphi uses `sysconf(_SC_NPROCESSORS_ONLN)` for worker counts, even under `taskset`. Valgrind serializes guest threads. With 64 workers the scheduler exceeded a one-second test deadline. A run with CPU affinity and a shorter scheduling quantum also produced a queue timing failure. We used four CPUs for this profile, with a process-local override to report the same count to Delphi. No test timeouts changed.

```bash
cat > four.c <<'C'
#define _GNU_SOURCE
#include <dlfcn.h>
#include <unistd.h>

long sysconf(int name) {
    if (name == _SC_NPROCESSORS_ONLN) return 4;
    long (*next)(int) = dlsym(RTLD_NEXT, "sysconf");
    return next(name);
}
C
gcc -shared -fPIC -o four.so four.c -ldl
# Choose four available logical CPUs. Our run used 4 through 7.
PATH="$PWD:$PATH" LD_PRELOAD="$PWD/four.so" /usr/bin/timeout 900 \
  taskset -c 4-7 valgrind --fair-sched=yes --tool=callgrind \
  --collect-jumps=yes --dump-instr=yes --compress-pos=no --dump-line=no \
  --callgrind-out-file=cg.four ./MaxEventNexusTests
```

Check for exit 0 and zero ignored tests before using the trace. Run the counter against the same executable. Replace the first path with the directory containing the two Python files.

```bash
report=/path/to/docs/verification
LC_ALL=C objdump -dl --no-show-raw-insn MaxEventNexusTests > disasm.txt
python3 -B -m unittest discover -s "$report" -p test_runtime_coverage.py
python3 -B "$report/runtime_coverage.py" disasm.txt cg.four > coverage.txt
head -10 coverage.txt
```

A `miss` row identifies an unexecuted mapped line. A `partial` row identifies a jump missing one or both outcomes. The hexadecimal address distinguishes generic instances. The counter expects the absolute instruction positions and jump records produced by these flags. Compare the build and trace together. Addresses change on a rebuild.
