# Road to Action Tools

The Particle tools are written in Dart: `pasm`, `pasm_lint`, `psim`, `action` and the two language servers, with `pbuild` as a bash script. This road ports them to Action, for two reasons:

1. **To run them on ParticleMan.** A ParticleMan system that can assemble, lint, simulate and compile its own programs needs no host computer for development.
2. **To prove Action.** A compiler, an assembler and a simulator are real programs, much larger than anything written in Action so far. Porting them will show what the language and its libraries are missing, and fixing those gaps is the point as much as the port is.

The same Action source builds for two platforms, chosen by build directives ([2.11 in the language guide](action-language-guide.md#211-code-for-both-targets)):

* **POSIX** (macOS and Linux), through the LLVM compiler and the C library;
* **ParticleMan**, through the Particle compiler and the `particleman` package.

This is the ParticleMan line of work ([working_rules.md](working_rules.md), "Two lines of work"), under its rules. Its questions are numbered `AT-`, from **AT-709**; the next free one is AT-794. AT-777 to AT-779 are in [road_to_build.md](Roadmaps/road_to_build.md), the plan for `action.json` builds. (Until 24 December 2026 they were PM-709 to PM-723, numbers the ParticleMan line used too. Commits from before then say `PM-`.)

**Status.** Agreed: AT-709 to AT-793 are answered (section [11](#11-decisions-and-open-questions)). Phases 1 (27 December 2026), 2 and 2b (28 December 2026), 3 and 4 (29 December 2026), 5, 6 and 6b (30 December 2026), 7 and 7b (31 December 2026), 8 and 9 (1 January 2027) are done. Phase 10, the `action` compiler in Action, is next. The steps are in [ROADMAP.md](ROADMAP.md).

---

## 1. Summary

* **Language first.** Action gains `++` and `--`, an `Err` type, enums that name a type, generics ([road_to_generics.md](Archived/road_to_generics.md), plus generic types), `defer`, and global strings with starting values. The port also needs a few things not on the original list: a way to write a syntax tree (variants), 64-bit integers on Particle, and package `init` functions (section [4.7](#47-what-else-the-port-needs)).
* **Libraries next.** A standard library in `lib/std`: `os` and `io` for the platform, then `strings`, `fmt`, `collections`, `regex`, `json`, `sha256`, `path`, `flag` and `testing`. Only `os` differs between the platforms: one file for POSIX, one for ParticleMan.
* **Then the tools, smallest first:** `pasm_lint`, `pasm`, `psim`, `pbuild` and `action build` together, the compiler, and last the language servers (optional).
* **Every port is checked against the Dart tool.** The two must give the same output, byte for byte, on everything in the repository. The Dart tool stays the reference until the Action one passes, and then the compiler builds itself.
* **One command.** `action` gains subcommands, as `go` and `dart` have: `action build`, `action test`, `action fetch` and so on. The options of today (`--fetch`, `--vendor`, `--verify`) keep working.
* **ParticleMan's weak spots** come out of mapping `os` onto it: no file times, no truncation, no standard error and few handles (section [6](#6-weak-areas-in-the-particleman-api)).

---

## 2. What there is today

| Tool | Language | Lines (without tests) | Test lines | What it leans on |
|---|---|---|---|---|
| `pasm` | Dart | 2,145 | 0 | `RegExp` (27 uses), maps, files |
| `pasm_lint` | Dart | 1,304 | 343 | `RegExp` (24), sets (28), files |
| `psim` | Dart | 3,631 | 0 | bytes, maps, UDP sockets, raw console (`stty`), JSON, 64-bit products (`BigInt`), `async` |
| `action` | Dart | 22,808 | 4,016 | maps (158) and sets (72), `BigInt` (70), floats (22), `RegExp` (31), files and directories, SHA-256, `git` |
| `action_lsp` | Dart | 3,408 | 1,071 | JSON-RPC over standard input and output, `RegExp` (42), maps, `async` |
| `pasm_lsp` | Dart | 1,584 | 0 | JSON-RPC, `RegExp` (13) |
| `pbuild` | bash | 406 | | runs the tools in turn |
| `llbuild` | bash | 199 | | runs `action_llvm` and `clang` |

`pmon` (the serial monitor) stays a host tool in Dart: it talks to a board from a computer, so it has no reason to run on ParticleMan.

Three facts set the limits:

* **Memory.** A ParticleMan worker in block RAM has 64 KiB; on the Pano G2's DDR2 it has 8 MB (since 18 December 2026; [boards.md](ParticleMan/boards.md)). `pasm_lint` and `pasm` may fit in 64 KiB; the compiler will not. In psim, a worker's memory is set per core in the cluster file, so the port can also be tested there.
* **Speed of the code.** The Particle compiler loads and stores every variable around every operation (Archived/road_to_particleman.md, section 15). A compiler compiled by it will be slow on Particle. The optimising pass (PM-706) is its own road; this one does not wait for it, but it will show how much it matters.
* **Floats on Particle:** `f32` since 30 December 2026 (AT 6.2b), no `f64`. The compiler's constant folding is exact (`BigInt` in Dart), and its LLVM back end folds `f64` constants. psim multiplies 32 by 32 into 64 bits; `u64` and `s64` are there since 29 December 2026 (AT 3.5). See section [4.7](#47-what-else-the-port-needs).

---

## 3. The approach

**A port, not a rewrite, and not a translation.** Each tool keeps its behaviour, its options and its messages, so it can be checked against the Dart one. Inside, it is written as idiomatic Action: where Dart throws, Action returns an `Err`; where Dart uses a regular expression, Action uses functions written by hand where speed counts (AT-782), and the `regex` package (AT-721) elsewhere.

**Checked against the Dart tool.** For each tool there is a corpus and a comparison:

| Tool | Corpus | Must match |
|---|---|---|
| `pasm_lint` | every `.asm` file in the repository, and the compiler's output for `apps/` and `firmware/` | every message, in order |
| `pasm` | the same | every `.bin`, `.hex` and listing, byte for byte |
| `psim` | the compiler tests, `apps/bench`, the ParticleMan tests | exit status, console output, `--core-stats` counts |
| `action` | `apps/act` and `apps/act/test` (250 programs), `apps/bench`, `apps/particleman`, `firmware/particleman` | every `.asm` (and later `.ll`), byte for byte, and every error message |
| `pbuild` | the make targets that use it | the files it writes, and its exit status |

A make target for each, `make test-port-<tool>`, runs both and compares.

**Bootstrapping the compiler.** When the Action compiler matches the Dart one:

1. The Dart compiler builds the Action compiler: one image for Particle (stage 1a) and, through `action_llvm` and `clang`, a host program (stage 1b).
2. Stage 1b compiles the Action compiler's own source. Its assembly must equal what the Dart compiler made, byte for byte.
3. From then on, the Action compiler can build itself, and the Dart one is kept only until the LLVM back end is ported too (phase 11).

**One source, two platforms.** Only the `os` package (section [5.2](#52-os-and-io)) has files for each platform. Everything else, the tools included, is the same source.

**A new build OS, `particleman`.** Today a build for Particle has the OS `none`, whether it is a bare program or a ParticleMan one. This road adds `particleman` as a build OS: `pbuild --type program`, `module`, `library` and `driver` build for `particle` with `particleman`, and a plain Particle build keeps `none`. So a file can say:

```c
//act:build particle && particleman
```

and the target constant `COMPILER_OS_PARTICLEMAN` is 1 there. A build without `--type` is unchanged, so the speed line's output stays byte for byte the same (working rule 2).

---

## 4. Changes to Action

Each change is in both compilers (Particle and LLVM), in the language server, in the language guide, and in `make compiler-tests` and `make llvm-tests`. None changes the code made for a program that does not use it, so `apps/bench`'s assembly stays byte for byte the same.

### 4.1 `++` and `--`

**Built** (26 December 2026; step AT 1.1 in [ROADMAP.md](ROADMAP.md)).

**Today:** `x += 1;`.

**Decided** (AT-710): `x++;` and `x--;` as **statements**, as in Go, not expressions. They work on anything `+=` works on: a variable, a field, an element, a `fast` global, a variable bound with `@`. They wrap as `+= 1` does. On a `bool`, a reference or a function value they are errors.

As statements, they cannot appear inside an expression, so `a[i++] = i;` and its questions about order can't be written. Action's `for` already counts by itself, so C's `for (;; i++)` is not missed. Prefix forms (`++x`) are not added: as statements they would mean the same thing.

### 4.2 The `Err` type

**Built** (AT 2.3, 28 December 2026), but for the kinds of `os`: the guide's [3.17](action-language-guide.md#317-errors). What is not as it was planned below:

* **A returned error is not four slots of the result.** The caller passes the address of the place for it, as a parameter more. That is shorter and faster: a function that succeeds writes one word, and the caller tests one word. So an `Err` doesn't need results past the fourth (4.8).
* `e.kind` is only compared (`==`, `!=`) for now: the `switch` comes with the type switch (4.7).
* There is no `e.code()`: a program that sends an error to another core sends a field or a number of its own.
* The fields can't be changed (AT-745), not even in the copy that `as` gives.
* `defer f.close();` may drop an error.
* What came with an error needs no `exists()` once the error is tested (AT-746, built in AT 2.5). A dynamic library's functions are not seen, so this doesn't hold for them yet: to look at when `os` is built (phases 5 and 6).


**Today:** errors are numbers. The `particleman` package returns `(value, error)` as `(u32, u32)`, with error codes from the ABI (`PmErrNoMemory`, `DeviceErrNotFound`, ...). Nothing says that the second number is an error, nothing names it, and nothing ties a POSIX `errno` to a ParticleMan code.

**Decided** (AT-711): a built-in type `Err`, returned as the last value of a function, as Go does:

```c
(u32, Err) parseNumber(string s) {
    if (s.len == 0) {
        return (0, ParseErr.make());
    }
    ...
    return (n, Err.none);
}

void main() {
    (u32 n, Err e) = parseNumber("12x");
    if (e.failed()) {
        string why[80];
        e.message(why);
        io.err.put(why);
        trap(1);
    }
}
```

**Kinds, built by composition.** An error has a **kind**, declared with `error`: a record, like a `type`, that builds on other kinds by **embedding** them, as a type embeds another today:

```c
error IoErr {
    u32 detail;
    const string TEXT = "input or output failed";
};
error NotFound { IoErr; const string TEXT = "not found"; };     // has an IoErr, so is one
error SyntaxErr { u32 line; const string TEXT = "syntax error"; };
error ParseErr {
    SyntaxErr;                  // embedded: ParseErr has a line, and is a SyntaxErr
    u16 col;
    u16 file;
    const string TEXT = "cannot parse";
};
error Timeout;                  // a kind with no fields
```

* `e.failed()` is true for any error, `e.ok()` for none. `Err.none` is no error, and an `Err` that is never given a value is none.
* `e.is(K)` is true when `e`'s kind is `K` or embeds `K`, at any depth: the rule that promotes an embedded type's fields. A kind may embed more than one kind (`error BadPath { NotFound; ParseErr; }`), and is then each of them. `e.kind` is its exact kind, the same pseudomember an interface value has (4.7): `switch (e.kind) { case ParseErr p: ... }` and `e.kind == Timeout`. A `case` on `.kind` matches the exact kind only; a family is tested with `e.is(...)`.
* `ParseErr.make(line: 12, col: 4, file: f)` gives an error of that kind, its fields named as `create` names them; fields not given are zero. `e.as(SyntaxErr)` gives a copy of its fields as that kind (and traps when `e.is(SyntaxErr)` is false).
* `e.message(out)` writes the kind's `TEXT`, or the kind's own `message` method when it has one:

  ```c
  void ParseErr.message(string out[]) { ... }
  ```

* A kind can be `pub`, and kinds from other packages are named as usual: `os.NotFound`.

**Representation.** Four words: the address of the kind's descriptor (its name, its `TEXT`, its message method, the kinds it embeds), and three words of the kind's **fields**, embedded kinds' fields included. The descriptors are made by the compiler, one per kind used. A kind's fields must fit in 12 bytes; that is the one thing `error` checks that `type` doesn't.

A plain `type` that embeds `Err` to mark it (`type ParseErr { Err; SyntaxErr; u16 col; }`) was the other way to write this, with no new keyword. It reads as if an `Err` were stored inside the record, when the record is stored inside an `Err`, so `error` was chosen.

The descriptor also has the kind's **number**, made from its full name (package path and name). `is`, `kind` and a `case` compare numbers, so a kind is the same in a program and in the dynamic libraries it uses, which each have their own descriptors (AT-740). The compiler reports two kinds of a build with the same number.

So:

* an `Err` needs no heap and no ownership: it is copied, returned and stored freely;
* its fields are numbers, `bool`s and enums: no strings and no references. Text goes in a table, and a field holds its index;
* it can't be sent on a channel, because a descriptor's address means nothing in another core's image; send `e.code()` (a number the program chooses) instead.

**OS errors.** `os` declares the common kinds (`NotFound`, `Exists`, `NotEmpty`, `Denied`, `NoSpace`, `NoMemory`, `InUse`, `Unsupported`, `Interrupted`, `TimedOut`, `BadArgument`, `Failed`), each embedding `os.OsErr`, whose field `code` holds the native code. Each platform maps its codes onto them: `errno` on POSIX, `DeviceErr...` and `PmErr...` on ParticleMan. A tool checks `e.is(os.NotFound)` and works on both.

**The alternative**, as in Go (`type ParseErr struct { Line, Col int; File string }`), is errors as records on the heap with any fields at all. Go can do that because it has a garbage collector. In Action, such an error would be a reference with one owner, and the ownership checker would make every caller destroy it or pass it on, on every path: it would catch a dropped error, but at a cost on every call. The recommendation keeps errors as plain values with a small payload; a program that needs more (the compiler's diagnostics, with a file, a line and a text) keeps its own list and puts the index in a field.

**Propagation.** Most calls in a tool pass an error on unchanged:

```c
(u32 n, Err e) = read(f, buf);
if (e.failed()) return (0, e);
```

**Decided** (AT-712): no shorthand, as in Go.

**A dropped error** (AT-741). A call whose results include an `Err` can't be a statement of its own: `f.close();` is a compile error. `_ = f.close();`, or `(n, _) = f.read(buf);`, drops the error on purpose.

### 4.3 Enums that name a type

**Built** (AT 1.2, 26 December 2026): the guide's [3.4](action-language-guide.md#enums).

**Before:** `enum Mode { IDLE, RUNNING }` makes global constants only. A variable that holds one is declared `u32` (language guide, 3.3).

**Decided** (AT-714): an alias.

* `enum Mode { ... }` also declares `Mode` as a type alias of `u32`, so `Mode m = RUNNING;` and `Mode current(Machine k)` can be written.
* `enum Mode : u8 { ... }` chooses another integer type for it; a member that does not fit is an error.
* The members stay global as today, and can also be written `Mode.IDLE`.
* `Mode.name(v)` gives a member's name as a string constant (`"IDLE"`), or an empty string for a value that is not a member. The table is made only if it is used. The tools need this for messages (token kinds, opcodes, instruction classes).
* A `switch` on a value of type `Mode` that covers neither every member nor `default` gets a warning.
* Two enums may have a member of the same name, written `Color.None` and `Shape.None` (AT-729). Any other constant declared twice is an error (AT-730); before, the last one won.

As an alias, `Mode` is interchangeable with its integer type, as every alias is today. A distinct type (one that needs `Mode(x)` to convert) would catch more mistakes, but it would be the first type alias in Action that is not interchangeable.

### 4.4 Generics

As [road_to_generics.md](Archived/road_to_generics.md) proposes: **interfaces** over user-defined types, and **template functions** (`[T]`) that are instantiated by name, through a `type` alias or a binding on a type. That gives `sort`, `min`, `max`, `find` and the like.

It does not give **generic types**, and the tools need them: the compiler's source names a map or a set in about 230 places. Without generic types, each one is written by hand for each pair of types. **Decided** (AT-715): road_to_generics is extended in the same spirit, with types that are instantiated by name. **Built** (AT 3.2, 29 December 2026): the guide's [3.19](action-language-guide.md#319-generic-types).

```c
[K, V] type Map {
    ref K keys[];
    ref V values[];
    u32 count;
}

[K, V] (V, bool) Map.get(K key) { ... }
[K, V] void Map.put(K key, V value) { ... }

type Symbols = [K = string, V = Symbol] Map;     // a concrete type, with its methods

void main() {
    Symbols s = Symbols.create();
    s.put("main", sym);
}
```

* A generic type can't be used until it is instantiated by a `type` alias, as a template function can't be called until it is.
* The alias gets every method of the generic type. One is checked for the concrete types, and makes code, only when something uses it (AT-753), so `List.sum()` doesn't stop a list of strings.
* Keys are compared and hashed with the methods `a.equals(b)` and `a.hash()` (AT-751), as in Java: built in for numbers, `bool` and enums, in `lib/string.act` for strings, and declared by a user-defined type itself.
* `ref T` is plain `T` for a number, a `bool`, an enum or a function type (AT-752). In the same way, `exists()` is true there, `destroy()` does nothing and `unset()` makes it 0; and with `T = string`, a local `ref T` and a result `T` are heap strings. The guide's [3.18](action-language-guide.md#318-templates) has the table.
* A generic type can't be built from another generic type for now.

Order: template functions first, then generic types, then iterators (below), then interfaces. Interfaces are also what section [4.7](#47-what-else-the-port-needs) builds on.

**Iterators** (step AT 3.2b). **Built**, tested on the Mac (29 December 2026): the guide's [3.20](action-language-guide.md#320-loops-over-arrays-and-other-containers). `for (T x : a)` walks an array, a slice or a string, and `for (K k, V v : table)` gives the index or key too (AT-754). A type is walked by its methods `iterBegin()`, `iterNext(at)`, `iterValue(at)` and, for the key, `iterKey(at)`; the loop itself keeps the place, a number or a reference (AT-755). So there is no iterator object, as Java has: a function can't return one in place, and one on the heap would have to be freed. What this can't do is keep an iterator or pass it on; if the libraries turn out to need that, it can be added beside it.

**Interfaces** (step AT 3.3). **Built**, tested on the Mac (29 December 2026): the guide's [3.21](action-language-guide.md#321-interfaces). Any type that has the methods and fields fits, and doesn't say so (AT-758); an interface can be made of others (AT-759); nothing in one is written `pub` (AT-760). A value is two words, the reference and the address of the type's table for the interface. The table also has the type's number, which the type switch ([4.7](#47-what-else-the-port-needs)) compares.

### 4.5 `defer`

**Built** (AT 1.5, 27 December 2026, and `onerror` in AT 2.4, 28 December 2026): the guide's [3.6](action-language-guide.md#36-statements). Added to the plan below: a reference that `onerror` destroys comes back to the caller empty, and an `onerror` that no `return` can run is an error.

Code that runs when a block is left, however it is left. Tools open files and allocate, and every early `return` would otherwise repeat the clean-up.

```c
(u32, Err) countLines(string path) {
    (io.File f, Err e) = io.open(path, io.Read);
    if (e.failed()) return (0, e);
    defer f.close();

    u8 buf[] = u8.createArray(4096);
    defer buf.destroyArray();
    ...
    return (lines, Err.none);           // buf, then f
}
```

**The name.** Decided (AT-713). The candidates were `defer`, `onexit`, `cleanup` and `later`; it is **`defer`**: Go, Zig, Swift and Odin all use it, so it is the word people will look for. `onexit` suggests the program's exit; `cleanup` names one use, not what it does; `later` doesn't say when.

**The rules:**

* **Block scope** (decided, AT-713), as in Zig and Swift: deferred code runs when the `{ }` block that holds it is left, not only when the function returns (Go's rule). In a loop, it runs at the end of every pass. Go's function scope would need a list on the heap for a `defer` in a loop; block scope needs nothing at run time, and it matches Action's block-scoped locals.
* `defer statement;` or `defer { statements }`.
* Deferred code runs in reverse order, on every way out of the block: its end, `return`, `break`, `continue`. A `return` works out its values first, then the deferred code runs.
* It does not run on `trap(N)`, on a fault, or when a process is killed, as Go's deferred calls don't run on `os.Exit`.
* Deferred code can't `return`, `break` or `continue` out of its block, and can't contain another `defer`.
* In a task, a `defer` can't be pending across a pause (`yield`, `waitUntil`), since locals don't survive it.
* **Ownership.** `defer x.destroy();` counts as destroying `x` at every way out. Moving `x` somewhere else while that is pending is an error (`'x' is destroyed by the defer at line 12; it can't be moved`).
* **`onerror`** (AT-713; Zig calls it `errdefer`): deferred code that runs only when the function returns a failed `Err`. A function that opens files for its caller needs it: a plain `defer` would close them on success too.

  ```c
  (os.File, os.File, Err) openPair(string a, string b) {
      (os.File fa, Err e) = os.open(a, os.Read);
      if (e.failed()) return (fa, fa, e);
      onerror fa.close();                    // only if we fail after this point

      (os.File fb, Err e2) = os.open(b, os.Read);
      if (e2.failed()) return (fa, fb, e2);   // fa is closed here
      return (fa, fb, Err.none);              // fa stays open for the caller
  }
  ```

  For the ownership checker, `onerror fa.close()` closes `fa` on the failing paths, and `fa` moves to the caller on the others. How it knows (AT-713): at compile time, from the function's own `return`; it never looks for an `Err` anywhere else.

  * `onerror` is allowed only in a function whose **last result is an `Err`**.
  * A `return` works out its values first, so the compiler holds the `Err` being returned, in its register or slot. Before the pending `onerror` code, it emits one test of the kind word (zero is none), the test `e.failed()` makes, and runs the code only when it is not zero.
  * When the answer is known, there is no test: `return (n, Err.none)` never runs `onerror` code, and returning a value just made with `Kind.make(...)` always does.
  * Only a `return` out of the block runs it. A block that ends, or is left by `break` or `continue`, returned no error, so its `onerror` code doesn't run. Nor does a `trap`.
  * An `Err` held in a variable, or returned by a call and not passed on, doesn't count: only the value this function returns.

**Compiling it.** The parser copies the deferred code to each way out of the block, so both back ends and all checks see ordinary code. Compiling a large one once, with each way out jumping to it and then on to where it was going, isn't built: a function does the same.

### 4.6 Global strings with starting values

**Built** (AT 1.3, 26 December 2026): the guide's [3.9](action-language-guide.md#39-arrays-strings-and-slices).

```c
const string NAME = "particle";
const string TITLE = NAME;               // a string constant of the same text
string copy[16] = NAME;                  // also in a table or a record's field
string g[] = "hello";                    // a heap string, its capacity 6
ref string words[3] = {"a", NAME};       // heap strings; words[2] starts empty
```

* The two heap forms work in functions too. At the top level they hold literals and string constants.
* A string that is not on the heap is copied when a heap string is given it (AT-731).
* The compiler turns the globals' values into two functions, the **start** and the **end**, the same in both compilers. What calls them is the platform's:

| | The start | The end |
|---|---|---|
| A program (Particle, ParticleMan, LLVM) | before `main` | never: its memory goes with it |
| A mini program | before `ModuleMain` | when `ModuleMain` returns, its packages' `teardown` only (4.7): it destroys its strings itself |
| A dynamic library (ParticleMan) | at the first call of any export (AT-733) | before the kernel frees it (AT-734) |
| A dynamic library (LLVM, phase 9) | at the first call of any export | before it is taken out of the program |

### 4.7 What else the port needs

These were found by reading the Dart tools. They aren't on the original list, but the compiler can't be ported without them.

**Variants, for the syntax tree** (AT-716). The compiler's syntax tree is 60 classes of node in a Dart class hierarchy, and it is walked with `is` tests and `switch` on type. Action has no subtyping and no unions. **Built** (AT 3.4), tested on the Mac (29 December 2026): the guide's [3.22](action-language-guide.md#322-the-type-switch). Action builds on interfaces (4.4) with a **type switch**:

```c
type Loc { u32 file; u32 line; u32 col; };

interface Expr { Loc loc; }          // every expression node has a loc

type Literal { Loc loc; u32 value; };
type Name    { Loc loc; string id[64]; };
type Binary  { Loc loc; u8 op; ref Expr left; ref Expr right; };
type Call    { Loc loc; ref Expr callee; Exprs args; };
type Exprs = [T = Expr] List;            // a generic type is used by its alias (4.4)

// building: a Binary becomes an Expr when it is stored as one
Expr e = Binary.create(op: '+', left: Literal.create(value: 1),
                       right: Name.create(id: "x"));

// walking
u32 depth(Expr e) {
    switch (e.kind) {
        case Literal:   return 1;           // no name needed when it isn't used
        case Name:      return 1;
        case Binary b:  return 1 + Integer.max(depth(b.left), depth(b.right));
        case Call c:
            u32 d = depth(c.callee);
            for (u32 i : 0..c.args.count) d = Integer.max(d, depth(c.args.at(i)));
            return d + 1;
        default:        return 0;
    }
}

if (e.kind == Binary) { ... }          // one kind, outside a switch
```

* `.kind` is a pseudomember of every interface value and every `Err` (4.2): its exact type or kind. `switch (x.kind)` and `x.kind == T` are where it can be used.
* An `Expr` is two words: the node's address and its witness table, which says which type it is. The table has a number for the type, and each `case` compares it, one word. A name after the type (`case Binary b:`) borrows the node as that type (AT-761), so `b.left` is a plain field read; `e.as(Binary)` is the node as that type outside a `switch`, and takes it out of `e` when it is given to a variable (AT-762); for an `Err`, it is a copy of the fields. The name sits in the `case`, so the type is written once and can't disagree with a cast.
* Fields every node shares (`loc`) are read through the interface without a switch.
* `e.destroy()` goes through the witness to the right type. A tree is freed by a function that walks it.
* An interface is open (any type that fits it can join), so a switch on one can't be checked for missing cases: `default` is required.

Dart, Java and C# switch on a type in the same way (`case IfStmt s:`); `.kind` makes it plain that the switch is on the kind, not the value, and gives interfaces and `Err` one form. The checker ports almost line by line. The other choices are a record with a kind and every field of every kind (simple, wasteful, and nothing checks which fields belong to which kind), or a new `variant` type (a tagged union), which is more language than this needs.

**64-bit integers on Particle** (AT-717, decided; step AT 3.5). **Built**, tested on the Mac (29 December 2026): the guide's [3.3](action-language-guide.md#64-bit-integers). A value is two registers, the low word first, and only dividing and shifting by a variable are routines (`lib/int64.asm`), which are in a program only when something uses them. Constant folding is exact, and psim needs 32 × 32 into 64 bits. `u64` and `s64` go in the Particle back end, with the operations done in a few runtime routines (`lib/int64.asm`): the LLVM compiler has them already, so the language stays the same on both. Exact folding past 64 bits then needs a small library (`wide`: 128-bit add, multiply and shift), used only by the compiler. Floating point on Particle is not needed until the LLVM back end is ported (phase 11 of this road), and then only to fold and print `f64` constants, which a software library can do.

**Package `init` functions.** **Built** (AT 1.4, 27 December 2026): the guide's [2.12](action-language-guide.md#a-packages-start-and-end-init-and-teardown). The tools build tables before they start: pasm's opcodes, the compiler's keywords and built-in names. In Dart these are map literals. Global maps can't have starting values (they are on the heap), so each package may declare `void init()`, run once before `main`, after those of the packages it imports, as in Go. A package without one costs nothing. In a dynamic library it is part of the start (4.6), at the library's first call (AT-733), and may not call the OS (AT-736). `void teardown()` is its counterpart, run at the end of a library and of a mini program (AT-737).

**Nothing else is needed, but these would help:**

* `for` over the elements of an array, a `List` or a `Map`: **built** (AT 3.2b; [4.4](#44-generics)).
* Counting down, and steps other than 1: **built** (AT 3.1b): `for (u32 i : n..0: -1)` (AT-749, AT-750; the guide's [3.6](action-language-guide.md#36-statements)).
* A `string` slice that is still a string (today a slice of a string is a `u8[]`), so a scanner can hand out tokens without copying them.

### 4.8 Tuples of any size

**Built** (AT 2.2, 28 December 2026): the guide's [1.7](action-language-guide.md#17-multiple-return-values) and [2.6](action-language-guide.md#26-calling-convention-and-inline-assembly).

**Before,** a function returned at most four values, because they come back in R1 to R4 and the compiler did nothing else. It was a limit of the compiler, not a choice. Go has none: its register ABI returns up to 9 integers in registers and the rest on the stack.

**Decided** (AT-723): returns work as arguments already do. The first four slots come back in R1 to R4. For a fifth and later slot, the caller reserves 4 bytes each on its stack before the call, as it does for arguments 5 and up: the callee finds the area just above its arguments and writes the values there. The LLVM back end returns a structure, which LLVM already handles. A function with four values or fewer is compiled exactly as before. 

Found on the way, and fixed:

* `(a, b, c) = f();` with the wrong number of targets, or with a value of another kind, ended the compiler with an internal error or gave a wrong program. The number and the kinds are checked now.
* A record in a tuple (`(P p, u32 n) = f();`) was taken for one stored in place, so its fields were wrong. It is a reference.
* On Particle, a number kept as a `bool` through a tuple was not made 0 or 1, and a target at a fixed address (`volatile u32 R @ ...`) was not written.
* A call of such a function used as one value (`u32 a = f();`) compiled on Particle and ended `action_llvm` with an internal error. It is an error now, as is an `inline` function with several values.

---

### 4.9 Channels

`in chan<T>` and `out chan<T>` were the only `< >` in the language, and generics (4.4) use `[ ]`. **Decided** (AT-725 to AT-728): the `@` says which way an end goes, on the same side where it is declared and where it is used.

```c
process squarer(@u32 jobs, u32@ answers) {      // jobs receives, answers sends
    while (true) {
        u32 n = @jobs;                          // receive
        if (n == 0) return;
        answers @= n * n;                       // send
    }
}
```

* `chan.create()`, `chan.input(n)` and `chan.output(n)` take the message type from the declaration, and a network's channels are `chan u32 jobs, answers;`.
* `trySend`, `tryRecv`, `ready` and `count` stay methods: they don't wait.
* The old syntax is gone; the compiler says what to write in its place.

The guide's [3.16](action-language-guide.md#316-channels) has all of it.

## 5. Libraries

### 5.1 The packages

A standard library in `lib/std/<name>`, imported as `github.com/jockm/Particle/lib/std/<name>`. Today's prelude (`lib/string.act`, `lib/integer.act`) stays as it is. **Built** so far: `testing`, `os`, `io`, `strings`, `fmt`, `collections`, `path`, `flag`, `glob`, `scan`, `regex`, `json`, `sha256` (all tested on the Mac), `os` on ParticleMan (AT 6.1, tested on the Mac), and `math` (from `main`, AT 6.2b); the guide's [2.14](action-language-guide.md#214-the-standard-library).

| Package | What | Needed by |
|---|---|---|
| `os` | Files, directories, the environment, the arguments, the exit, running another program, the time, the console mode. The only package with a file for each platform (5.2) | all |
| `io` | `Reader` and `Writer` interfaces, buffered reading and writing, files as readers and writers, `io.out` and `io.err`, reading a whole file, reading a line | all |
| `strings` | A growing string (`Builder`), `split`, `trim`, `startsWith`, `endsWith`, `indexOf`, `replace`, `toLower`, `toUpper`; reading numbers (decimal, hexadecimal, binary, with `_`) | all |
| `fmt` | Writing numbers and strings to a `Builder` or a `Writer`: decimal, hexadecimal with a width, padding, signed values. Overloaded `put`, since Action has no variable arguments: `b.put("r"); b.put(n); b.hex(addr, 8);`. The calls of a `Builder` are methods, in `strings`; those for any `Writer` are functions, in `fmt` | all |
| `collections` | `List[T]`, `Map[K, V]`, `Set[T]` (generic types, 4.4), `sort` and `binarySearch` (template functions) | all |
| `scan` | A character scanner for hand-written lexers: `peek`, `next`, `skipSpace`, `ident`, `number`, positions and line numbers | `pasm`, `action` |
| `regex` | Regular expressions (AT-721): a subset in the style of RE2, run as a Pike machine, so a match's time grows with the text and never explodes: characters, classes, `.`, `*`, `+`, `?`, `{m,n}`, alternation, groups and captures, anchors; no back-references. Also, for the tools' own patterns: the shortest match, `\b`, and looking one character ahead or back. The patterns of the Dart tools give what they give in Dart | `pasm`, `pasm_lint`, the language servers, and the programs to come |
| `json` | Reading and writing JSON | `action.json`, psim's cluster files, the language servers |
| `sha256` | SHA-256 of bytes and of files (a port of the compiler's own `sha256.dart`) | `action` (modules), `action verify` |
| `path` | `join`, `dir`, `base`, `ext`, `relative`, `clean` | `action`, `pbuild` |
| `flag` | Reading the command line: options, values, the rest | all |
| `glob` | `*` and `?` matching (from `lib/particleman/text`'s `matches`) | `pbuild`, the shell |
| `testing` | The test framework (8.2) | all |

ParticleMan's own packages (`term`, `text`, `pager`, `roff`) stay where they are. Once `strings`, `io` and `fmt` exist, `text` and the standard programs can move onto them, but this road doesn't require it.

### 5.2 `os` and `io`

**The names.** Decided (AT-709): two packages, as Go has:

* **`os`**: what the platform does, and nothing more: a file is a handle with `read`, `write`, `seek` and `close`; a directory is listed by entries.
* **`io`**: what is built on it, the same on every platform: buffering, readers and writers, lines, whole files.

**Built** (AT 5.1, 29 December 2026): the guide's [2.14](action-language-guide.md#214-the-standard-library) has the calls. It differs from this first sketch:

* A `File` and a `Dir` are on the heap (AT-766), since a function can't return a record that is on the stack.
* `run` has no `flags`, and waits. `runWith` also takes the files for the program's input, output and messages. **To come:** flags for `run`, and more in other places of the API (the user's wish, 29 December 2026; the last line of the road in ROADMAP.md).
* `Dir.next` gives the name only; `stat` gives the rest.
* The console mode, `os.consoleMode`, and reads with a time limit, `File.readWithin`, came with the first tool that needed them (`psim`, AT 8.3). Their names are those of the `particleman` package. The Windows `os`, which is in `main` only, doesn't have them yet.

The sketch of `os`:

```c
package os;

pub type File { u32 handle; };

pub const u32 Read = 1;
pub const u32 Write = 2;
pub const u32 Create = 4;
pub const u32 Truncate = 8;
pub const u32 Append = 16;

pub (File, Err) open(string path, u32 flags);
pub (u32, Err) File.read(u8 buf[]);
pub (u32, Err) File.write(u8 buf[]);
pub (u32, Err) File.seek(u32 position);
pub Err File.close();

pub type Info { u32 size; u32 kind; u32 flags; u32 modified; };    // kind: File, Dir, Device
pub (Info, Err) stat(string path);
pub type Dir { u32 handle; };
pub (Dir, Err) openDir(string path);
pub (bool, Err) Dir.next(string name[], Info info);              // false at the end
pub Err Dir.close();

pub Err makeDir(string path);
pub Err remove(string path);
pub Err rename(string from, string to);
pub Err changeDir(string path);
pub Err currentDir(string out[]);

pub u32 argCount();
pub Err arg(u32 i, string out[]);
pub (bool, Err) getEnv(string name, string out[]);

pub (u32, u32) now();                                             // seconds since 1970, milliseconds
pub (u32, Err) run(string program, ref string args[], u32 flags); // runs and waits: its exit status
pub void exit(u32 status);
```

`File.close()` is what `defer` (4.5) is for.

### 5.3 The two implementations

```
lib/std/os/
├── os.act                      the types, the error kinds, what is shared
├── os_bare.act                 //act:build particle && none: only the console (AT-765)
├── os_particleman.act          //act:build particle && particleman (phase 6)
├── os_posix.act                //act:build llvm && (macos || linux)
└── os_posix.c                  what differs between macOS and Linux (AT-718)
```

**ParticleMan**: each call is one or two calls of the kernel, through `osCall` and not through the `particleman` package, because that package gives `os`'s errors (AT-770), and two packages can't import each other. The calls are those behind the package's (`open`, `readFile`, `writeFile`, `relocate`, `readEntry`, `meta`, `delete`, `rename`, `makeDir`, `changeDir`, `getDir`, `time`, `run`, `wait`, `args`, `getEnv`). The error codes map onto `os`'s kinds (4.2).

**POSIX**: the C library, through `extern`: `open`, `read`, `write`, `lseek`, `close`, `mkdir`, `unlink`, `rmdir`, `rename`, `chdir`, `getcwd`, `getenv`, `clock_gettime`, `posix_spawnp` and `waitpid`, and `errno`. The two calls that return a C structure, `stat` and `readdir`, are the problem: their layouts differ between macOS and Linux. **Decided** (AT-718): a C file of a few lines, `os_posix.c`, copies the fields Action needs into a layout of its own, since the C library's own headers know the layouts. `action build --target llvm` (and `llbuild`) compiles and links it with the package. It became the place for everything that differs between the two, such as the numbers of the flags and the errors, and for the simple calls too, so that a program can have a function named `close` of its own.

**Windows** comes later. The LLVM compiler builds there, with Microsoft's C library, and `os_windows.act` would be a third file; nothing in the tools needs to know.

---

## 6. Weak areas in the ParticleMan API

What was found since is in [What ParticleMan is Missing](ParticleMan/missing.md).

Mapping `os` (5.2) onto the `particleman` package shows what ParticleMan doesn't give yet. Each is a proposal for the kernel or the ABI; the ones a tool can't do without come first.

| Gap | Needed by | Proposal |
|---|---|---|
| **File times:** done (AT 6.3). `PmMetaInfo` has the time last written. A listing has none, as ThinServer's has none. | every tool | - |
| **Truncation:** done (AT 6.3). `PmOpenTruncate`, `PmOpenAppend`, and `PmRenameReplace` for a rename onto a file. | every tool | - |
| **Standard error:** done (AT 6.3). `PmWriteMessage` in `PmCallConsoleWrite`, with `err>` and `all>` in the shell. | every tool | - |
| **Redirection and pipes:** done (phase 12, step 2): `|`, `<`, `>` and `>>`; `err>` and `all>` (AT 6.3). | `pbuild` running tools; tests that compare output | - |
| **8 handles a process.** | the compiler, which reads every file of a program | Enough if each file is read whole and closed at once, as the compiler does. To be watched, not changed. |
| **Arguments with spaces:** done (phase 12, step 3): quotes in the shell, and `PmRunWords` for a program that runs another. | any path with a space | - |
| **512 bytes of environment**, StubOS's (PM-648). | `ACTION_CACHE` and paths in variables | Enough for now; to be watched. |
| **`run` with files for a child's input and output:** done in the ABI (phase 12, step 2): `PmCallRun` takes the caller's handles. | `pbuild`, `action test` | `os.run` uses them (5.2). |
| **The network:** partly. A TCP or UDP connection is a file (phase 12, step 6), and `fetch` reads from a web server, without `https`. | `action fetch` (git), psim's UDP device | `action fetch` stays a host command until there is a way to fetch without git (8.1). psim on ParticleMan leaves out its UDP device at first. |
| **`/boot/temp` isn't cleaned at boot.** | tools that write files in between steps | Clean it at boot, as the namespace says (devices_and_files.md, 9.1). |
| **64 KiB workers:** only in block RAM. On the Pano G2's DDR2 a worker has 8 MB. | the compiler | - |

---

## 7. The tools, one by one

### 7.1 `pasm_lint`

**Built** (31 December 2026, AT 7.1). The smallest, and the first proof.

* **Where it is** (AT-781): the program is `apps/action_tools/pasm_lint`, the linter the package `lib/tools/pasmlint`, and what reads assembly text the package `lib/tools/asmtext`, which `pasm` will use too. A package's folder has letters and digits only, so there is no `_` in its name.
* **How it matches text** (AT-782): with functions written by hand, on parts of the file's text, without copying them. The `regex` package took about 20 times as long.
* **Checked:** `make test-port-pasm-lint` compares it with the Dart tool on every `.asm` file here, what the compiler makes of `apps/act`, `apps/bench` and ParticleMan's programs, and 401 files that are made up: every instruction with every kind of operand, and random lines. Every message is the same. `make test-port-pasm-lint-particleman` does so under ParticleMan, on fewer files.
* **The Dart tool changed in one place.** With more than 32 messages, two about the same line could change places. Now they stay in the order they were found in.
* **On Particle** a line takes about 13,000 cycles. The program is 86 KB, so it needs a worker with more than 64 KiB, and the file and the names in it have to fit in its memory.

What the port showed that Action didn't have, built on 31 December 2026 (AT 7.1b):

* A function gives a `string` that isn't on the heap: a literal, a string constant or a row of a table of them (AT-783).
* `T.create(...)` gives values to fields that are heap strings and heap arrays (AT-784).
* The array or string that a function gives can be passed on at once, `sum(numbers())`. That compiled before, and went wrong when the program ran.

### 7.2 `pasm`

**Built** (31 December 2026, AT 7.2).

* **Where it is:** the program is `apps/action_tools/pasm`, the assembler the package `lib/tools/pasm`, on `lib/tools/asmtext` as `pasm_lint` is. Texts are matched by hand-written functions (AT-782). The instructions are a constant table of records, found by name through `asmtext.Symbols`.
* **Checked:** `make test-port-pasm` compares every file that both make (the program, the listing, the symbols, the debug information), what they say and their exit status. It does so for every `.asm` file here, what the compiler makes of `apps/act`, `apps/act/test`, `apps/bench` and ParticleMan's programs, 300 programs that are made up, and 600 files with mistakes. All is the same. `make test-port-pasm-particleman` does so under ParticleMan, on fewer files.
* **Speed:** on the computer that built it, 62,000 lines take 0.14 s; the Dart one takes 1.7 s. On Particle a line takes about 18,000 cycles. The program is 158 KB.

The Dart tool changed too. Everything that it assembled before comes out the same.

* **Expressions** have a real parser. It put the values into the text before, so `5 + -3`, a number plus a negative symbol, and `ADD R1, (5)` were errors.
* A macro that calls itself, and an `.org` below 0 or above `0xFFFFFFFF`, are errors with a message.
* With `-o ./name`, a name without an extension, the listing is `./name.lst`. It was `.lst`.
* With characters in an `.asciz` that aren't ASCII, the `.hex` file and the debug information's checksum have the bytes that are in the program.

What the port showed that was wrong in the compiler, fixed in the same step:

* In the call of an overloaded function, a slice (`a[1..3]`) counted as a `u32`, and so did an array. The wrong version could be called.
* On Particle, a `~` in a string literal became a `.`.

Before it was built, this section said: 2,145 lines: the preprocessor (macros, `.include`, conditionals), the instruction set table, two passes, long branches, listings, `.bin` and `.hex`. The instruction table becomes a constant table of records, searched by a map built in `init` (4.7). Its regular expressions use `regex`; expressions in operands are a small parser over `scan`.

*Done when* every `.bin`, `.hex` and listing in the corpus is the same, byte for byte.

### 7.3 `psim`

It is built in five steps, as the Dart one has 6,001 lines now, with the FPU and the debugger's Action source:

| Step | What |
|---|---|
| AT 8.1 | One core: every instruction, the FPU, and the options for one program. **Built** (31 December 2026) |
| AT 8.2 | Clusters: `-C` and its file, channels between cores, `MBOX`, the ring, `NI_RESET`, the shared memory, the SPI flash, `--core-stats`, `--core-idle`. **Built** (31 December 2026) |
| AT 8.3 | The computer's side: raw keys, the UDP and frame devices. Then the ParticleMan tests can run in it. **Built** (31 December 2026) |
| AT 8.4 | The debugger, p4db. **Built** (31 December 2026) |
| AT 8.5 | ParticleMan's `debug` on `lib/tools/inspect`, so that both debuggers read a program with the same code. **Built** (1 January 2027) |

**AT 8.1:**

* **Where it is:** the program is `apps/action_tools/psim`, the simulator the package `lib/tools/psim`: `core.act` has the instructions, `fpu.act` the FPU's arithmetic in whole numbers of 64 bits. `-d` says that it isn't there yet.
* **Checked:** `make test-port-psim` compares what both say, their exit status, the cycles, and the cycles at each instruction. It does so for what the compiler makes of `apps/act`, `apps/act/test` and `apps/bench`, the core's ISA tests, and 1,650 made-up programs, which write all that the core holds at their end. All is the same: 321 million cycles. While it was built, 12,000 programs of random instructions and 900,000 results of the FPU were compared as well. `make test-port-psim-particleman` runs it under ParticleMan, itself in psim, on 41 programs.
* **One difference, on purpose:** the Dart one writes a console byte from 128 on as two bytes (UTF-8), so a text in UTF-8 comes out wrong. The Action one writes the byte.
* **Speed:** on the computer that built it, 310 million instructions a second; the Dart one does 28 million. The program must be built with `-O2` for that: `llbuild` alone doesn't optimise, and gives 48 million. On ParticleMan the program is 78 KB.

**AT 8.2:**

* **Where it is:** `machine.act` has the cores together and what goes between them, `ring.act` the network, `cluster.act` reads the file, and `flash.act` is a device. A device is an interface, so the UDP and frame devices of AT 8.3 fit in the same place.
* **Checked:** the test compares the 16 cluster files of `apps/asm/cluster` and `apps/act/csp` as well, 500 made-up clusters of 1 to 6 cores, and 48 files with a mistake in each. All is the same. While it was built, 3,000 made-up clusters were compared.
* **One more difference:** when a ring loses a credit, which only a wrong `CONFIG` or a channel with two uses does, the Dart one ends with an exception (status 255). The Action one gives a message and status 16.
* **Speed:** about 6 times as fast as the Dart one, with 5 cores.
* **What it showed that was wrong in the compiler,** fixed in the same step: a heap string that was copied into a buffer (`string s[16]; s = text;`) counted as moved, so it couldn't be used or destroyed any more.

**AT 8.3:**

* **Where it is:** `console.act`, `udp.act` and `frames.act`, on `sockets_posix.act` and `sockets_posix.c` for macOS and Linux. Elsewhere, `sockets_none.act` says that there are no sockets, so on ParticleMan the devices aren't there, and the console's input is.
* **Checked:** `make test-port-psim` runs ParticleMan's tests of the devices in the Action one (`test-particleman-psim`), compares both with keys at a terminal, and with 30 more mistakes in a cluster file. The whole of `test-particleman` passes in it.
* **Any test can use it:** `make test-particleman PSIM=build/action_tools/psim`. From AT 8.4 on, ParticleMan's tests use the Action one by themselves (AT-789).
* **Speed:** 13 of ParticleMan's test targets take 895 s in it, and 1,741 s in the Dart one, on the computer that built it. Checking 99 files with `pasm_lint` under ParticleMan takes 42 s, and 219 s.
* **It keeps to the clock:** with a UDP or frame device, the cores never run ahead of their `clock_khz` in real time. The Action one could: it does more than 25 MHz with ParticleMan's 5 cores. Then ThinServer's answers would come too late for the kernel, which counts in the cores' time. A cluster without such a device, and a program alone, run as fast as they can.
* **Two tests changed** that counted on a psim slower than the board: `timed_test.py` and `async_test.py`.
* **What it showed that was wrong in the compiler,** fixed in the same step: a method that changes its parameter made the compiler refuse a string literal in calls of other types' methods with the same name; and in a package, `this.Part.destroy()` for an embedded type `Part` was an error.

**AT 8.4:**

* **Where it is:** the package `lib/tools/inspect` reads a program's debug information (`program.act`), finds its lines and calls (`view.act`) and shows its variables (`names.act`, `values.act`, `shortest.act` for an `f32`). It knows nothing of psim: what it looks at is an interface, `Target`. In `lib/tools/psim`, `debugger.act` has the commands, and `lineedit.act` the line that is typed.
* **Checked:** `make test-port-psim` runs the three sessions of `make test-p4db` in the Action one, compares both in 2,000 made-up sessions (programs with and without debug information, and clusters), and types at a terminal. While it was built, 170,000 commands were compared. Under ParticleMan, 20 sessions are compared.
* **Differences, on purpose:** in the Dart one, `w` and `wh` to an address that isn't even or isn't in memory let the program itself take a trap; the Action one writes the bytes that are in memory. The Dart one also shows numbers that 32 bits can't hold, and takes a command with a space before it for none.
* **On ParticleMan,** p4db with its commands from a file shows each line that it reads, as a program can't ask there whether its input is the console ([missing.md](ParticleMan/missing.md)).
* **ParticleMan's tests use the Action psim** (AT-789), and so does `make particleman-sim`. `PSIM=build/tools/psim` gives them the Dart one. The compiler's and the hardware's tests stay on the Dart one.
* **What it showed that was wrong in the compilers,** fixed in the same step: a fixed string in a record, copied into another string (`string s[16] = e.name;`), was read as if the field held an address; and arithmetic with a signed number (`n - 1`) picked the `u32` version of an overloaded function.

**When a Dart tool can go** (wanted, 31 December 2026: once the Action version is proven, the Dart one is removed). No tool has a Python version any more. Nothing is removed until it is asked for, tool by tool:

| Dart tool | What must come first |
|---|---|
| `psim` | Nothing more is missing (AT 8.4). First all tests use the Action one for a while, the hardware's too |
| `pasm_lint`, `pasm` | `pasm_lsp` is built on them: it gets a version in Action, or its own copy |
| `action`, `action_llvm` | Phases 10 and 11, and `action_lsp` |

Two things hold for each. The port tests compare with the Dart tool, so before it goes, its answers are saved as files. And the first build on a new computer needs a compiler that is already built.

The plan, before it was built: 3,631 lines. The core (decode, execute, traps, FIFOs, MBOX, `CONFIG`) is plain integer work, and the port is direct, with `u64` (4.7) for the high halves of products. The rest is the platform:

| Part | POSIX | ParticleMan |
|---|---|---|
| The cluster file (JSON) | `json` | `json` |
| Loading images | `os` | `os` |
| The console, raw keys | `termios` through `extern` (the Dart one runs `stty`) | `os.consoleMode` |
| The UDP device (for `thinsrv`) | sockets through `extern` | left out until programs have a network |
| `--core-stats`, the time | `os.now` | `os.now` |

Simulating Particle cores on a Particle core is slow, but it is the clearest proof there is that the language is complete. On the host, built by LLVM with `-O2`, the Action psim may be faster than the Dart one; that is worth measuring, because psim's speed limits the ParticleMan tests (Archived/road_to_particleman.md, section 15).

*Done when* the compiler tests, `apps/bench` and the ParticleMan tests give the same exit status, output and cycle counts in both.

### 7.4 `pbuild` and `action build`

What `action.json` can say about a build is planned in [road_to_build.md](Roadmaps/road_to_build.md).

`pbuild` is 406 lines of bash that run the compiler, the linter, the assembler and psim, with options passed through. People use it for assembly alone as well (`pbuild boot.asm`), so it stays a tool of its own (AT-722), ported together with `action build`:

* The work is one package, `build`: given sources and options, it runs the steps the sources need. A build of `.asm` files only lints and assembles; it doesn't need the compiler.
* **`pbuild`** becomes an Action program on that package, with exactly today's options and messages. On ParticleMan it is `/boot/prog/pbuild.prg`, so an assembly-only build runs there without the compiler.
* **`action build`** is the same package inside `action` (section 8). `pbuild x` and `action build x` do the same thing.
* `llbuild` becomes `action build --target llvm`, and stays as a script that calls it.

On POSIX, the package calls the compiler, linter and assembler as packages, in one process. On ParticleMan, memory may force one program for each step, run with `os.run`; that is decided when the sizes are known.

*Done when* every make target that uses `pbuild` gives the same files through the Action `pbuild` and through `action build`.

### 7.5 `action`

22,808 lines in 50 files: the lexer, the parser, the checker (names, types, constants, initializers, ownership), the Particle back end, the LLVM back end, packages and modules, ParticleMan's `--type` builds and ABI, channels. The order:

1. **Front end**: lexer, parser, syntax tree (variants, 4.7), the checker. Checked by comparing error messages on the compiler tests that should fail.
2. **Particle back end**, with ParticleMan's `--type` builds. Checked by the assembly comparison, then the bootstrap (section 3).
3. **Modules**: `action.json`, `action.sum`, the cache, `vendor/`, `verify`. `fetch` runs `git` on POSIX through `os.run`.
4. **The LLVM back end**, last (phase 11). It needs `f64` folding and printing on Particle, a software library, or it can be left to the host build only.

The compiler stops at the first error today, by throwing. In Action, each step returns an `Err`, whose detail is an index into the compiler's list of diagnostics; that keeps today's messages exactly.

*Done when* the Action compiler builds itself, and its output equals the Dart compiler's on the whole corpus.

### 7.6 The language servers (optional)

`action_lsp` (3,408 lines) and `pasm_lsp` (1,584) speak JSON-RPC over standard input and output to an editor. On the host, the ported servers replace the Dart ones for VS Code, using the ported compiler and assembler as packages. On ParticleMan there is no editor that speaks the protocol; the useful part there is the analysis itself, which `xi` could call directly (errors when a file is saved). They come last, and only if the rest has gone well.

### 7.7 Texts with values

**Built** (31 December 2026, AT 7.3), before `psim` (AT-786), so that `psim` and the compiler can use it.

* **`$"x={x:x8}"`** (AT-785). The lexer takes it apart into texts, the tokens of each value, which keep their places in the file, and the formats. The parser makes the chain of it: `fmt.to(w).put("x=").hexLower(x, 8)`. The rest of the compiler sees ordinary calls, so every value is checked as any argument is.
* **The chain** is in `lib/std/fmt/chain.act`: methods of the interface `fmt.Out`, a version of each for every type. What a program doesn't use isn't in it.
* **An interface's methods with a body** (AT-787). `fmt.to(w)` gives an interface value, two words, so a chain needs no heap. `io.Writer` and `fmt.Out` have the same methods, so one is the other.
* **What a method gives back** (AT-788) can't be kept or destroyed when it is `this`: before, `A d = c.add(2);` made two owners of one value.
* **A type of the program's own** writes itself with a method `show(io.Writer to)`.
* **The language server** finds and renames names inside the braces.
* **Not done:** the shortest text of an `f32` (`{f}` has 6 places), and `f32` in `json`. They stay for the end of the road.

---

## 8. One command

### 8.1 Subcommands

**Today** `action` compiles one program, and has three modes as options: `--fetch`, `--vendor` and `--verify` ([2.12 in the language guide](action-language-guide.md#modules-and-versions)). `pbuild` and `llbuild` are scripts, and `pasm`, `pasm_lint` and `psim` are separate programs.

**Decided** (AT-719): subcommands, as `go`, `dart` and `cargo` have. **Built** (AT 4.1, 29 December 2026): the guide's [2.1](action-language-guide.md#one-command).

| Command | Does | Today |
|---|---|---|
| `action build [files]` | compile, lint, assemble; `--target llvm` for the host | `pbuild`, `llbuild` |
| `action run [files] [-- args]` | build, then run (in psim, or the host program) | `pbuild --sim`, `llbuild --run` |
| `action test [packages]` | build and run the tests (8.2) | `make compiler-tests`, by hand |
| `action fetch` | find the nearest `action.json` in this folder or above, resolve the requirements, fill the module cache and `action.sum` | `action --fetch` |
| `action vendor` | copy the versions the build uses into `vendor/`, so it builds offline | `action --vendor` |
| `action verify` | check the cache and `vendor/` against `action.sum`, without the network | `action --verify` |
| `action asm`, `action lint`, `action sim` | the assembler, the linter, the simulator | `pasm`, `pasm_lint`, `psim` |
| `action lsp` | the language server | `action_lsp` |
| `action version`, `action help [command]` | | |

* `action file.act` with no command keeps meaning what it means today (compile to assembly), and `--fetch`, `--vendor` and `--verify` keep working, so no make target or script breaks.
* `pasm`, `pasm_lint` and `psim` stay as programs of their own too. `action asm` runs the same package.
* The Dart `action` gets the subcommands first, before any port, so the command line is settled and the Action one copies it.
* Later, perhaps: `action fmt` (a formatter), `action doc` (the `pub` declarations of a package).

On ParticleMan, `action` is one program whose subcommands run the others with `os.run`, if one image holding everything doesn't fit.

### 8.2 Testing

**Today** a compiler test is a program in `apps/act/test` that ends with `trap(0)` when it passes and `trap(15)` when it fails, run in psim by the Makefile, and the Dart tools have Dart tests.

**Decided** (AT-720), as Go does it. **Built** (AT 4.2, 29 December 2026): the guide's [2.13](action-language-guide.md#213-tests). On ParticleMan with `--type program --exec` (AT-769; AT 6.1, 30 December 2026).

* Tests are in files ending `_test.act`, in the package they test. A normal build leaves them out.
* A test is a function whose name starts with `test`, taking a `testing.T`:

  ```c
  package strings;

  import "github.com/jockm/Particle/lib/std/testing";

  void testTrim(testing.T t) {
      string s[16] = "  hi  ";
      trim(s);
      t.expect(s.equals("hi"), "trim gives 'hi'");
  }
  ```

* `t.expect(cond, what)`, `t.equal(a, b, what)` (overloaded for the integers and `string`), `t.fail(what)` and `t.log(what)`. A failure records the file and line and goes on to the end of the test; `t.stop(what)` ends it at once, and is only for the test function itself.
* `action test` finds the test functions, writes a `main` that runs each in turn and prints its name and result, builds it, and runs it: on the host, in psim, or on ParticleMan. The exit status is the number of failed tests (0 when all pass).
* A test that faults (a failed bounds check, trap 15) ends the run, but the name printed before it says which test it was.
* `action test --target llvm` and `--target particle` run the same tests on each, so every library is tested on both platforms.
* The program says what happens in marked lines of its output, and `action test` shows the results. It puts the place of each call into the test files before they are compiled (`t.expect(...)` becomes `t.expectAt(17, ...)`), and compares the golden files itself, so the tests need no files on either platform.
* **Golden files**: `t.golden(name, text)` compares text with `testdata/<name>`, and `action test --update` rewrites the files. The ports' comparisons with the Dart tools (section 3) are golden tests.

Benchmarks (`bench` functions, run with `action test --bench`, counting cycles in psim) can come later.

### 8.3 Debugging

Added 28 December 2026. Three parts: LLDB for programs built with `action_llvm`; debugging Action source on Particle, in psim; and a debugger that works in ParticleMan, on a program on a worker.

**Today:**

| Where | What works | What is missing |
|---|---|---|
| `action_llvm` with LLDB | everything of part 1, below | the values of a function that returns several, at `finish` |
| psim (`-d`, p4db) | step, breakpoints by address, registers, memory, every core of a cluster; lines, functions, calls and variables of a program built with `--debug` (AT 6b.1, 6b.2) | ParticleMan's own programs: `debug` is for them |
| ParticleMan | a fault report names the function (phase 12, step 8); `debug` stops, steps and shows a program on a worker (AT 6b.4) | what runs on core 0 |
| VS Code | a program built with `llbuild`, with the extension CodeLLDB (not tried yet) | programs on Particle |

**Part 1: LLDB** (done 28 December 2026; the guide's [2.10](action-language-guide.md#debugging-with-lldb)).

* The compiler's debug information has Action's names for types, an enum's members, and what a function takes and gives.
* A script (`apps/tools/action/lldb/action_lldb.py`) shows heap arrays and open arrays with their length and elements, strings, and an `Err` with its kind and fields; and it stops the program where a run-time check failed. A `List`, a `Map` and a `Set` show what is in them (AT 5.3).
* `llbuild --debug` builds a program and opens it in LLDB, with the script.
* `make lldb-tests` runs LLDB on two programs and compares what it shows. From now on, a step that changes the language also brings its debug information and a line in that test (`apps/tools/action/test/lldb`).

**Part 2: source on Particle** (done 30 December 2026: lines, AT 6b.1; variables, AT 6b.2). The compiler writes which address belongs to which line, and where each variable is (the stack or a fixed address; a debug build has none in registers) with its type; `pasm` turns that into a **debug section** of the program file, beside the names section of phase 12, or a file of its own for a bare program. p4db then takes `b file.act:12`, steps by line, shows the call stack, and prints variables. This comes before `pasm` and `psim` are ported (phases 7 and 8), so the ports have it from the start.

**Part 3: the debugger program in ParticleMan** (AT-743; built 30 December 2026, AT 6b.3 and 6b.4; [programs.md](ParticleMan/programs.md#the-debugger)). A program of its own, `debug`, for resident development: writing, building and debugging a program in ParticleMan itself, with no debugger on another computer. It is written in Action, on the libraries of phases 5 and 6.

* `debug <program> [args]` at the shell starts the program on one worker, while the debugger runs on another. A program that had a fault is run again under it (AT-780).
* It shows the source, from the files beside the program or in `/boot/source`, and has p4db's commands: breakpoints at a line or a function, step by line, step into and out of a function, the call stack, variables, memory and registers.
* The program keeps the console, or gets a window of its own, so its output and the debugger's don't mix.
* The program's worker is looked at by a small part that the kernel loads with the program: it reads and writes memory and registers when the kernel asks. The package `lib/particleman/debug` has the kernel's calls for that.
* It needs two free workers. Mini programs, drivers and the kernel run on core 0, which the debugger needs to keep running, so they aren't debugged this way: psim is the place for them.
* Not built: VS Code debugging a program on the board through the same kernel calls ([missing.md](ParticleMan/missing.md#debugging)).

**How a program is stopped** (AT 6b.3, built 30 December 2026; [kernel.md, 6.7](ParticleMan/kernel.md#67-debugging-a-program)). It needs no new hardware and no new bitstream.

* **A breakpoint** is a `TRAP` in place of an instruction. It puts its address in R14, which holds a function's own return address. In a debug build, R14 isn't in use where a line starts, nor where a function returns to: tried with 170 programs, 400,000 times.
* **One instruction** (`stepi`): the debugger knows every register of a stopped program. It works out jumps and branches by itself (`lib/particleman/step`). Any other instruction runs with a `JMP Rx, Rx` after it, where Rx is a register that the instruction has nothing to do with, and which gets its own value back. Checked against psim on 960,000 instructions.
* **A program that runs** is stopped at its next line: breakpoints are put in while it runs.
* The plan before was a branch to itself, found by its `EPC`. No instruction reads `EPC`, so that couldn't work.

**To decide when each part starts:** the debug section's format; what an optimised program shows (the compiler keeps locals in registers, and moves small functions into their callers); the kernel's calls.

---

## 9. Plan of action

Each phase ends with something that runs and is tested.

| Phase | Work | Done when |
|---|---|---|
| 0 | **Agree.** **Done** (17 December 2026): AT-709 to AT-723 answered | No open question blocks phase 1 |
| 1 | **Small language changes.** **Done** (27 December 2026): `++` and `--`; a lighter syntax for channels (4.9); enums that name a type; global strings; package `init` and `teardown`; `defer`; a type's own `destroy` (AT-738). In both compilers, the language server and the guide | Tests for each in `apps/act`, passing in both `make compiler-tests` and `make llvm-tests`; `apps/bench`'s assembly unchanged |
| 2 | **`Err` and tuples.** **Done** (28 December 2026). Tuples of any size (4.8); `onerror` (4.5); the type, kinds and subtypes, their fields, the descriptors, both back ends | Tests for each rule; the `particleman` package unchanged (it moves to `Err` in phase 6: AT-770) |
| 2b | **Debugging, part 1: LLDB** (8.3). **Done** (28 December 2026) | A test that runs LLDB on a program passes; no gap of 8.3's first row is left |
| 3 | **Generics.** **Done** (29 December 2026). Template functions, then generic types, iterators, interfaces and the type switch; `u64` and `s64` on Particle | road_to_generics' tests, plus `Map` and `List` instantiated for several types and walked by `for`, on both targets |
| 4 | **The command and the tests.** **Done** (29 December 2026). Subcommands in the Dart `action` (8.1); `action test` and the `testing` package (8.2) | `action test` runs a package's tests on the host and in psim |
| 5 | **The libraries, on POSIX.** **Done** (30 December 2026). `os` (POSIX) and `io`, then `strings`, `fmt`, `scan`, `regex`, `collections`, `path`, `flag`, `glob`, `json`, `sha256`, each with its tests | Every package's tests pass with `--target llvm` |
| 6 | **The libraries, on ParticleMan.** **Done** (30 December 2026). The `particleman` build OS; `os_particleman.act`; the first weak areas fixed (file times, truncation, standard error, quotes) | Every package's tests pass in psim under ParticleMan |
| 6b | **Debugging, parts 2 and 3** (8.3). **Done** (30 December 2026): Action source in p4db; then `debug`, the debugger program in ParticleMan. | A program is stopped at a line, stepped, and its variables shown, in psim and on the Pano; programs without debug information unchanged |
| 7 | **`pasm_lint`, then `pasm`.** **Done** (31 December 2026) | `make test-port-pasm-lint` and `make test-port-pasm` pass, on the host and under ParticleMan |
| 7b | **Texts with values** (7.7). **Done** (31 December 2026): the chain `fmt.to(w).put(...)` and `$"x={x:8}"` (AT-785 to AT-788). It comes before `psim` and the compiler, which print a lot. | Their tests pass on both targets; every other program compiles to the same code |
| 8 | **`psim`,** in five steps (7.3): one core (AT 8.1), clusters (8.2), the computer's side (8.3), the debugger (8.4), `debug` with the same code (8.5) | `make test-port-psim` passes on the host; the compiler tests run in psim under ParticleMan |
| 9 | **`pbuild` and `action build`.** The `build` package, `pbuild` as an Action program on it, `action build`; `llbuild` calls `action build --target llvm`. **Dynamic libraries in `action_llvm`** (`import "path" dynamic;` on macOS and Linux), with the start and the end of 4.6 | Every make target gives the same files through both; a program and a library built on the Mac, the library starting at its first call |
| 10 | **The compiler.** Front end, Particle back end, modules; the bootstrap | `make test-port-action` passes, and the compiler builds itself on the host and under ParticleMan (psim, with large workers) |
| 11 | **Later, one at a time.** The LLVM back end in Action (then the Dart tools can retire); the language servers; `action fmt` and `action doc`; the tools on the board | By need |

Phases 1 to 3 are language work in the Dart compilers, and can overlap with the libraries of phase 5 as each feature lands.

---

## 10. How the working rules apply

* **Branches.** Language and tool code goes on the `particleman` branch and is merged into `main` when its tests pass. This document and its changes go on `main`.
* **The compiler and pasm build the speed line's benchmarks** (rule 2). Every language change leaves a program that doesn't use it compiled byte for byte as before, checked on `apps/bench`. The `particleman` build OS changes nothing for a build without `--type`.
* **psim** (rule 1): the Action psim is a new program beside the Dart one, which stays the speed line's reference. Nothing in the Dart psim changes for this road.
* **Make targets** go in `make/particleman.mk`.

---

## 11. Decisions and open questions

### Decided (17 December 2026)

| # | Decision |
|---|---|
| AT-709 | Two packages, `os` (the platform's calls) and `io` (built on it) |
| AT-710 | `++` and `--` are statements, postfix only |
| AT-711 | Error kinds are declared with `error` and build on each other by embedding; an `Err` is four words, its kind and 12 bytes of fields, with no heap (4.2) |
| AT-712 | No shorthand for passing an error on |
| AT-713 | `defer`, block scope; `onerror` runs only when the function returns a failed `Err` (4.5) |
| AT-714 | An enum's name is a type alias of its integer type; `enum Mode : u8`, `Mode.IDLE`, `Mode.name(v)`, and a warning for a `switch` that misses members |
| AT-715 | Generic types, instantiated by name, as well as template functions |
| AT-716 | A syntax tree is written with interfaces and a type switch, `default` required: `switch (x.kind)` with `case T name:`, the same for interfaces and `Err`, and `x.kind == T` in an `if` (4.7) |
| AT-717 | `u64` and `s64` in the Particle back end, with runtime routines |
| AT-718 | A small C file for `stat` and directory entries on POSIX |
| AT-719 | Subcommands, keeping today's options and tools |
| AT-720 | Tests in Go's style (8.2) |
| AT-721 | A small `regex` package |
| AT-722 | `pasm_lint`, `pasm`, `psim`, then `pbuild` and `action build` together, the compiler, then the language servers; `pbuild` stays a tool of its own (7.4) |
| AT-723 | Tuples of any size: values past the fourth come back on the caller's stack (4.8) |
| AT-724 | (26 December 2026) Compound assignment is only for numbers, on both sides; on a `bool`, only `&=`, `\|=` and `^=` work |
| AT-725 | (26 December 2026) `@T c` declares a channel end that receives, `T@ c` one that sends; `x = @c;` receives and `c @= x;` sends (4.9) |
| AT-726 | (26 December 2026) The character is `@` |
| AT-727 | (26 December 2026) `chan` stays the word for a whole channel, without `< >`: `(T@ a, @T b) = chan.create();`, `chan.input(n)`, `chan.output(n)`, and `chan T a, b;` in a network |
| AT-728 | (26 December 2026) Before AT 1.2, and the old syntax goes |
| AT-729 | (26 December 2026) Two enums may have a member of the same name: it is then written with its enum, and is an error on its own (4.3) |
| AT-730 | (26 December 2026) Any other constant declared twice (two `const`s, or a `const` and an enum's member) is an error |
| AT-731 | (26 December 2026) `g = "text";` into a heap string, a variable or a record's field, makes a new heap string and copies the text, as an element of a `ref string` array does. The old string is not freed. A heap array given an array that is not on the heap is an error |
| AT-732 | (26 December 2026) A library's start is designed now, in AT 1.3, so its global heap strings can have starting values; package `init` (AT 1.4) uses it too |
| AT-733 | (26 December 2026) A library's start code runs at the first call of any of its functions: its dispatcher sees to it, so programs already built, the loaders and the kernel need nothing. It is the rule for every platform, also for libraries that a program may one day load itself |
| AT-734 | (26 December 2026) A library is told that it ends before it is freed, and destroys its heap strings with starting values. Core 0's kernel does this, with the index `PmLibEnd`; a program compiled with its packages in it, and a library on a worker, go with their heap and need no end |
| AT-735 | (27 December 2026) A package's `init` is `void init()`, with no parameters and no `pub`, in every program, also one without packages. Calling it is an error. With parameters it is an ordinary function |
| AT-736 | (27 December 2026) A dynamic library's `init` may not call the OS, nor another dynamic library; the compiler follows the calls and reports one. A program's and a mini program's may |
| AT-737 | (27 December 2026) A package may also have `void teardown()` (the user's name for it), with the rules of `init`: it runs before a library is freed and when a mini program's `ModuleMain` returns, in the opposite order. Not in an ordinary program, nor when a mini program is stopped or calls `exit()` |
| AT-738 | (27 December 2026) A type may have its own `void T.destroy()`: `x.destroy()` runs it first and then frees `x`. A type without one works as before |
| AT-739 | (27 December 2026) The parts of a statement are worked out from left to right, the left side of `=` first, as in Java, C# and Dart, in both compilers. An array element is found last, so a right side may give the array a new size |
| AT-740 | (27 December 2026) Error kinds are compared by a number made from the kind's full name, not by the descriptor's address, so they are the same in a program and in its dynamic libraries. The compiler reports two kinds with the same number |
| AT-741 | (27 December 2026) A call that drops an `Err` is an error; `_ = f.close();` or `(n, _) = ...` drops it on purpose |
| AT-742 | (28 December 2026) Debugging: LLDB right after phase 2; Particle and ParticleMan after phase 6, before the tools are ported (phases 2b and 6b) |
| AT-743 | (28 December 2026) On Particle a debugger of our own, at the command line and in VS Code, and also as a program in ParticleMan, for resident development. LLDB is for programs built with `action_llvm` |
| AT-744 | (28 December 2026) A result of a small type (`u8`, `s8`, `u16`, `s16`) keeps its low bits, as a variable and a parameter do; it costs two instructions, only where the value may not fit |
| AT-745 | (28 December 2026) The fields of an `Err` are read-only: they are given once, in `make` |
| AT-746 | (28 December 2026) A reference that came with an `Err` is there once the error is tested and is none; the compiler checks it in the function called too, and `exists()` is needed only where that doesn't hold |
| AT-747 | (29 December 2026) `pub`, `static` and `inline` come before a template's brackets: `pub inline [T] T max(T left, T right)` |
| AT-748 | (29 December 2026) A template's type is never an array: it is a number, `bool`, `string`, an enum, a user-defined type or a function type, or an alias of one |
| AT-749 | (29 December 2026) A `for` loop may have a step after a second `:`, and a `-` written there counts down: `15..4: -3`. A range has its low end and never its high end, in both directions, so a loop down starts one step below the high end |
| AT-750 | (29 December 2026) A step is more than 0: a constant that isn't is an error, and a variable is checked once, before the loop |
| AT-751 | (29 December 2026) Values are compared and hashed with the methods `a.equals(b)` and `a.hash()`, on everything, as in Java: built in for numbers, `bool` and enums; `string` has them in `lib/string.act`; a user-defined type declares its own |
| AT-752 | (29 December 2026) In a template or a generic type, `ref T` is plain `T` when `T` is a number, a `bool`, an enum or a function type |
| AT-753 | (29 December 2026) A method of a generic type is checked, and makes code, only when something uses it |
| AT-754 | (29 December 2026) A loop over a container is `for (T x : a)`, and with the index or the key `for (K k, T x : a)` |
| AT-755 | (29 December 2026) A type that `for` can walk has the methods `iterBegin()`, `iterNext(at)` and `iterValue(at)`, and `iterKey(at)` for the key; the loop keeps the place |
| AT-756 | (29 December 2026) The loop variable is as a parameter: a number is a copy, a value of a user-defined type a reference to the item; it can't be given another value |
| AT-757 | (29 December 2026) The container can't be destroyed, resized or replaced by name inside its loop; its methods may change it, with no check at run time |
| AT-758 | (29 December 2026) A type doesn't say that it fits an interface: any type with the methods and fields fits, checked where a value is given to the interface; the error names what is missing |
| AT-759 | (29 December 2026) An interface can be made of others, by naming them in it: `interface File { Reader; Writer; void close(); }`; its values can be given to each of them |
| AT-760 | (29 December 2026) `pub` is never written in an interface: whoever can use it can use everything in it, and `pub interface` says whether other packages can |
| AT-761 | (29 December 2026) The name in `case Binary b:` borrows the value: it can be used and changed, but not destroyed, kept or returned, and the value stays where it is in that case |
| AT-762 | (29 December 2026) `x.as(T)` gives a value of an interface as its own type, and stops the program when it has another; given to a variable, it takes the value out of `x` |
| AT-763 | (29 December 2026) Labels of a `switch` that stand together, `case 3: case 4:`, share the statements after them, as in C, Java and Dart; a case that does nothing is `case 3: break;` |
| AT-764 | (29 December 2026) Until phase 9, `action build` and `action run` do their work in the Dart `action` itself, for both targets; `pbuild` and `llbuild` stay as they are |
| AT-765 | (29 December 2026) The libraries work on bare Particle too: `os_bare.act` has the console, and everything else gives `os.Unsupported`, so every package compiles there and its tests that need no files run in psim |
| AT-766 | (29 December 2026) `os.open` gives a `File` on the heap, and so does `os.openDir` a `Dir`: `destroy` closes and frees it, and a buffered reader or writer can keep it |
| AT-767 | (29 December 2026) A list sorts in two ways: `sort()` by the items' own `compare`, which is built in for numbers as `equals` and `hash` are, and `sortBy(before)` with a function. For that, a template and a generic type's method can have a parameter of a function type with `T` in it |
| AT-768 | (30 December 2026) A program has a second output, for its messages: they go to the console or the program's window even when its output goes to a file or a pipe. In the shell, `err>` sends them to a file (not `2>`: ParticleMan is inspired by Unix, not a copy, and a name is clear where it can be), and `os.runWith` can give a child a file for them |
| AT-769 | (30 December 2026) `action test --exec <command>` runs each test program with a command. For ParticleMan, a script of this repository boots it in psim and runs the program; `action` itself knows nothing of ParticleMan's set-up |
| AT-770 | (30 December 2026) The `particleman` package gives an `Err`, not a number, and every program that calls it changes now. The kinds are `os`'s, so `os` comes to ParticleMan first |
| AT-771 | (30 December 2026) `all> file`, `all>> file` and `a all\| b` in the shell send a command's output and its messages to the same place. Unix writes `> file 2>&1` |
| AT-772 | (30 December 2026) What a program run by another prints goes where the other's goes, output and messages, unless it gets files of its own. When the other ends first, the rest goes to the console |
| AT-773 | (30 December 2026) A program that can be debugged by line is built with `--debug`: with debug information and without optimisations, so each variable has one place. Normal builds don't change |
| AT-774 | (30 December 2026) The commands of p4db and of `debug` are words with short forms: `step`, `next`, `out`, `continue`, `break qsort.act:12`, `print x`, `locals`, `calls`, `list`. One instruction is `stepi`. Without debug information p4db stays as it was. (AT 6b.3: in `debug`, `break 0xADDRESS` is only for where a line starts) |
| AT-775 | (30 December 2026) In ParticleMan, a program that is debugged prints and reads its keys in a window of its own when ThinServer has one. Else, and with `debug --console`, it has the console while it runs, and the debugger while it is stopped |
| AT-776 | Withdrawn (30 December 2026): whether `debug` can do without `stepi`. It has it, with no change to the hardware |
| AT-780 | (30 December 2026) A program that has already had a fault is run again under `debug`, and stops at the fault. Keeping faulted programs is on the list of missing features ([missing.md](ParticleMan/missing.md#debugging)) |
| AT-781 | (31 December 2026) The tools in Action are programs in `apps/action_tools`, and their work is in packages in `lib/tools`. Host programs are built in `build/action_tools`, and on ParticleMan they are in `/boot/prog` |
| AT-782 | (31 December 2026) `pasm_lint` and `pasm` match text with functions written by hand, in a package they share, not with `regex` |
| AT-783 | (31 December 2026) A function can give a `string` that isn't on the heap, when it stays for as long as the program runs: a literal, a string constant, or a row of a table of them. The caller can read it, not change it |
| AT-784 | (31 December 2026) `T.create(...)` takes a value for a heap string or heap array field. A heap value moves into the field, and a string that isn't on the heap is copied, as with `=` |
| AT-785 | (31 December 2026) Text is written by a chain of calls, `fmt.to(w).put("x=").put(x)`, with one `put` for every type, and by `$"x={x:8}"`, which the compiler makes such a chain of. The `$` is needed. There is no `fmt.format(text, ...)`, and Action functions keep a fixed number of arguments (7.7) |
| AT-786 | (31 December 2026) That is built after phase 7, before `psim` |
| AT-787 | (31 December 2026) An interface can have methods with a body, written after it. Two interfaces with the same methods and fields can stand in for each other |
| AT-788 | (31 December 2026) What a method gives back, when that is `this`, can be used at once, and not kept or destroyed |
| AT-789 | (31 December 2026) ParticleMan's tests use the psim in Action when nothing else is said; the compiler's and the hardware's tests stay on the Dart one (7.3) |
| AT-790 | (1 January 2027) `inspect.View` takes an optional `SourceReader` interface so `debug` supplies its `--source`, program directory, and `/boot/source` search order while `p4db` reads paths directly (7.3) |
| AT-791 | (1 January 2027) Phase 9 order: first `lib/tools/build` and Action `pbuild` (9.1), then `action.json` builds (9.2), then dynamic libraries in `action_llvm` (9.3) |
| AT-792 | (1 January 2027) On POSIX, Action `pbuild` prefers `build/action_tools/` (`pasm_lint`, `pasm`, `psim`) when present and falls back to `build/tools/`; uses `build/tools/action` for `.act` until Phase 10. Dart tools are deprecated once working Action replacements exist, and removed a month or two after all are replaced |
| AT-793 | (1 January 2027) Port today's `pbuild` flags and checks first in `lib/tools/build` (9.1), then add `action.json` `build`/`configs`/`tasks`/`targets` to the same package (9.2) |
