#!/usr/bin/env python3
"""Bounded synthetic sidebar & living-spirit validation; no credentials, account logs or persistent settings."""
import argparse
import json
import os
from pathlib import Path
import re
import statistics
import subprocess

parser = argparse.ArgumentParser()
parser.add_argument('--trace', action='store_true', help='Record Instruments separately from resource sampling')
parser.add_argument('--roam-benchmark', action='store_true', help='Measure living spirit resting 0Hz vs active 30Hz burst CPU/RAM/wakeups')
parser.add_argument('--output', required=True, type=Path)
args = parser.parse_args()
root = Path(__file__).resolve().parent.parent
out = args.output.resolve()
out.mkdir(parents=True, exist_ok=True)
app = root / 'build/AetherNotchQuota.app/Contents/MacOS/NotchQuota'
env = {key: os.environ[key] for key in ('HOME', 'PATH', 'TMPDIR') if key in os.environ}
env['NOTCHQUOTA_SMOKE_DIR'] = str(out)


def ensure_probe() -> Path:
    probe_dir = root / '.build/performance'
    probe_dir.mkdir(parents=True, exist_ok=True)
    probe = probe_dir / 'probe'
    src = root / 'scripts/performance-probe.swift'
    if not probe.exists() or src.stat().st_mtime > probe.stat().st_mtime:
        subprocess.run(['xcrun', 'swiftc', '-O', str(src), '-o', str(probe)], check=True)
    return probe


