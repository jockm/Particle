#!/usr/bin/env python3
"""ParticleBuilder's window test: a small client that tries ThinServer's window.

    python3 apps/tools/particlebuilder/window_test.py

It starts ThinServer (built with cargo, in ../ThinServer) on a port of its own, and
opens kernel.act in its window as ParticleBuilder will. The Steps view at the
left says what to do. The test checks each step itself, and goes on when it
worked. At the end it writes a report. One datagram in ten is lost on purpose,
in each direction.

Options:
    --thinserver DIR   where ThinServer is (default: ThinServer beside this repository)
    --thinsrv FILE     run this program, and don't build one
    --report FILE      where the report goes (default: build/particlebuilder_window_report.txt)
    --lose PERCENT     datagrams to lose (default 10)
    --steps A-B        only these steps

Nothing is changed on disk but the report. Needs Python 3.8, and nothing else.
"""

import argparse
import collections
import os
import platform
import random
import re
import select
import socket
import struct
import subprocess
import sys
import tempfile
import time
import zlib

REPO = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", ".."))
MAC = sys.platform == "darwin"
CMD = "Cmd" if MAC else "Ctrl"

# Messages, flags and kinds: ThinServer's docs/ARCHITECTURE_AND_PROTOCOL.md, section 3
OPEN, CLOSE, PING, ACK, ERROR = 0x10, 0x12, 0x13, 0x15, 0x16
TAB_SET, TAB_SELECT, TAB_CLOSE, KEYS_SET = 0x18, 0x19, 0x1A, 0x1B
DISPLAY_SET, ELEM_UPDATE = 0x20, 0x21
CODE_LOAD, CODE_EDIT, CODE_ACK, CODE_CHECK, CODE_STYLE = 0x25, 0x26, 0x27, 0x28, 0x29
CODE_MARK, CODE_VIEW, LAYOUT_SET, MENU_SET, LIST_ROWS = 0x2A, 0x2B, 0x2C, 0x2D, 0x2E
UI_EVT, CODE_EVT, CODE_STATE, LAYOUT_EVT, ITEM_EVT, CHECK_RESP = 0x30, 0x31, 0x32, 0x33, 0x34, 0x35
ACK_REQ, IS_REPLY, MORE = 1, 2, 4
CONFLICT = 17
CLICK, TAB_CLOSED, KEY = 1, 6, 7
CHOSEN, SELECTED, OPENED, MARGIN = 1, 2, 3, 6
LABEL, BUTTON, DIVIDER, LOG, CODE, LIST = 1, 2, 8, 10, 11, 12

# The views
STEPS, FILES, EDITOR, OUTPUT, SCRATCH = 1, 2, 3, 4, 5
NAMES = {STEPS: "Steps", FILES: "Files", EDITOR: "kernel.act", OUTPUT: "Output", SCRATCH: "scratch.act"}


def even(b):
    return b + b"\0" if len(b) % 2 else b


def w16(*v):
    return struct.pack("<%dH" % len(v), *v)


def w32(*v):
    return struct.pack("<%dI" % len(v), *v)


def text16(s):
    b = s.encode()
    return w16(len(b)) + even(b)


class Session:
    """One session with ThinServer: sends until answered, and answers what must be answered."""

    def __init__(self, port, sid, title, lose):
        self.port, self.sid, self.title, self.lose = port, sid, title, lose
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.bind(("127.0.0.1", 0))
        self.sock.setblocking(False)
        self.seq = 0
        self.queue = collections.deque()  # (type, flags, payload or function, done, bulk)
        self.out = {}  # seq -> [last sent, datagram, done, bulk]
        self.seen = collections.deque(maxlen=512)
        self.handlers = {}
        self.errors = []
        self.errors_before = 0
        self.last_ping = 0
        self.closed = False

    def raw(self, data):
        if random.random() >= self.lose:
            try:
                self.sock.sendto(data, ("127.0.0.1", self.port))
            except OSError:
                pass

    def packet(self, kind, flags, seq, payload, status=0):
        return struct.pack("<BBHHHHH", 1, kind, flags, self.sid, seq, len(payload), status) + payload

    def send(self, kind, payload, done=None, flags=0, bulk=False):
        """Queued. Bulk messages go eight at a time, the others one by one, in order."""
        self.queue.append((kind, flags, payload, done, bulk))

    def send_now(self, kind, payload):
        self.seq = self.seq % 65535 + 1
        self.raw(self.packet(kind, 0, self.seq, payload))

    def busy(self):
        return bool(self.queue or self.out)

    def pump(self, now):
        while True:
            try:
                data, _ = self.sock.recvfrom(4096)
            except (BlockingIOError, ConnectionError):
                break
            if len(data) < 12 or random.random() < self.lose:
                continue
            _, kind, flags, sid, seq, size, status = struct.unpack_from("<BBHHHHH", data)
            body = data[12 : 12 + size]
            if sid != self.sid:
                continue
            if flags & IS_REPLY or kind in (ACK, ERROR):
                entry = self.out.pop(seq, None)
                if entry:
                    if status not in (0, CONFLICT):
                        self.errors.append("message 0x%02X answered with error %d" % (entry[1][1], status))
                    if entry[2]:
                        entry[2](status, body)
                continue
            if flags & ACK_REQ:
                self.raw(self.packet(ACK, IS_REPLY, seq, b""))
                if seq in self.seen:
                    continue
                self.seen.append(seq)
            if kind in self.handlers:
                self.handlers[kind](body, flags)
        while self.queue:
            kind, flags, payload, done, bulk = self.queue[0]
            if self.out and not (bulk and len(self.out) < 8 and all(e[3] for e in self.out.values())):
                break
            self.queue.popleft()
            if callable(payload):
                payload = payload()
                if payload is None:
                    continue
                payload, flags = payload
            self.seq = self.seq % 65535 + 1
            # These two have an answer of their own, and need no ACK as well
            data = self.packet(kind, flags | (0 if kind in (OPEN, CODE_CHECK) else ACK_REQ), self.seq, payload)
            self.out[self.seq] = [now, data, done, bulk]
            self.raw(data)
        for entry in self.out.values():
            if now - entry[0] > 0.15:
                entry[0] = now
                self.raw(entry[1])
        if now - self.last_ping > 5 and not self.closed:
            self.last_ping = now
            self.send_now(PING, b"")


