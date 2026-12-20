"""Runs every test, several at the same time. Usage: python -I tools/run_all.py [first | second]     (both halves together take about two minutes)"""
import os
import re
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
IN_PARTS = {"forestry": 6, "manager": 5, "roads": 5}     # the long ones are split, see run_parts.py
AT_ONCE = max(2, min(8, (os.cpu_count() or 4) - 2))
names = sorted(re.match(r"test_(\w+)\.py", name)[1] for name in os.listdir(os.path.join(ROOT, "tools")) if name.startswith("test_") and name.endswith(".py"))
if "first" in sys.argv:
    names = names[::2]
elif "second" in sys.argv:
    names = names[1::2]


def run(name):
    start = time.time()
    command = [os.path.join(ROOT, "tools", "run_parts.py"), name, str(IN_PARTS[name])] if name in IN_PARTS else [os.path.join(ROOT, "tools", f"test_{name}.py")]
    job = subprocess.run([sys.executable, "-I", *command], capture_output=True, text=True, encoding="utf-8", errors="replace", cwd=ROOT)
    lines = (job.stdout + job.stderr).splitlines()
    counted = re.search(r": (\d+) ok, (\d+) failed", lines[-1]) if name in IN_PARTS and lines else None
    good = int(counted[1]) if counted else sum(line.startswith("ok") for line in lines)
    return name, good, [line for line in lines if line.startswith("FAIL") or re.match(r"[\w.]*Error", line)], job.returncode, time.time() - start


begin, total, bad = time.time(), 0, 0
with ThreadPoolExecutor(AT_ONCE) as pool:
    for name, good, problems, code, took in pool.map(run, names):
        total += good
        bad += bool(problems or code or not good)
        print(f"{name:<14}{good:>4} ok{'' if not (problems or code or not good) else '   FAILED'}   {took:.0f} s")
        for line in problems[:6]:
            print("      " + line[:300])
print(f"{total} checks, {bad} of {len(names)} tests with problems, {time.time() - begin:.0f} s")
sys.exit(bad > 0)
