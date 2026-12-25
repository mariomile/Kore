#!/usr/bin/env python3
"""The vault MemoryFlowTests opens: make-page-vault.py's with a memory
(add-memory.py). No real content.

    python3 bench/make-memory-vault.py <empty dir>
"""
import pathlib, subprocess, sys

here = pathlib.Path(__file__).resolve().parent
for script in ("make-page-vault.py", "add-memory.py"):
    subprocess.run([sys.executable, here / script, sys.argv[1]], check=True)