WORDS = re.compile(
    rb"(?P<comment>//[^\n]*)|(?P<string>\"(?:\\.|[^\"\\\n])*\"|'(?:\\.|[^'\\\n])*')"
    rb"|(?P<number>\b(?:0x[0-9A-Fa-f_]+|[0-9]+)\b)"
    rb"|(?P<type>\b(?:u8|u16|u32|i8|i16|i32|bool|void|string|chan)\b)"
    rb"|(?P<word>\b(?:if|else|while|for|return|break|continue|import|const|struct|enum|switch|case|default|asm|spawn|true|false|sizeof|static|volatile|package)\b)"
)
STYLE = {"word": 1, "type": 2, "number": 3, "string": 4, "comment": 5}


class Editor:
    """The client's copy of one file in a code editor, with the numbered edits."""

    def __init__(self, session, tab, elem, text):
        self.s, self.tab, self.elem = session, tab, elem
        self.gen = 1
        self.text = bytearray(text)
        self.server_no = 0  # the last of ThinServer's edits that is in self.text
        self.client_no = 0  # the last of our own
        self.pending = None  # our edit that isn't answered yet
        self.typed = []  # the person's edits since the last look: (at, removed, added)
        self.groups = []  # for undo
        self.in_group = False
        self.cursor = self.anchor = 0
        self.top = self.rows = 0
        self.states = 0
        self.dirty = None  # lines whose colours must be sent, first and last
        self.lines = None
        self.user_edits = self.own_edits = self.conflicts = 0

    def head(self):
        return w16(self.tab, self.elem, self.gen)

    def load(self):
        text = bytes(self.text)
        for at in range(0, max(len(text), 1), 960):
            part = text[at : at + 960]
            self.s.send(CODE_LOAD, self.head() + w16(len(part)) + w32(len(text), at) + even(part), bulk=True)
        self.dirty = [0, text.count(b"\n")]

    # The text
    def starts(self):
        if self.lines is None:
            self.lines = [0] + [m.end() for m in re.finditer(b"\n", self.text)]
        return self.lines

    def line_of(self, at):
        return self.text.count(b"\n", 0, at)

    def splice(self, at, removed, data):
        old = bytes(self.text[at : at + removed])
        first, gone, new = self.line_of(at), old.count(b"\n"), data.count(b"\n")
        self.text[at : at + removed] = data
        self.lines = None
        if self.dirty:
            a, b = self.dirty
            b = max(b + new - gone, first + new) if b >= first else b
            self.dirty = [min(a, first), max(b, first + new)]
        else:
            self.dirty = [first, first + new]
        return old

    # ThinServer's edits
    def on_edit(self, body, flags):
        _, _, gen, _, no, base, at, removed, size, _ = struct.unpack_from("<HHHHIIIIHH", body)
        data = body[28 : 28 + size]
        if gen != self.gen:
            return
        if no == self.server_no + 1:
            if base > self.client_no and self.pending:
                self.accept()
            old = self.splice(at, removed, data)
            self.typed.append((at, old, data))
            self.user_edits += 1
            if not self.in_group:
                self.groups.append([])
            self.groups[-1].append((at, old, data))
            self.in_group = bool(flags & MORE)
            self.server_no = no
        self.s.send_now(CODE_ACK, self.head() + w16(0) + w32(self.server_no))

    # Our own edits: `make` gives (at, removed, data) for the text as it is when it is sent
    def change(self, make):
        def payload():
            what = make()
            if what is None:
                return None
            at, removed, data = what
            self.pending = what
            return (
                self.head() + w16(0) + w32(self.client_no + 1, self.server_no, at, removed)
                + w16(len(data), 0) + even(data)
            ), 0

        def done(status, _):
            if status == CONFLICT:
                self.pending = None
                self.conflicts += 1
                self.s.queue.appendleft((CODE_EDIT, 0, payload, done, False))
            elif self.pending:
                self.accept()

        self.s.send(CODE_EDIT, payload, done)

    def accept(self):
        self.splice(*self.pending)
        self.pending = None
        self.client_no += 1
        self.own_edits += 1

    def undo(self):
        if not self.groups:
            return
        for at, old, new in reversed(self.groups.pop()):
            self.change(lambda at=at, old=old, new=new: (at, len(new), old))

    # Colours, marks, and where the editor looks
    def paint(self):
        """Sends a few lines' colours, when nothing else waits."""
        if not self.dirty or self.s.busy() or self.pending:
            return
        starts = self.starts()
        first, last = self.dirty
        last = min(last, len(starts) - 1)
        for _ in range(8):
            if first > last:
                break
            body, count, line = b"", 0, first
            while line <= last and count < 60:
                a = starts[line]
                b = starts[line + 1] - 1 if line + 1 < len(starts) else len(self.text)
                runs = [(m.start(), m.end() - m.start(), STYLE[m.lastgroup]) for m in WORDS.finditer(bytes(self.text[a:b]))][:40]
                part = w16(len(runs)) + b"".join(w16(*r) for r in runs)
                if len(body) + len(part) > 980:
                    break
                body, count, line = body + part, count + 1, line + 1
            self.s.send(CODE_STYLE, self.head() + w16(count) + w32(self.server_no, first) + body, bulk=True)
            first = line
        self.dirty = [first, last] if first <= last else None

    def mark(self, kind, lines):
        self.s.send(CODE_MARK, lambda: (self.head() + w16(kind) + w32(self.server_no) + w16(len(lines), 0) + w32(*lines), 0))

    def view(self, cursor, anchor=None, focus=True):
        anchor = cursor if anchor is None else anchor
        self.s.send(CODE_VIEW, lambda: (self.head() + w16(int(focus)) + w32(self.server_no, cursor, anchor), 0))

    def on_state(self, body, _):
        gen, rows, no, top, cursor, anchor = struct.unpack_from("<HHIIII", body, 4)
        if gen == self.gen:
            self.rows, self.top, self.cursor, self.anchor = rows, top, cursor, anchor
            self.states += 1

    def selection(self):
        a, b = sorted((self.cursor, self.anchor))
        return bytes(self.text[a:b])


