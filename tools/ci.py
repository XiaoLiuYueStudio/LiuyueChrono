"""Run the public test suite and rebuild each release file reproducibly."""
import subprocess, sys, tempfile, hashlib
from pathlib import Path
root=Path(__file__).resolve().parents[1]
def run(script):
    subprocess.run([sys.executable, root/script], cwd=root, check=True)
run('tests/check.py')
def build():
    run('tools/build.py')
    dist=root/'dist'
    return {p.name:hashlib.sha256(p.read_bytes()).hexdigest() for p in dist.iterdir()
            if p.name.endswith('-1.2.7.zip') or p.name=='SHA256SUMS'}
first=build()
assert len(first)==4 and first==build()
print("PASS repeatable build")
