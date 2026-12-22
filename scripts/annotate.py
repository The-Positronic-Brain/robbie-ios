#!/usr/bin/env python3
"""Runs a build or test command and repeats its errors as GitHub annotations.

Annotations are readable without signing in, which logs are not. GitHub shows ten per step, so
errors are grouped, several to an annotation.
"""
import re
import subprocess
import sys

run = subprocess.Popen(sys.argv[1:], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
found, tail = [], []
for line in run.stdout:
    sys.stdout.write(line)
    tail = (tail + [line.rstrip()])[-25:]
    if re.search(r"\berror: ", line) and line.strip() not in found:
        found.append(line.strip())
code = run.wait()
if code:
    lines = [re.sub(r"^.*/robbie-ios/robbie-ios/", "", text)[:400] for text in found] or tail
    sys.stdout.flush()
    for start in range(0, min(len(lines), 90), 10):
        text = "\n".join(lines[start : start + 10])
        print("::error::" + text.replace("%", "%25").replace("\r", "").replace("\n", "%0A"))
    print(f"::error::{len(found)} distinct errors, exit code {code}")
sys.exit(code)
