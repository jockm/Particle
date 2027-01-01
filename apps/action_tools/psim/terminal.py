"""Runs a program at a terminal of its own, and types keys, for port_test.py.

The terminal belongs to this file, run as a program (the holder), which runs the
other one. On macOS a terminal is gone when the program that it belongs to ends,
so the holder looks at the terminal before and after, tells what it saw, and ends
only when everything that was shown is read.

  terminal.py TELL WAIT PROGRAM [args]    (the holder; TELL and WAIT are pipes)

Standard library only.
"""

import fcntl
import os
import pty
import select
import signal
import struct
import subprocess
import sys
import termios
import time

# "Read the waiting keys again": macOS sets it when the lines come back
PENDIN = 0x20000000 if sys.platform == "darwin" else 0x4000
LONGEST = 20                    # Seconds
AFTER_RAW = 0.5                 # The Dart psim takes the terminal in two steps


def how_it_is():
    now = termios.tcgetattr(0)
    now[3] &= ~PENDIN
    return now


def hold(tell, wait, command):
    for s in (signal.SIGINT, signal.SIGQUIT, signal.SIGTSTP):
        signal.signal(s, lambda *_: None)       # Ctrl-C is for the program, not for the holder
    before = how_it_is()
    status = subprocess.call(command)
    same = how_it_is() == before
    os.write(tell, b"%d %d" % (status, same))
    os.read(wait, 1)


def run_at(command, keys, shown_there, pause):
    """Runs command with a terminal as its input, and also as its output when
    shown_there, and types the keys one after the other, each when nothing came
    for pause seconds, or when something did. What it says, its status, and
    whether the terminal is as it was before."""
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 200, 0, 0))    # Without a size it is no terminal to Dart
    told, tell = os.pipe()
    wait, done = os.pipe()
    if shown_there:
        said, output = master, slave
    else:
        said, output = os.pipe()
    p = subprocess.Popen([sys.executable, os.path.abspath(__file__), str(tell), str(wait), *command],
                         stdin=slave, stdout=output, stderr=output, start_new_session=True, pass_fds=(tell, wait),
                         preexec_fn=lambda: fcntl.ioctl(0, termios.TIOCSCTTY, 0))       # Its own /dev/tty
    out = b""
    left = list(keys)
    raw = False
    result = None
    until = time.time() + LONGEST
    while time.time() < until:
        ready = select.select([said, told], [], [], pause)[0]
        if said in ready:
            out += os.read(said, 4096)
        elif told in ready and result is None:
            result = os.read(told, 99)
            until = min(until, time.time() + 2)
        elif result is not None:
            break                               # It has ended, and all is read
        if result is not None:
            if said not in ready and not select.select([said], [], [], pause)[0]:
                break
            continue
        if not termios.tcgetattr(slave)[3] & termios.ICANON:
            if not raw:
                raw = True
                time.sleep(AFTER_RAW)
            # At a terminal the program takes it for each line: a key waits until it asks
            if left and (not shown_there or said not in ready):
                os.write(master, left.pop(0))
    if result is None:
        os.killpg(p.pid, signal.SIGKILL)
    for fd in {done, master, slave, told, tell, wait, said, output}:
        os.close(fd)
    p.wait()
    if result is None:
        print(f"{command[0]} didn't end with the keys {keys}")
        return {"status": b"none", "says": out, "errors": b"it didn't end"}
    status, same = result.split()
    return {"status": status, "says": out, "errors": b"" if same == b"1" else b"the terminal isn't as it was"}


if __name__ == "__main__":
    hold(int(sys.argv[1]), int(sys.argv[2]), sys.argv[3:])
