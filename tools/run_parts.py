"""Runs a long test file in parts at the same time. Every part is a section that starts with a '# -----' line at the left edge.

Usage: python -I tools/run_parts.py <test name> [number of parts]      for example: python -I tools/run_parts.py forestry 5
A section has to bring its own variables. Everything before the first section after the last class or function is shared.
"""
import re
import subprocess
import sys
import tempfile
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
name, count = sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 4
path = os.path.join(ROOT, "tools", f"test_{name}.py")
text = open(path, encoding="utf-8").read()
sections = re.split(r"(?m)^(?=# -{20,})", text)
last = max(i for i, s in enumerate(sections) if re.search(r"(?m)^(class|def) ", s))
common, rest = "".join(sections[:last + 1]), sections[last + 1:]
if not rest:
    print(f"{name}: helpers are defined up to the last section, so it runs in one piece")
    common, rest, count = "", [text], 1
    rest[0] = text.replace("__file__", repr(path))
common = common.replace("__file__", repr(path))
jobs = []
with tempfile.TemporaryDirectory() as folder:
    for part in range(count):
        chosen = rest[part::count]
        if not chosen:
            continue
        file = os.path.join(folder, f"part{part}.py")
        # The shared checks only count once.
        with open(file, "w", encoding="utf-8") as out:
            out.write(common + "\n" + "".join(chosen) + "\nsys.exit(failures > 0)\n")
        jobs.append(subprocess.Popen([sys.executable, "-I", file], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True))
    lines, broken = [], 0
    for job in jobs:
        out, _ = job.communicate()
        lines += out.splitlines()
        broken += job.returncode not in (0, 1) or "Traceback" in out
ok = {x for x in lines if x.startswith("ok")}
bad = {x for x in lines if x.startswith("FAIL")}
for line in sorted(bad) + [x for x in lines if re.match(r"\w*Error", x)]:
    print(line[:400])
print(f"{name}: {len(ok)} ok, {len(bad)} failed, {broken} parts broke off")
if not ok:
    print("ERROR no checks ran")
sys.exit(bool(bad or broken or not ok))
