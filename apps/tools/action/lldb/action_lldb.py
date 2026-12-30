"""Shows an Action program's values in LLDB as Action writes them.

    ./llbuild --debug main.act                 # loads this file itself
    (lldb) command script import <this file>   # or by hand, or in ~/.lldbinit

What the compiler's debug information says is shown by LLDB itself: names,
numbers, enums, records and fixed arrays. This file adds:

  * arrays on the heap (u32 a[]) and open array parameters: their length and
    their elements
  * strings: the text, without its address
  * an Err: its kind and fields, or "none"
  * a value of an interface: its own type and fields
  * a List, a Map and a Set of lib/std/collections: how many there are, and
    each of them
  * a failed run-time check: the program stops where the check is, before it
    exits, with its message on the console

llvm_debug.dart says how the debug information marks these.
"""

import lldb

CATEGORY = "action"
HEADER = 8  # bytes before a heap array's elements; its length is the first u32
FAILED = "act.failed"  # where a failed run-time check goes, to exit
SHOWN = 8  # elements in an array's summary
SHOWN_BYTES = 32
MAX_CHILDREN = 1 << 20  # more than this is not a length: a value not given yet


def _pointer(value):
    return value.GetValueAsUnsigned(0)


def _read_u32(value, address):
    error = lldb.SBError()
    n = value.GetProcess().ReadUnsignedFromMemory(address, 4, error)
    return n if error.Success() else None


def _elements(value):
    """The pointer to the first element of array VALUE: VALUE itself, or for
    an open array of more dimensions, what is in it."""
    return value if value.GetType().IsPointerType() else value.GetChildMemberWithName("__elements")


def _is_open(value):
    """Whether VALUE is an open array parameter (`u32 a[]`, `u32 m[][]`)."""
    t = value.GetType()
    return not t.IsPointerType() or t.GetTypedefedType().GetName() == "open array"


def _lengths(value):
    """VALUE's length in each dimension, or None when it can't be known."""
    rank = value.GetType().GetName().count("[]")
    if not _is_open(value):
        n = _read_u32(value, _pointer(value) - HEADER)
        return None if n is None else [n]
    frame = value.GetFrame()
    out = []
    for k in range(rank):
        n = frame.FindVariable(f"{value.GetName()}.len{k or ''}") if frame.IsValid() else None
        if n is None or not n.IsValid():
            return None
        out.append(n.GetValueAsUnsigned(0))
    return out


class ArrayElements:
    """The elements of a `T[]`."""

    def __init__(self, value, _):
        self.value = value
        self.update()

    def update(self):
        self.lengths = []
        self.type = None
        raw = self.value.GetNonSyntheticValue()
        base = _pointer(_elements(raw))
        lengths = _lengths(raw) if base else None
        if lengths and max(lengths) <= MAX_CHILDREN:
            self.lengths = lengths
            pointer = _elements(raw).GetType()
            while pointer.IsTypedefType():
                pointer = pointer.GetTypedefedType()
            element = pointer.GetPointeeType()
            # A row of an array of two or three dimensions is a fixed array
            for n in reversed(lengths[1:]):
                element = element.GetArrayType(n)
            self.type = element
            self.base = base
        return False

    def num_children(self, limit=None):
        return self.lengths[0] if self.lengths else 0

    def has_children(self):
        return bool(self.lengths and self.lengths[0])

    def get_child_index(self, name):
        try:
            return int(name.strip("[]"))
        except ValueError:
            return -1

    def get_child_at_index(self, i):
        if not 0 <= i < self.num_children():
            return None
        return self.value.CreateValueFromAddress(f"[{i}]", self.base + i * self.type.GetByteSize(), self.type)