children = []
try:
    mode_flag = '--roam-benchmark' if args.roam_benchmark else '--benchmark'
    with (out / 'scenarios.log').open('w') as log:
        process = subprocess.Popen([str(app), '--sidebar-test', mode_flag], stdout=log, stderr=subprocess.STDOUT, env=env)
    children.append(process)
    (out / 'pid.txt').write_text(str(process.pid))
    if args.trace:
        with (out / 'trace.log').open('w') as log:
            recorder = subprocess.Popen(
                ['xcrun', 'xctrace', 'record', '--template', 'Animation Hitches', '--attach', str(process.pid),
                 '--time-limit', '60s', '--output', str(out / 'animation.trace')],
                stdout=log, stderr=subprocess.STDOUT
            )
    else:
        probe = ensure_probe()
        sample_duration = '90' if args.roam_benchmark else '180'
        sample_interval = '1' if args.roam_benchmark else '5'
        with (out / 'resources.jsonl').open('w') as log:
            recorder = subprocess.Popen([str(probe), sample_duration, sample_interval, str(process.pid)], stdout=log)
    children.append(recorder)
    print(f'Sidebar test PID {process.pid} ({mode_flag}); output {out}', flush=True)
    result = process.wait(timeout=95 if args.roam_benchmark else 185)
    recorder.wait(timeout=240 if args.trace else 25)
    text = (out / 'scenarios.log').read_text()
    assert result == 0 and 'SIDEBAR COMPLETE: PASS' in text and ': FAIL' not in text, 'Sidebar interaction checks failed'
    if args.trace:
        assert recorder.returncode == 0, 'Instruments failed to save a complete trace; frame result is inconclusive'

    summary = {'uiChecksPassed': text.count(': PASS'), 'trace': args.trace, 'roamBenchmark': args.roam_benchmark}
    if not args.trace:
        samples = [json.loads(line) for line in (out / 'resources.jsonl').read_text().splitlines() if line]
        if args.roam_benchmark:
            phases = [(name, float(stamp)) for name, stamp in re.findall(r'ROAM_BENCH (rest1_start|active_start|rest2_start|complete) ([\d.]+)', text)]
            stamps = dict(phases)
            windows = [
                ('rest1', stamps['rest1_start'] + 2.0, stamps['active_start']),
                ('active', stamps['active_start'] + 0.5, stamps['rest2_start']),
                ('rest2', stamps['rest2_start'] + 3.0, stamps['complete']),
            ]
            for name, start, end in windows:
                selected = [s for s in samples if s.get('event') == 'sample' and s['timestamp'] - s['interval_s'] >= start and s['timestamp'] <= end]
                assert selected, f'No complete samples for {name}'
                summary[name] = {
                    'samples': len(selected),
                    'meanCPUPercentOneCore': round(statistics.mean(s['cpu_percent_one_core'] for s in selected), 4),
                    'maxCPUPercentOneCore': round(max(s['cpu_percent_one_core'] for s in selected), 4),
                    'maxFootprintMiB': round(max(s['footprint_mib'] for s in selected), 2),
                    'maxRSSMiB': round(max(s['rss_mib'] for s in selected), 2),
                    'meanIdleWakeupsPerSecond': round(statistics.mean(s['idle_wakeups_per_s'] for s in selected), 3),
                    'maxIdleWakeupsPerSecond': round(max(s['idle_wakeups_per_s'] for s in selected), 3),
                }
            # Enforce resting zero-wakeup & leak budgets
            assert summary['rest1']['meanCPUPercentOneCore'] < 0.08, f"rest1 CPU too high: {summary['rest1']}"
            assert summary['rest1']['meanIdleWakeupsPerSecond'] < 0.2, f"rest1 wakeups too high: {summary['rest1']}"
            assert summary['rest2']['meanCPUPercentOneCore'] < 0.08, f"rest2 CPU failed to settle: {summary['rest2']}"
            assert summary['rest2']['meanIdleWakeupsPerSecond'] < 0.2, f"rest2 wakeups failed to settle: {summary['rest2']}"
            assert summary['rest2']['maxFootprintMiB'] - summary['rest1']['maxFootprintMiB'] <= 4.0, (
                f"Footprint grew across spirit switch/burst: {summary['rest1']['maxFootprintMiB']} -> {summary['rest2']['maxFootprintMiB']}"
            )
            summary['limits'] = 'Synthetic living-spirit 3-phase benchmark (resting 0Hz -> orb/climb/switch/zoomies/treat burst -> resting 0Hz). Does not include WindowServer/GPU total energy.'
        else:
            phases = [(name, float(stamp)) for name, stamp in re.findall(r'BENCH (idle_start|switching_start|idle_after_switching) ([\d.]+)', text)]
            for index, (name, start) in enumerate(phases):
                end = phases[index + 1][1] if index + 1 < len(phases) else float('inf')
                selected = [s for s in samples if s.get('event') == 'sample' and s['timestamp'] - s['interval_s'] >= start + (4 if name.startswith('idle') else 0) and s['timestamp'] < end]
                assert selected, f'No complete samples for {name}'
                summary[name] = {
                    'samples': len(selected),
                    'meanCPUPercentOneCore': statistics.mean(s['cpu_percent_one_core'] for s in selected),
                    'maxCPUPercentOneCore': max(s['cpu_percent_one_core'] for s in selected),
                    'maxFootprintMiB': max(s['footprint_mib'] for s in selected),
                    'maxRSSMiB': max(s['rss_mib'] for s in selected),
                    'meanIdleWakeupsPerSecond': statistics.mean(s['idle_wakeups_per_s'] for s in selected),
                }
            summary['selectionMainThreadMS'] = dict(zip(('p50', 'p95', 'max'), map(float, re.search(r'selection_main_thread_ms p50=([\d.]+) p95=([\d.]+) max=([\d.]+)', text).groups())))
            summary['limits'] = 'Synthetic seven-account cached data. Selection work time is not rendered frame time. Instruments is captured separately to avoid inflating resource measurements.'
    (out / 'summary.json').write_text(json.dumps(summary, indent=2) + '\n')
    print(json.dumps(summary, indent=2), flush=True)
finally:
    for child in children:
        if child.poll() is None:
            child.terminate()
            try:
                child.wait(timeout=5)
            except subprocess.TimeoutExpired:
                child.kill()
                child.wait()