class Builder:
    """A window like ParticleBuilder's: files, an editor, and what the person did in it."""

    def __init__(self, port, sid, title, lose, text, with_steps):
        self.s = Session(port, sid, title, lose)
        self.with_steps = with_steps
        self.events = []  # ("item", tab, kind, entry, item), ("key", id), ("click", elem), ("close", tab)
        self.layout = None
        self.layouts = 0
        self.checks = []
        self.breaks = set()
        self.editors = {EDITOR: Editor(self.s, EDITOR, 1, text)}
        if with_steps:
            self.editors[SCRATCH] = Editor(self.s, SCRATCH, 1, b"// Close this file with the x on its tab\n")
        self.s.handlers = {
            UI_EVT: self.on_ui,
            ITEM_EVT: self.on_item,
            LAYOUT_EVT: self.on_layout,
            CODE_EVT: self.to_editor("on_edit"),
            CODE_STATE: self.to_editor("on_state"),
        }

    def to_editor(self, name):
        def handle(body, flags):
            e = self.editors.get(struct.unpack_from("<H", body)[0])
            if e:
                getattr(e, name)(body, flags)
        return handle

    @property
    def ed(self):
        return self.editors[EDITOR]

    def open(self, layout=None):
        s = self.s
        s.closed = False
        s.send(OPEN, w16(1 | 2, 1200, 800) + text16(self.title()))
        tabs = [FILES, EDITOR] + ([STEPS, OUTPUT] if self.with_steps else []) + ([SCRATCH] if SCRATCH in self.editors else [])
        for t in tabs:
            closable = 4 if t in (EDITOR, SCRATCH) else 0
            s.send(TAB_SET, w16(t, closable, 0, 0) + text16(NAMES[t] if self.with_steps or t != EDITOR else "second.act"))
        if not self.with_steps:
            s.send(TAB_CLOSE, w16(1))  # the view that every new session has
        s.send(LAYOUT_SET, layout or self.first_layout())
        self.elems(FILES, [(1, LIST, "")])
        if self.with_steps:
            self.elems(OUTPUT, [(1, LOG, "ParticleBuilder's output")])
        for t, e in self.editors.items():
            self.elems(t, [(1, CODE, "")])
            e.load()
        rows = b"".join(
            w32(i + 1, 0, i) + w16(0, 0, 1) + text16(n) for i, n in enumerate(["kernel.act", "shell.act", "files.act", "tasks.act", "windows.act"])
        )
        s.send(LIST_ROWS, w16(FILES, 1, 1, 5) + rows)
        self.menu(FILES, 1, 1, [(1, "Open"), (2, "Rename")])
        self.menu(EDITOR, 1, 1, [(1, "Go to definition"), (2, "Find uses")])
        self.menu(EDITOR, 1, 2, [(1, "Add breakpoint")])
        s.send(KEYS_SET, w16(3, 0) + w16(1, 1, ord("S")) + w16(2, 1, ord("Z")) + w16(3, 1, ord("B")))
        self.ed.mark(1, sorted(self.breaks))

    def title(self):
        return self.s.title

    def first_layout(self):
        def stack(share, flags, tabs):
            return w16(3, share, len(tabs), tabs[0], flags, *tabs)
        middle = [EDITOR] + ([SCRATCH] if SCRATCH in self.editors else [])
        if not self.with_steps:
            return w16(1, 3) + w16(1, 1000, 2) + stack(200, 0, [FILES]) + stack(800, 3, middle)
        return (
            w16(1, 6) + w16(1, 1000, 3) + stack(300, 0, [STEPS]) + stack(130, 0, [FILES])
            + w16(2, 570, 2) + stack(720, 3, middle) + stack(280, 0, [OUTPUT])
        )

    def elems(self, tab, items, mode=2):
        body = w16(tab, mode, 0, len(items))
        for i, kind, text, *more in items:
            body += w16(i, kind, more[0] if more else 0, 2) + w32(0) + w16(0, 0) + text16(text)
        self.s.send(DISPLAY_SET, body)

    def set_text(self, tab, elem, text, flags=0):
        self.s.send(ELEM_UPDATE, w16(tab, elem, 5) + w32(0) + w16(0, 0, flags) + text16(text or " "))

    def menu(self, tab, elem, no, entries):
        self.s.send(MENU_SET, w16(tab, elem, no, len(entries)) + b"".join(w16(i, 0) + text16(t) for i, t in entries))

    def on_ui(self, body, _):
        tab, elem, kind = struct.unpack_from("<HHH", body)
        val = struct.unpack_from("<I", body, 6)[0]
        if kind == CLICK:
            self.events.append(("click", elem))
        elif kind == KEY:
            self.events.append(("key", val))
        elif kind == TAB_CLOSED:
            self.events.append(("close", tab))

    def on_item(self, body, _):
        tab, _, kind, entry, row = struct.unpack_from("<HHHHI", body)
        self.events.append(("item", tab, kind, entry, row))

    def on_layout(self, body, _):
        self.layout = body
        self.layouts += 1

    def tree(self):
        """The layout as (split, children) and lists of views."""
        v = struct.unpack("<%dH" % (len(self.layout) // 2), self.layout)
        pos = 2

        def node():
            nonlocal pos
            if v[pos] == 3:
                n = v[pos + 2]
                tabs = list(v[pos + 5 : pos + 5 + n])
                pos += 5 + n
                return tabs
            across, n = v[pos] == 1, v[pos + 2]
            pos += 3
            return ("across" if across else "down", [node() for _ in range(n)])

        return node()

    def check(self):
        """Asks ThinServer for its text's length and checksum."""
        def done(status, body):
            _, _, _, _, no, mine, size, crc = struct.unpack_from("<HHHHIIII", body)
            e = self.ed
            if (no, mine) == (e.server_no, e.client_no) and e.pending is None:
                self.checks.append((size, crc) == (len(e.text), zlib.crc32(bytes(e.text))))
            else:
                self.checks.append(None)
        self.s.send(CODE_CHECK, w16(EDITOR, 1), done)

    def tick(self, now):
        self.s.pump(now)
        for e in self.editors.values():
            e.paint()


def flat(tree):
    return tree if isinstance(tree, list) else [t for c in tree[1] for t in flat(c)]


SECOND = """// 19 of 19: Two programs
//
// A second program is open now. The row at the top has both names.
//
// 1. Click below these lines, and type zzz
// 2. Press CMD+S
//
// The test ends then. If something doesn't work, click
// 'ParticleBuilder test' at the top, and then 'It doesn't work'.


"""


class Failed(Exception):
    pass


class Test:
    TOTAL = 19

    def __init__(self, port, lose, server, only, report):
        text = open(os.path.join(REPO, "firmware", "particleman", "kernel", "kernel.act"), "rb").read()
        self.port, self.lose, self.server, self.only, self.report = port, lose, server, only, report
        self.main = Builder(port, 0x4001, "ParticleBuilder test", lose, text, True)
        self.second = None
        self.results = []
        self.started = time.time()

    # Running
    def tick(self):
        now = time.time()
        for b in (self.main, self.second):
            if b:
                b.tick(now)
        socks = [b.s.sock for b in (self.main, self.second) if b]
        select.select(socks, [], [], 0.01)
        if self.server and self.server.poll() is not None:
            raise Failed("ThinServer ended (exit %s)" % self.server.returncode)

    def until(self, test, seconds):
        end = time.time() + seconds
        while time.time() < end:
            self.tick()
            if test():
                return True
        return False

    def settle(self, seconds=60):
        """Until nothing is on its way, and both copies of the text are the same."""
        b = self.main
        if not self.until(lambda: not b.s.busy() and not any(e.dirty for e in b.editors.values()), seconds):
            raise Failed("ThinServer doesn't answer")

    def same(self, b=None):
        b = b or self.main
        end = time.time() + 30
        while time.time() < end:
            n = len(b.checks)
            b.check()
            self.until(lambda: len(b.checks) > n, 10)
            if len(b.checks) > n and b.checks[-1] is not None:
                return b.checks[-1]
            self.until(lambda: False, 0.3)
        return False

    # The Steps view
    def open(self):
        self.main.open()
        self.panel()

    def panel(self):
        items = [(1, LABEL, "Starting...", 8), (9, DIVIDER, "")]
        items += [(i, LABEL, " ") for i in range(2, 9)]
        items += [(10, DIVIDER, ""), (11, LABEL, " "), (12, BUTTON, "Yes", 2), (13, BUTTON, "It doesn't work", 0)]
        items += [(14, DIVIDER, ""), (15, LABEL, "Done so far:")] + [(16 + i, LABEL, " ") for i in range(6)]
        self.main.elems(STEPS, items, 2)

    def show(self, title, lines, yes=None, no="It doesn't work"):
        m = self.main
        m.set_text(STEPS, 1, title, 8)
        for i in range(7):
            m.set_text(STEPS, 2 + i, lines[i] if i < len(lines) else " ")
        m.set_text(STEPS, 11, " ")
        m.set_text(STEPS, 12, yes or "Yes", 0 if yes else 2)
        m.set_text(STEPS, 13, no, 0)
        for i, (n, name, ok, _) in enumerate(self.results[-6:]):
            m.set_text(STEPS, 16 + i, "%s  %d. %s" % ("OK" if ok else "FAILED", n, name))
        self.shown = None

    def note(self, text):
        if text != self.shown and not self.main.s.busy():
            self.shown = text
            self.main.set_text(STEPS, 11, text)

    def step(self, n, name, lines, test, yes=None, no="It doesn't work", setup=None):
        """One step: `test` gives True when it worked, or a text about what it saw."""
        if self.only and not self.only[0] <= n <= self.only[1]:
            return
        m = self.main
        if setup:
            setup()
        self.settle()
        self.show("%d of %d: %s" % (n, self.TOTAL, name), lines, yes, no)
        print("%2d. %-36s" % (n, name), end=" ", flush=True)
        m.events.clear()
        self.clear_typed()
        ok, why = None, ""
        while ok is None:
            self.tick()
            for e in list(m.events):
                if e == ("click", 12) and yes:
                    ok = True
                elif e == ("click", 13):
                    ok, why = False, "'%s' was clicked. %s" % (no, self.shown or "")
            if ok is None and test:
                got = test()
                if got is True:
                    ok = True
                elif got:
                    self.note(got)
        self.settle()
        if ok and not self.same():
            ok, why = False, "the two copies of kernel.act are not the same"
        if m.s.errors[m.s.errors_before :]:
            errors = m.s.errors[m.s.errors_before :]
            m.s.errors_before = len(m.s.errors)
            ok, why = False, (why + " " if why else "") + "ThinServer refused: " + "; ".join(errors[:3])
        print("OK" if ok else "FAILED: " + why, flush=True)
        self.results.append((n, name, ok, why))

    def clear_typed(self):
        for b in (self.main, self.second):
            if b:
                for e in b.editors.values():
                    e.typed.clear()

    @staticmethod
    def find_place(text):
        """A line to work on: short, with a long word, in code with several colours and short lines."""
        all_lines = text.split(b"\n")
        at = sum(len(x) + 1 for x in all_lines[:100])
        for n in range(100, len(all_lines) - 20):
            around = all_lines[n - 6 : n + 8]
            colours = {m.lastgroup for x in around for m in WORDS.finditer(x)}
            here = re.compile(rb"[^\n]*?\b([A-Za-z]{7,})\b[^\n]*[^\n ]").match(text, at)
            if here and here.end() == at + len(all_lines[n]) and len(all_lines[n]) < 40 and len(colours) >= 4 and max(map(len, around)) < 60:
                return here
            at += len(all_lines[n]) + 1
        raise Failed("no place in kernel.act to work on")

    # The steps
    def run(self):
        try:
            self.steps()
        except Failed as e:
            print("FAILED: %s" % e)
            self.results.append((0, "The test stopped", False, str(e)))
            self.write_report()
            raise
        return self.finish()

    def steps(self):
        m = self.main
        self.open()
        ed = m.ed
        self.settle(120)
        text = bytes(ed.text)
        starts = ed.starts()
        near = self.find_place(text)
        ed.view(near.start())
        far_line = 3000
        word, line = near.group(1).decode(), ed.line_of(near.start())

        def item(*want):
            return [e for e in m.events if e[0] == "item" and e[1 : 1 + len(want)] == want]

        def line_now():
            return ed.line_of(ed.cursor) + 1

        self.step(1, "How it looks", [
            "Make the window as large as you like. Then look:",
            "- kernel.act has colours and line numbers",
            "- line %d has a mark in its margin" % (line + 2),
            "- the text is sharp, and nothing lies over anything else",
            "- there are no red boxes with 'use of widget ID'",
        ], None, yes="Yes, all true", no="No", setup=lambda: ed.mark(1, [line + 1]))

        self.step(2, "Click in the text", [
            "Click behind the end of line %d in kernel.act." % (line + 1),
            "The cursor should be there, and blink.",
        ], lambda: ed.cursor == ed.anchor == near.end() or (ed.cursor and "The cursor is on line %d, not at the end of line %d" % (line_now(), line + 1)))

        def typed_hello():
            got = b"".join(t[2] for t in ed.typed)
            return got.endswith(b"hello") or (got and "Got: %s" % got.decode(errors="replace")[-40:])
        self.step(3, "Type", ["Type a space, and then: hello"], typed_hello)

        def undone():
            for e in list(m.events):
                if e == ("key", 2):
                    m.events.remove(e)
                    ed.undo()
            return bytes(ed.text) == text or "%d letters left to undo" % (len(ed.text) - len(text))
        self.step(4, "Undo", ["Press %s+Z until ' hello' is gone." % CMD], undone)

        self.step(5, "Double click", ["Double click the word %s on line %d." % (word, line + 1)],
                  lambda: ed.selection() == word.encode() or (ed.selection() and "Selected: %s" % ed.selection()[:40].decode(errors="replace")))

        self.step(6, "Drag to select", ["Hold the mouse button on line %d, and drag to line %d." % (line + 1, line + 4), "The text between should be selected."],
                  lambda: ed.selection().count(b"\n") == 3 or (ed.selection() and "Lines selected: %d" % (ed.selection().count(b"\n") + 1)))

        def cut_paste():
            cut = any(len(t[1]) > 0 and not t[2] for t in ed.typed)
            return (cut and bytes(ed.text) == text) or (cut and "It is cut. Now paste it.")
        self.step(7, "Cut and paste", ["The text is still selected. If not, double click a word.", "Press %s+X, and then %s+V." % (CMD, CMD)], cut_paste)

        def big():
            n = sum(len(t[2]) for t in ed.typed)
            return (n >= len(text) and not ed.in_group and bytes(ed.text) == text) or (n and "%d of %d KB pasted" % (n // 1024, len(text) // 1024))
        self.step(8, "Copy and paste the whole file", ["Click in kernel.act. Press %s+A, %s+C, and %s+V." % (CMD, CMD, CMD), "The text looks the same after it.", "It can take half a minute."], big)

        self.step(9, "A shortcut", ["Press %s+S." % CMD], lambda: ("key", 1) in m.events, setup=lambda: ed.view(near.end()))

        def margin():
            for e in item(EDITOR, MARGIN):
                m.events.remove(e)
                m.breaks ^= {e[4]}
                ed.mark(1, sorted(m.breaks))
            return m.breaks == {line + 2} or (m.breaks and "Breakpoints on: %s" % ", ".join(str(b + 1) for b in sorted(m.breaks)))
        def clear_marks():
            m.breaks = set()
            ed.mark(1, [])
        self.step(10, "The margin", ["Click the margin of line %d, left of its number." % (line + 3), "A breakpoint should appear there."], margin, setup=clear_marks)

        a, b = near.start(1), near.end(1)

        def go_to():
            got = [e for e in item(EDITOR, CHOSEN) if e[3] == 1]
            return any(a <= e[4] <= b for e in got) or (got and "The menu was for line %d, not for %s" % (ed.line_of(got[-1][4]) + 1, word))
        self.step(11, "The editor's menu", ["Right click the word %s on line %d." % (word, line + 1), "Choose 'Go to definition'."], go_to)

        def jump():
            at = starts[far_line - 1]
            ed.mark(5, [far_line - 1])
            ed.view(at)
        self.step(12, "Go to a line far down", ["The editor should now show line %d, in yellow. Can you see it?" % far_line], None, yes="Yes", no="No", setup=jump)

        self.step(13, "The list and its keys", ["In Files, click kernel.act.", "Press the down arrow three times, and then Enter."],
                  lambda: any(e[4] == 4 for e in item(FILES, OPENED)) or (item(FILES, SELECTED) and "Row %d is selected" % item(FILES, SELECTED)[-1][4]))

        self.step(14, "The list's menu", ["Right click shell.act in Files, and choose 'Open'."],
                  lambda: any(e[3:] == (1, 2) for e in item(FILES, CHOSEN)))

        def closed():
            if ("close", SCRATCH) in m.events:
                m.s.send(TAB_CLOSE, w16(SCRATCH))
                m.editors.pop(SCRATCH, None)
                return True
        self.step(15, "Close a view", ["Click the tab of scratch.act, and then the x on it."], closed)

        def beside():
            if m.layout is None:
                return False
            def find(t):
                if isinstance(t, list):
                    return False
                kids = t[1]
                here = t[0] == "across" and any(kids[i] == [OUTPUT] and EDITOR in flat(kids[i - 1]) for i in range(1, len(kids)))
                return here or any(find(k) for k in kids)
            return find(m.tree()) or "The layout is now: %s" % words(m.tree())
        self.step(16, "Drag a view", ["Drag the tab Output over the editor. Five boxes appear. Drop it on the box at the right.", "Output should then be to the right of kernel.act."], beside, setup=lambda: setattr(m, "layout", None))

        def left_edge():
            if m.layout is None:
                return False
            t = m.tree()
            return (not isinstance(t, list) and t[0] == "across" and t[1][0] == [OUTPUT]) or "The layout is now: %s" % words(t)
        self.step(17, "Move a view with the menu", ["Right click the tab Output.", "Choose 'Move to', and then 'Left Edge'.", "It should take the whole left side of the window."], left_edge, setup=lambda: setattr(m, "layout", None))

        def restart():
            if m.layout is None:
                return
            m.s.send(CLOSE, b"")
            self.until(lambda: not m.s.busy(), 10)
            self.until(lambda: False, 1.5)
            for e in m.editors.values():
                e.gen += 1
                e.server_no = e.client_no = 0
                e.pending, e.groups, e.in_group = None, [], False
            m.s.seen.clear()
            m.open(m.layout)
            self.panel()
            ed.view(near.end())
            self.settle(120)
        self.step(18, "The layout after a restart", ["The program closed, and opened again.", "Is the window as before, with Output along the whole left side?"], None, yes="Yes", no="No", setup=restart)

        def two():
            self.second = Builder(self.port, 0x4002, "Second ParticleBuilder", self.lose, SECOND.replace("CMD", CMD).encode(), False)
            self.second.open()
            self.until(lambda: not self.second.s.busy(), 30)
            self.first_text = bytes(ed.text)

        def second_only():
            for e in list(m.events):
                if e[0] == "key":
                    return "The shortcut went to the first program"
            if bytes(ed.text) != self.first_text:
                return "The letters went into the first program's file as well"
            s = self.second
            typed = any(b"z" in t[2] for t in s.ed.typed) and b"zzz" in bytes(s.ed.text).replace(b"type zzz", b"")
            return (typed and ("key", 1) in s.events) or (typed and "zzz arrived. Now press %s+S." % CMD)
        self.step(19, "Two programs", ["There is a new row at the top, with two names.", "Click 'Second ParticleBuilder'.", "Click in its file, type zzz, and press %s+S." % CMD, "That should end this step."], second_only, setup=two)

    def write_report(self):
        bad = [r for r in self.results if not r[2]]
        m = self.main
        out = [
            "ParticleBuilder's window test: %s" % ("PASS" if not bad else "FAIL"),
            "",
            "Date:        %s" % time.strftime("%Y-%m-%d %H:%M"),
            "Computer:    %s" % platform.platform(),
            "ThinServer:  %s" % self.version,
            "Datagrams:   %d%% lost on purpose, in each direction" % round(self.lose * 100),
            "Edits:       %d from the window, %d from the client, %d refused and sent again" % (m.ed.user_edits, m.ed.own_edits, m.ed.conflicts),
            "Took:        %d minutes" % round((time.time() - self.started) / 60),
            "",
        ]
        out += ["%-6s %2d. %s%s" % ("OK" if ok else "FAILED", n, name, "" if ok else "\n           " + why) for n, name, ok, why in self.results]
        os.makedirs(os.path.dirname(self.report), exist_ok=True)
        with open(self.report, "w") as f:
            f.write("\n".join(out) + "\n")
        print("\n%s: %d of %d steps worked. The report is in %s" % ("PASS" if not bad else "FAIL", len(self.results) - len(bad), len(self.results), self.report))

    def finish(self):
        bad = [r for r in self.results if not r[2]]
        self.write_report()
        if self.second:
            self.second.s.send(CLOSE, b"")
            self.until(lambda: not self.second.s.busy(), 5)
            self.second = None
        self.show("All done: %s" % ("PASS" if not bad else "FAIL"), ["%d of %d steps worked." % (len(self.results) - len(bad), len(self.results)), "The report is written. This window closes in 20 seconds."], no="Close")
        self.settle()
        self.main.events.clear()
        self.until(lambda: ("click", 13) in self.main.events, 20)
        self.main.s.send(CLOSE, b"")
        self.until(lambda: not self.main.s.busy(), 2)
        return not bad


def words(tree):
    if isinstance(tree, list):
        return "[%s]" % ", ".join(NAMES.get(t, str(t)) for t in tree)
    return "(%s)" % (" | " if tree[0] == "across" else " / ").join(words(c) for c in tree[1])


def main():
    p = argparse.ArgumentParser(usage=__doc__)
    p.add_argument("--thinserver", default=os.path.join(os.path.dirname(REPO), "ThinServer"))
    p.add_argument("--thinsrv")
    p.add_argument("--report", default=os.path.join(REPO, "build", "particlebuilder_window_report.txt"))
    p.add_argument("--lose", type=float, default=10)
    p.add_argument("--steps")
    a = p.parse_args()
    only = None
    if a.steps:
        first, _, last = a.steps.partition("-")
        only = (int(first), int(last or first))
    if not a.thinsrv and not os.path.isfile(os.path.join(a.thinserver, "Cargo.toml")):
        sys.exit("ThinServer isn't in %s: give its place with --thinserver" % a.thinserver)

    probe = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    probe.bind(("127.0.0.1", 0))
    port = probe.getsockname()[1]
    probe.close()
    with tempfile.TemporaryDirectory() as tmp:
        config = os.path.join(tmp, "thinsrv.toml")
        os.mkdir(os.path.join(tmp, "root"))
        root = os.path.join(tmp, "root").replace("\\", "/")
        with open(config, "w") as f:
            f.write('bind_addr = "127.0.0.1:%d"\nenforce_allowlist = true\ndefault_root_dir = "%s"\n[[clients]]\nip = "127.0.0.1"\nroot_dir = "%s"\n' % (port, root, root))
        version = a.thinsrv or a.thinserver
        if a.thinsrv:
            program = os.path.abspath(a.thinsrv)
        else:
            print("Building ThinServer...", flush=True)
            if subprocess.call(["cargo", "build", "--quiet"], cwd=a.thinserver):
                sys.exit("ThinServer doesn't build")
            target = os.environ.get("CARGO_TARGET_DIR", os.path.join(a.thinserver, "target"))
            program = os.path.join(target, "debug", "thinsrv" + (".exe" if os.name == "nt" else ""))
            try:
                version = subprocess.check_output(["git", "log", "-1", "--format=%h %s"], cwd=a.thinserver, text=True).strip()
            except (OSError, subprocess.CalledProcessError):
                pass
        log = open(os.path.join(tmp, "log"), "w+")
        server = subprocess.Popen([program, "--config", config], stdout=log, stderr=log)
        ok = False
        try:
            # Until it answers: a HELLO, which any session can send
            s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            s.settimeout(0.3)
            for _ in range(100):
                try:
                    s.sendto(struct.pack("<BBHHHHH", 1, 1, 0, 0, 1, 0, 0), ("127.0.0.1", port))
                    s.recvfrom(2048)
                    break
                except OSError:
                    if server.poll() is not None:
                        break
                    time.sleep(0.1)
            else:
                raise Failed("ThinServer doesn't answer")
            print("ThinServer's window is open. Follow the Steps view in it.\n", flush=True)
            t = Test(port, a.lose / 100, server, only, os.path.abspath(a.report))
            t.version = version
            ok = t.run()
        except Failed as e:
            log.seek(0)
            print("\nFAIL: %s\n%s" % (e, log.read()[-3000:]))
        except KeyboardInterrupt:
            print("\nStopped.")
        finally:
            if server.poll() is None:
                server.terminate()
                try:
                    server.wait(5)
                except subprocess.TimeoutExpired:
                    server.kill()
            log.close()
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
