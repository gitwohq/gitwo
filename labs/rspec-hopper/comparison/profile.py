"""Profile one isolated command on Linux; Redis and profiler are excluded."""
import json
import os
import pathlib
import subprocess
import sys
import time


def group_rss_kib(pgid):
    total = 0
    page_size = os.sysconf("SC_PAGE_SIZE")
    for entry in pathlib.Path("/proc").iterdir():
        if not entry.name.isdigit():
            continue
        try:
            fields = (entry / "stat").read_text().rsplit(")", 1)[1].split()
            if int(fields[2]) == pgid:
                total += max(0, int(fields[21])) * page_size // 1024
        except (OSError, ValueError, IndexError):
            continue
    return total


output, *command = sys.argv[1:]
start = time.monotonic()
child = subprocess.Popen(command, start_new_session=True)
peak = 0
samples = 0
while True:
    pid, status, usage = os.wait4(child.pid, os.WNOHANG)
    if pid:
        child.returncode = os.waitstatus_to_exitcode(status)
        break
    peak = max(peak, group_rss_kib(child.pid))
    samples += 1
    time.sleep(0.05)
elapsed = time.monotonic() - start
result = {
    "elapsed_seconds": elapsed,
    "cpu_user_seconds": usage.ru_utime,
    "cpu_system_seconds": usage.ru_stime,
    "cpu_total_seconds": usage.ru_utime + usage.ru_stime,
    "sampled_peak_group_rss_kib": peak,
    "rss_samples": samples,
    "rss_sampling_interval_seconds": 0.05,
    "exit_code": child.returncode,
}
pathlib.Path(output).write_text(json.dumps(result) + "\n")
sys.exit(child.returncode if child.returncode >= 0 else 128 - child.returncode)
