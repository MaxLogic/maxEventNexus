"""Run from a disposable checkout containing the three Win64 benchmark builds."""
import csv
import ctypes
import os
from pathlib import Path
import random
import subprocess
import sys
import tempfile
from math import ceil
from statistics import median


def quantile(values, fraction):
    return sorted(values)[ceil(len(values) * fraction) - 1]


def sample(folder, build, mode, subscribers, cap, warm, events):
    suffix = {'stock': '', 'latency': '-lat', 'stages': '-stage'}[mode]
    exe = Path('bench') / (build + suffix + '.exe')
    framework, count = subscribers
    path = folder / 'row.csv'
    path.unlink(missing_ok=True)
    args = [exe, '--skip-schedulers', f'--framework={framework}', f'--events={events}',
            f'--consumers={count}', '--runs=1', '--delivery=async', f'--max-inflight={cap}', f'--csv={path}']
    out = subprocess.check_output(args, timeout=30, creationflags=subprocess.CREATE_NO_WINDOW,
                                  env=dict(os.environ, NEXUS_WARM=str(int(warm))))
    with path.open(encoding='utf-8-sig', newline='') as stream:
        row, = csv.DictReader(stream)
    keys = ('scenario', 'scheduler', 'delivery', 'events', 'consumers', 'runs', 'status', 'error')
    if tuple(row[k] for k in keys) != ('framework-compare', 'EventNexus(TTask-' + framework + ')',
                                       'async', str(events), str(count), '1', 'ok', ''):
        raise ValueError(row)
    total = events * count
    elapsed = int(row['avg_us'])
    if elapsed <= 0 or int(row['avg_throughput_evt_s']) != total * 1000000 // elapsed:
        raise ValueError(row)
    metrics = dict(batch_ms=elapsed / 1000)
    if mode == 'stock':
        return metrics
    lines = out.splitlines()
    ticks, = [line for line in lines if line.startswith(b'ticks ')]
    hz, n, p50, p95, p99 = map(int, ticks.split()[1:])
    if n != total or hz <= 0 or not 0 <= p50 <= p95 <= p99:
        raise ValueError(ticks)
    scale = hz / 1000
    metrics.update(p50_ms=p50 / scale, p95_ms=p95 / scale, p99_ms=p99 / scale)
    if mode == 'latency':
        return metrics
    pub, = [line for line in lines if line.startswith(b'publish ')]
    start, stop = map(int, pub.split()[1:])
    steps = [list(map(int, line.split()[1:])) for line in lines if line.startswith(b'step ')]
    if len(steps) != total or any(len(s) != 9 or not start <= s[0] <= s[1] <= s[2] <= s[3] <= s[4]
                                   or not s[5] or not s[6] for s in steps):
        raise ValueError('Missing or unordered samples')
    sent, submit, begin, enter, done, workers, size, idle, queued = zip(*steps)
    if any(done[i - 1] > submit[i] for i in range(1, total)):
        raise ValueError('Overlapping dispatch')
    latency = [b - a for a, b in zip(sent, enter)]
    if [quantile(latency, f) for f in (.50, .95, .99)] != [p50, p95, p99]:
        raise ValueError('Percentile mismatch')
    post_wait = [b - a for a, b in zip(sent, submit)]
    dispatch = [b - a for a, b in zip(submit, begin)]
    gap = [submit[i] - done[i - 1] for i in range(1, total)]
    # Only count handoff time once the next event has been posted.
    between = [submit[i] - max(sent[i], done[i - 1]) for i in range(count, total, count)]
    internal = [submit[i] - done[i - 1] for i in range(1, total) if i % count]
    entry = [b - a for a, b in zip(begin, enter)]
    work = [b - a for a, b in zip(enter, done)]
    span = done[-1] - submit[0]
    if sum(dispatch + entry + work + gap) != span:
        raise ValueError('Time accounting mismatch')
    metrics.update(publish_ms=(stop-start)/scale, span_ms=span/scale,
                   backlog_p95_ms=quantile(post_wait, .95)/scale,
                   submit_ms=sum(dispatch)/scale, first_ms=dispatch[0]/scale,
                   submit_p95_us=quantile(dispatch, .95)*1000/scale,
                   entry_ms=sum(entry)/scale, handler_ms=sum(work)/scale,
                   next_sub_ms=sum(internal)/scale, next_event_ms=sum(between)/scale,
                   no_post_ms=(sum(gap)-sum(internal)-sum(between))/scale,
                   thread_ids=len(set(workers)), pool_max=max(size), idle_median=median(idle),
                   queued_max=max(queued), waiting_at_publish=sum(t > stop for t in enter),
                   switches=sum(a != b for a,b in zip(workers, workers[1:])))
    return metrics


def main():
    kernel = ctypes.WinDLL('kernel32', use_last_error=True)
    if not kernel.SetProcessAffinityMask(ctypes.c_void_p(-1), 0x3c3c00):
        raise ctypes.WinError(ctypes.get_last_error())
    target, rounds, *builds = sys.argv[1:]
    rng = random.Random(1205)
    with tempfile.TemporaryDirectory() as folder, open(target, 'x', newline='') as stream:
        writer = None
        for number in range(1, int(rounds) + 1):
            cells = [(fw, 4, limit, mode, warm) for fw in ('weak', 'strong') for limit in (0, 64)
                     for mode, warm in [('stages', True), ('stages', False), ('stock', False), ('latency', False)]]
            rng.shuffle(cells)
            for fw, count, cap, mode, warm in cells:
                rng.shuffle(builds)
                for build in builds:
                    print(number, build, fw, count, cap, mode, warm, flush=True)
                    result = sample(Path(folder), build, mode, (fw, count), cap, warm, 2000)
                    data = dict(run=number, build=build, framework=fw, cap=cap, mode=mode,
                                warm=int(warm), **result)
                    if writer is None:
                        writer = csv.DictWriter(stream, fieldnames=FIELDS, lineterminator='\n')
                        writer.writeheader()
                    writer.writerow(data)
                    stream.flush()


FIELDS = ('run build framework cap mode warm batch_ms p50_ms p95_ms p99_ms publish_ms span_ms '
          'backlog_p95_ms submit_ms first_ms submit_p95_us entry_ms handler_ms next_sub_ms '
          'next_event_ms no_post_ms thread_ids pool_max idle_median queued_max waiting_at_publish switches').split()

if __name__ == '__main__':
    main()
