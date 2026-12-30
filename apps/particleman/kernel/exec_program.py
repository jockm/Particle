#!/usr/bin/env python3
"""Runs one program on ParticleMan in psim, and passes on what it writes:

  exec_program.py [--programs FOLDER] PSIM CLUSTER_JSON PARTICLE_OS WORK_DIR THINSRV PROGRAM.bin

`action test --type program --exec` uses it (make test-std-particleman).
PROGRAM.bin is what `action build --type program` makes. thinsrv serves an
empty temporary folder as /boot, with PARTICLE_OS as PARTICLE.OS, the program
as prog/program.prg, the .prg files of FOLDER beside it, and a folder
build/test to write in; psim boots the kernel with run="program x".

Standard library only. The exit status is 0 when the program's is, and
otherwise 1 (or psim's own).
"""

import re
import shutil
import subprocess
import sys
import threading
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parents[2] / "firmware/particleman/image"))
import pm_image  # noqa: E402
from files_test import free_port, served_folder, wait_for_server, write_config  # noqa: E402

SECONDS = 600.0                 # A program that takes longer is stopped
ENDED = b"ParticleMan kernel: every program has ended"
STATUS = re.compile(rb"worker 2: [^\n]*exit 0x([0-9A-F]{8})")


def main(argv):
    programs = None
    if argv[:1] == ["--programs"]:
        programs, argv = Path(argv[1]), argv[2:]
    psim, cluster, os_image, work, thinsrv, image = argv
    found = shutil.which(thinsrv) if "/" not in thinsrv else thinsrv
    if not found or not Path(found).is_file():
        print(f"exec_program: there is no thinsrv at '{thinsrv}'")
        return 1
    work = Path(work)
    root = served_folder(work)
    shutil.rmtree(root, ignore_errors=True)
    (root / "prog").mkdir(parents=True)
    (root / "build" / "test").mkdir(parents=True)
    shutil.copyfile(os_image, root / "PARTICLE.OS")
    for p in sorted(programs.glob("*.prg")) if programs else []:
        if not p.name.startswith("._"):
            shutil.copyfile(p, root / "prog" / p.name)
    program = root / "prog" / "program.prg"
    program.write_bytes(bytes(pm_image.extract(Path(image).read_bytes(),
                                               pm_image.constants()["PmWorkerProgramBase"])))
    pm_image.seal(program)
    port = free_port()
    toml = write_config(work, root, port)
    server = subprocess.Popen([str(Path(found).resolve()), "--config", str(toml.resolve())], cwd=work,
                              stdout=sys.stdout, stderr=subprocess.STDOUT)
    try:
        if not wait_for_server(port, server):
            print("exec_program: thinsrv did not answer")
            return 1
        return boot(psim, cluster, port)
    finally:
        server.terminate()
        try:
            server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            server.kill()


def boot(psim, cluster, port):
    """Boots the kernel, passes on the console, and gives the exit status."""
    proc = subprocess.Popen([psim, "-C", str(cluster), "--no-exit-on-reset", "--max-cycles", "40000000000"],
                            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    late = threading.Timer(SECONDS, proc.kill)
    late.start()
    text = b""
    try:
        proc.stdin.write(f"set ip=127.0.0.1\nset port={port}\nset run=program x\nboot thinsrv\n".encode())
        proc.stdin.flush()
        while ENDED not in text:
            chunk = proc.stdout.read1(65536)
            if not chunk:
                break
            sys.stdout.buffer.write(chunk)
            sys.stdout.buffer.flush()
            text = text[-4000:] + chunk
    finally:
        late.cancel()
        ended = proc.poll()
        proc.kill()
        proc.wait()
    status = STATUS.findall(text)
    if status:
        return 0 if int(status[-1], 16) == 0 else 1
    return ended or 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