def array_summary(value, _):
    raw = value.GetNonSyntheticValue()
    if not _pointer(_elements(raw)):
        return "empty"
    lengths = _lengths(raw)
    if lengths is None or max(lengths) > MAX_CHILDREN:
        return "length unknown"
    text = "length " + " x ".join(str(n) for n in lengths)
    # The first elements too: LLDB shows no elements of a reference by itself
    n = lengths[0]
    elements = ArrayElements(raw, None)
    shown = [_short(elements.get_child_at_index(i)) for i in range(min(n, SHOWN))]
    if not shown or shown[0] == "{...}":
        return text
    return f"{text}: {', '.join(shown)}{', ...' if n > SHOWN else ''}"


def bytes_summary(value, _):
    """A fixed array of u8 or s8: numbers. LLDB shows it as text."""
    raw = value.GetNonSyntheticValue()
    n = raw.GetNumChildren()
    signed = raw.GetType().GetName().startswith("s")
    each = [raw.GetChildAtIndex(i) for i in range(min(n, SHOWN_BYTES))]
    shown = ", ".join(str(e.GetValueAsSigned(0) if signed else e.GetValueAsUnsigned(0)) for e in each)
    return f"{shown}{', ...' if n > SHOWN_BYTES else ''}"


def string_summary(value, _):
    """The text up to its terminator, in quotes."""
    address = _pointer(value)
    if not address:
        return "empty"
    error = lldb.SBError()
    data = b""
    while len(data) < 1024:
        # In small parts: the text may end just before memory that isn't there
        part = value.GetProcess().ReadMemory(address + len(data), 16 - (address + len(data)) % 16, error)
        if not error.Success():
            return f"no string at {address:#x}"
        end = part.find(b"\0")
        data += part if end < 0 else part[:end]
        if end >= 0:
            return _quoted(data)
    return _quoted(data) + "..."


def _quoted(data):
    names = {9: "\\t", 10: "\\n", 13: "\\r", 34: '\\"', 92: "\\\\"}
    return '"' + "".join(names.get(b) or (chr(b) if 32 <= b < 127 else f"\\x{b:02x}") for b in data) + '"'


def _error(value):
    """The kind of the error that Err VALUE holds, as a value of the kind's
    type; None for no error, or when the kind isn't known."""
    raw = value.GetNonSyntheticValue()
    kind = raw.GetChildMemberWithName("__kind").GetValueAsUnsigned(0)
    if not kind:
        return None
    # The kind is a function whose result, in the debug information, is a
    # pointer to a value of the kind's type
    function = value.GetTarget().ResolveLoadAddress(kind).GetFunction()
    of = function.GetType().GetFunctionReturnType().GetPointeeType() if function.IsValid() else None
    if of is None or not of.IsValid():
        return None
    address = raw.GetLoadAddress()
    if address == lldb.LLDB_INVALID_ADDRESS:
        return None
    return value.CreateValueFromAddress("error", address, of)


def _fields(record):
    each = [record.GetChildAtIndex(i) for i in range(record.GetNumChildren())]
    return [f for f in each if not f.GetName().startswith("__")]


def _table(value):
    """The table that says what type VALUE, a reference to an interface, has:
    a variable's is in `name.table`, any other is in the word after it."""
    address = value.GetLoadAddress()
    frame, name = value.GetFrame(), f"{value.GetName()}.table"
    for find in (frame.FindVariable if frame.IsValid() else None, value.GetTarget().FindFirstGlobalVariable):
        if find and (own := find(value.GetName())).IsValid() and own.GetLoadAddress() == address:
            return find(name).GetValueAsUnsigned(0)
    error = lldb.SBError()
    size = value.GetType().GetByteSize()
    word = value.GetProcess().ReadPointerFromMemory(address + size, error)
    return word if error.Success() else 0


def _fitted(value):
    """What VALUE, a reference to an interface, refers to, as a value of its
    own type; None when it is empty, or its type isn't known."""
    raw = value.GetNonSyntheticValue()
    if not raw.GetType().IsPointerType():
        raw = raw.GetChildMemberWithName("value").GetNonSyntheticValue()  # `ref Shape`, an element
    if not _pointer(raw):
        return None
    target = value.GetTarget()
    # The symbol of the table is `act.itab~Square~Shape`
    name = (target.ResolveLoadAddress(_table(raw)).GetSymbol().GetName() or "").split("~")
    if len(name) != 3 or name[0] != "act.itab":
        return None
    of = target.FindFirstType(name[1].replace("..", "."))
    return raw.CreateValueFromAddress("value", _pointer(raw), of) if of.IsValid() else None


