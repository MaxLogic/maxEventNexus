"""Run bench/DispatchCost in fresh processes and write one CSV row per process. Windows, CPython 3.13."""
import csv
import ctypes as ct
import random
import subprocess
import sys
from pathlib import Path

FRAMEWORKS = ('weak', 'strong', 'maxasync', 'parallel', 'ipub', 'horizon')
# mode, events per batch, gap between posts and work per handler in microseconds
WORKLOADS = (('posting', 100000, 0, 0), ('async', 2000, 0, 0), ('async', 2000, 30, 0), ('async', 500, 200, 0),
             ('async', 1000, 0, 20), ('async', 50, 0, 1000))
METRICS = ('dispatch_ns', 'dispatch_and_allocate_ns', 'batch_us', 'post_us', 'p50_us', 'p95_us', 'p99_us')


def main(folder, output, rounds, mask):
    kernel = ct.WinDLL('kernel32', use_last_error=True)
    if not kernel.SetProcessAffinityMask(ct.c_void_p(-1), ct.c_void_p(mask)):
        raise ct.WinError(ct.get_last_error())
    cells = [(platform, *load, subscribers, framework) for platform in ('Win32', 'Win64') for load in WORKLOADS
             for subscribers in (1, 4) for framework in FRAMEWORKS
             if not (load[0] == 'posting' and framework in ('maxasync', 'parallel'))]
    rng = random.Random(1206)
    with open(output, 'x', newline='') as stream:
        writer = csv.writer(stream, lineterminator='\n')
        writer.writerow(('round', 'platform', 'mode', 'events', 'gap_us', 'work_us', 'subscribers', 'framework', *METRICS))
        for number in range(1, rounds + 1):
            rng.shuffle(cells)
            for platform, mode, events, gap, work, subscribers, framework in cells:
                args = [str(Path(folder) / platform / 'DispatchCost.exe'), f'--framework={framework}',
                        f'--delivery={mode}', f'--events={events}', f'--gap={gap}', f'--work={work}',
                        f'--subscribers={subscribers}', '--runs=7' if mode == 'posting' else '--runs=5']
                done = subprocess.run(args, capture_output=True, text=True, timeout=60, check=True)
                row, = csv.DictReader(done.stdout.splitlines())
                writer.writerow((number, platform, mode, events, gap, work, subscribers, framework,
                                 *(row.get(metric, '') for metric in METRICS)))
            stream.flush()
            print('round', number, flush=True)


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4], 0))
