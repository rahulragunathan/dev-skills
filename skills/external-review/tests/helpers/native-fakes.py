#!/usr/bin/env python3
"""Give each fake CLI a native launcher, so deadline.py can run it on Windows.

    python3 -I -X utf8 native-fakes.py <new folder> <name>...

deadline.py runs native programs only (a .cmd would pass its arguments through cmd.exe), while
the suites' fakes are bash scripts. This builds a wheel by hand, with one console script per
name, installs it offline with pip into <folder>/venv, and copies each launcher into
<folder>/bin: <name>.exe on Windows, a Python script on POSIX. Each launcher runs
`$FAKE_BASH "$FAKE_BIN/<name>" args...` (FAKE_BASH defaults to bash) and exits with its
status, so a test keeps writing its fakes as bash scripts in $FAKE_BIN. With FAKE_ARGS set,
it first writes each argument it received, as <arg> on its own line, to that file: the hop from
it to bash re-parses the command line by MSYS rules, so a test of how a native program receives
its arguments reads that file. On Windows set
FAKE_BASH to Git Bash's own bash.exe, since a bare `bash` can find WSL's in System32.

The folder belongs in the suite's temporary folder, never in the checkout or a synced folder. POSIX could run the
scripts directly; it uses the same launchers so both platforms run one code path.
"""
from __future__ import annotations

import base64
import hashlib
import os
import shutil
import subprocess
import sys
import tempfile
import zipfile

LAUNCHER = '''import os, subprocess, sys
def main():
    if os.environ.get("FAKE_ARGS"):   # the arguments exactly as this native program received them
        with open(os.environ["FAKE_ARGS"], "w", encoding="utf-8", newline="\\n") as f:
            f.writelines(f"<{a}>\\n" for a in sys.argv[1:])
    name = os.path.splitext(os.path.basename(sys.argv[0]))[0]
    script = os.path.join(os.environ["FAKE_BIN"], name)
    sys.exit(subprocess.run([os.environ.get("FAKE_BASH", "bash"), script, *sys.argv[1:]]).returncode)
'''


def record_line(name: str, data: bytes) -> str:
    digest = base64.urlsafe_b64encode(hashlib.sha256(data).digest()).rstrip(b"=").decode()
    return f"{name},sha256={digest},{len(data)}"


def build_wheel(folder: str, names: list[str]) -> str:
    dist = "fakecli-1.0.dist-info"
    files = {
        "fakecli.py": LAUNCHER.encode(),
        f"{dist}/METADATA": b"Metadata-Version: 2.1\nName: fakecli\nVersion: 1.0\n",
        f"{dist}/WHEEL": b"Wheel-Version: 1.0\nGenerator: native-fakes\nRoot-Is-Purelib: true\nTag: py3-none-any\n",
        f"{dist}/entry_points.txt": ("[console_scripts]\n" + "".join(
            f"{n} = fakecli:main\n" for n in names)).encode(),
    }
    record = "\n".join(record_line(n, d) for n, d in files.items()) + f"\n{dist}/RECORD,,\n"
    files[f"{dist}/RECORD"] = record.encode()
    path = os.path.join(folder, "fakecli-1.0-py3-none-any.whl")
    with zipfile.ZipFile(path, "w") as z:
        for name, data in files.items():
            z.writestr(name, data)
    return path


def main(argv: list[str]) -> int:
    if len(argv) < 2:
        print("usage: native-fakes.py <new folder> <name>...", file=sys.stderr)
        return 64
    folder, names = argv[0], argv[1:]
    venv, out = os.path.join(folder, "venv"), os.path.join(folder, "bin")
    subprocess.run([sys.executable, "-m", "venv", venv], check=True)
    scripts = os.path.join(venv, "Scripts" if os.name == "nt" else "bin")
    python = os.path.join(scripts, "python")
    with tempfile.TemporaryDirectory() as tmp:
        wheel = build_wheel(tmp, names)
        subprocess.run([python, "-m", "pip", "install", "--quiet", "--no-index",
                        "--disable-pip-version-check", wheel], check=True)
    os.makedirs(out)
    suffix = ".exe" if os.name == "nt" else ""
    for name in names:
        # A launcher finds its interpreter by absolute path, so it runs from any folder.
        shutil.copy2(os.path.join(scripts, name + suffix), out)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