def interface_summary(value, _):
    raw = value.GetNonSyntheticValue()
    if not _pointer(raw if raw.GetType().IsPointerType() else raw.GetChildMemberWithName("value")):
        return "empty"
    of = _fitted(value)
    if of is None:
        return "a value of a type that is not known here"
    # In it, only the type of a value of an interface: they can go round
    def shown(f):
        inner = _fitted(f) if f.GetType().GetName().startswith("interface ") else None
        return f"{inner.GetType().GetName()}(...)" if inner is not None else _short(f)
    fields = ", ".join(f"{f.GetName()}: {shown(f)}" for f in _fields(of))
    return f"{of.GetType().GetName()}({fields})"


def _short(value):
    if value.GetType().IsPointerType() and not _pointer(value):
        return "empty"
    return value.GetSummary() or value.GetValue() or "{...}"


def err_summary(value, _):
    if not value.GetNonSyntheticValue().GetChildMemberWithName("__kind").GetValueAsUnsigned(0):
        return "none"
    error = _error(value)
    if error is None:
        return "an error of a kind that is not known here"
    fields = ", ".join(f"{f.GetName()}: {_short(f)}" for f in _fields(error))
    return f"{error.GetType().GetName()}({fields})"


class ErrFields:
    """The fields of the error in an Err."""

    def __init__(self, value, _):
        self.value = value
        self.update()

    def update(self):
        error = _error(self.value)
        self.fields = _fields(error) if error is not None else []
        return False

    def num_children(self, limit=None):
        return len(self.fields)

    def has_children(self):
        return bool(self.fields)

    def get_child_index(self, name):
        for i, f in enumerate(self.fields):
            if f.GetName() == name:
                return i
        return -1

    def get_child_at_index(self, i):
        return self.fields[i] if 0 <= i < len(self.fields) else None


class InterfaceFields(ErrFields):
    """The fields of what a reference to an interface refers to. They are looked
    for when they are asked for: _table makes such a value too."""

    def update(self):
        self.found = None
        return False

    @property
    def fields(self):
        if self.found is None:
            of = _fitted(self.value)
            self.found = _fields(of) if of is not None else []
        return self.found


# The fields of the types made from the generic types of lib/std/collections.
# The debug information has only the name that the program gives such a type.
COLLECTIONS = {("items", "count"): "List", ("keys", "values", "slots", "count"): "Map", ("items", "slots", "count"): "Set"}


def is_collection(of, _dict):
    if of.IsPointerType() or not of.IsAggregateType():
        return False
    if not 2 <= of.GetNumberOfFields() <= 4:
        return False
    return tuple(of.GetFieldAtIndex(i).GetName() for i in range(of.GetNumberOfFields())) in COLLECTIONS


class CollectionItems:
    """The items of a List or a Set, and the values of a Map by their keys."""

    def __init__(self, value, _):
        self.value = value
        self.update()

    def update(self):
        self.found = None
        return False

    @property
    def entries(self):
        if self.found is None:
            self.found = self._entries()
        return self.found

    def _entries(self):
        raw = self.value.GetNonSyntheticValue()

        def array(of, name):
            return ArrayElements(of.GetChildMemberWithName(name).GetNonSyntheticValue(), None)

        count = raw.GetChildMemberWithName("count").GetValueAsUnsigned(0)
        slots = raw.GetChildMemberWithName("slots").GetNonSyntheticValue()
        keys = array(raw, "keys") if raw.GetChildMemberWithName("keys").IsValid() else None
        items = array(raw, "values" if keys else "items")
        places = range(min(count, items.num_children()))
        if slots.IsValid():
            dead = array(slots, "dead")
            used = min(slots.GetChildMemberWithName("used").GetValueAsUnsigned(0), dead.num_children())
            places = [i for i in range(used) if not dead.get_child_at_index(i).GetValueAsUnsigned(0)]
        out = []
        for i in places:
            item = items.get_child_at_index(i)
            name = f"[{_short(keys.get_child_at_index(i))}]" if keys else f"[{len(out)}]"
            out.append(item.Clone(name))
        return out

    def num_children(self, limit=None):
        return len(self.entries)

    def has_children(self):
        return bool(self.entries)

    def get_child_index(self, name):
        for i, e in enumerate(self.entries):
            if e.GetName().strip("[]") == name.strip("[]"):
                return i
        return -1

    def get_child_at_index(self, i):
        return self.entries[i] if 0 <= i < len(self.entries) else None


