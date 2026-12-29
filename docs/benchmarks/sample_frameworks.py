"""Replay the Windows comparison from a disposable checkout, with CPython 3.13."""
import csv
import ctypes as ct
from ctypes import wintypes as w
import itertools
from pathlib import Path
import random
import subprocess
import tempfile


class Counters(ct.Structure):
    _fields_ = [('size', w.DWORD), ('faults', w.DWORD), ('peak', ct.c_size_t),
                ('working_set', ct.c_size_t), ('rest', ct.c_size_t * 6)]


memory = ct.WinDLL('kernel32', use_last_error=True).K32GetProcessMemoryInfo
memory.argtypes = [w.HANDLE, ct.POINTER(Counters), w.DWORD]
memory.restype = w.BOOL
names = {'weak': 'EventNexus(TTask-weak)', 'strong': 'EventNexus(TTask-strong)',
         'ipub': 'iPub', 'eventhorizon': 'EventHorizon'}


def sample(directory, platform, mode, subscribers, framework, variant):
    exe = Path('bench') / f'{variant}-{platform}.exe'
    path = directory / 'row.csv'
    path.unlink(missing_ok=True)
    args = [str(exe), '--skip-schedulers', f'--framework={framework}', '--events=2000',
            f'--consumers={subscribers}', f'--delivery={mode}', '--runs=1',
            '--max-inflight=0', f'--csv={path}']
    with subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          creationflags=subprocess.CREATE_NO_WINDOW) as proc:
        try:
            output, _ = proc.communicate(timeout=30)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.communicate()
            raise
        if proc.returncode:
            raise RuntimeError((args, proc.returncode, output))
        counters = Counters()
        if not memory(int(proc._handle), ct.byref(counters), ct.sizeof(counters)):
            raise ct.WinError(ct.get_last_error())
    with path.open(encoding='utf-8-sig', newline='') as stream:
        row, = csv.DictReader(stream)
    keys = ('scenario', 'scheduler', 'delivery', 'consumers', 'events', 'runs', 'status', 'error')
    expected = ('framework-compare', names[framework], mode, str(subscribers), '2000', '1', 'ok', '')
    if tuple(row[key] for key in keys) != expected:
        raise ValueError(row)
    count = 2000 * subscribers
    elapsed = int(row['avg_us'])
    rate = int(row['avg_throughput_evt_s'])
    if elapsed <= 0 or rate != count * 1000000 // elapsed or not counters.peak:
        raise ValueError(row)
    if variant == 'stock':
        return elapsed, rate, counters.peak // 1024
    line, = [s for s in output.splitlines() if s.startswith(b'ticks ')]
    hz, n, p50, p95, p99 = map(int, line.split()[1:])
    if n != count or hz <= 0 or not 0 <= p50 <= p95 <= p99:
        raise ValueError(line)
    return tuple(round(t * 1000000 / hz, 4) for t in (p50, p95, p99))


def main():
    cells = list(itertools.product(('Win32', 'Win64'), ('posting', 'async'), (1, 4), names))
    rng = random.Random(1202)
    with tempfile.TemporaryDirectory() as temp, open('framework-samples.csv', 'x', newline='') as out:
        writer = csv.writer(out, lineterminator='\n')
        writer.writerow(['round', 'platform', 'mode', 'consumers', 'framework', 'elapsed_us',
                         'deliveries_s', 'peak_kib', 'p50_us', 'p95_us', 'p99_us'])
        for number in range(1, 6):
            rng.shuffle(cells)
            for cell in cells:
                print(number, *cell, flush=True)
                stock = sample(Path(temp), *cell, 'stock')
                latency = sample(Path(temp), *cell, 'latency')
                writer.writerow((number, *cell, *stock, *latency))
                out.flush()


if __name__ == '__main__':
    main()