def collection_summary(value, _):
    raw = value.GetNonSyntheticValue()
    entries = CollectionItems(raw, None).entries
    keyed = raw.GetChildMemberWithName("keys").IsValid()
    shown = [f"{e.GetName()[1:-1]}: {_short(e)}" if keyed else _short(e) for e in entries[:SHOWN]]
    more = ", ..." if len(entries) > SHOWN else ""
    return f"count {len(entries)}{': ' if shown else ''}{', '.join(shown)}{more}"


class CheckFailed:
    """At @act.failed: shows the line whose check failed. The message is
    printed already; `continue` lets the program exit, with status 15.

    A stop hook, and not the breakpoint's own callback: since LLDB 22 the
    frame that a callback selects is forgotten."""

    def __init__(self, target, _args, _dict):
        pass

    def handle_stop(self, context, _stream):
        thread = context.GetThread()
        if thread.GetFrameAtIndex(0).GetFunctionName() == FAILED:
            for f in thread:
                if f.GetLineEntry().IsValid() and not (f.GetFunctionName() or "").startswith("act.fail"):
                    thread.SetSelectedFrame(f.GetFrameID())
                    break
        return True


def __lldb_init_module(debugger, _):
    here = __name__
    for command in (
        # Small numbers as numbers, not as characters
        f"type format add --category {CATEGORY} --format unsigned u8",
        f"type format add --category {CATEGORY} --format decimal s8",
        f"type summary add --category {CATEGORY} --no-value --skip-pointers --python-function {here}.string_summary string",
        f"type summary add --category {CATEGORY} --expand --no-value --python-function {here}.array_summary -x '^.+\\[\\]$'",
        f"type synthetic add --category {CATEGORY} --python-class {here}.ArrayElements -x '^.+\\[\\]$'",
        f"type summary add --category {CATEGORY} --python-function {here}.bytes_summary -x '^([us]8|(un)?signed char)\\[[0-9]+\\]$'",
        f"type summary add --category {CATEGORY} --python-function {here}.err_summary Err",
        f"type synthetic add --category {CATEGORY} --python-class {here}.ErrFields Err",
        f"type summary add --category {CATEGORY} --no-value --python-function {here}.interface_summary -x '^interface .+ \\*$' -x '^ref [^\\[]+$'",
        f"type synthetic add --category {CATEGORY} --python-class {here}.InterfaceFields -x '^interface .+ \\*$' -x '^ref [^\\[]+$'",
        f"type summary add --category {CATEGORY} --expand --python-function {here}.collection_summary --recognizer-function {here}.is_collection",
        f"type synthetic add --category {CATEGORY} --python-class {here}.CollectionItems --recognizer-function {here}.is_collection",
        f"type category enable {CATEGORY}",
    ):
        debugger.HandleCommand(command)
    # Both hold for the selected program, or without one yet (~/.lldbinit) for
    # the ones that come
    target = debugger.GetSelectedTarget()
    if not target.IsValid():
        target = debugger.GetDummyTarget()
    target.BreakpointCreateByName(FAILED)
    quiet = lldb.SBCommandReturnObject()
    debugger.GetCommandInterpreter().HandleCommand(f"target stop-hook add -P {here}.CheckFailed", quiet)
