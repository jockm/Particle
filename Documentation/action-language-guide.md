# The Action Programming Language

**Tutorial · User Guide · Reference**

Action is a small systems language. It is built for work close to the hardware: memory-mapped I/O, hardware FIFOs, trap handlers, inline assembly and cooperative multitasking. It also provides bounds-checked arrays, methods attached to types, multiple return values, errors as values, interfaces, generic types, compile-time assertions and ownership-checked heap allocation. Action has **no pointers**: instances of user-defined types and arrays are passed by reference automatically.

There are two compilers. `action` generates assembly for the **Particle** processor, and `action_llvm` generates LLVM IR, which `clang` turns into a program for your computer (see [2.10](#210-building-for-your-computer-llvm)). Unless a section says otherwise, the parts of this guide about generated code, the runtime and the tools describe the Particle target.

This document has three parts:

1. **Tutorial**: a guided tour, from "hello" to tasks.
2. **User Guide**: building and running programs, organizing projects, the generated code and the runtime.
3. **Reference**: the complete language definition, plus known limitations.

---

## Contents

- [Part 1: Tutorial](#part-1-tutorial)
  - [1.1 Your first program](#11-your-first-program)
  - [1.2 Variables and types](#12-variables-and-types)
  - [1.3 Control flow](#13-control-flow)
  - [1.4 Functions](#14-functions)
  - [1.5 Arrays and strings](#15-arrays-and-strings)
  - [1.6 User-defined types and methods](#16-user-defined-types-and-methods)
  - [1.7 Multiple return values](#17-multiple-return-values)
  - [1.8 Constants, enums and compile-time checks](#18-constants-enums-and-compile-time-checks)
  - [1.9 Talking to hardware](#19-talking-to-hardware)
  - [1.10 Heap memory and ownership](#110-heap-memory-and-ownership)
  - [1.11 Cooperative tasks](#111-cooperative-tasks)
- [Part 2: User Guide](#part-2-user-guide)
  - [2.1 Building and running programs](#21-building-and-running-programs)
  - [2.2 Multi-file projects](#22-multi-file-projects)
  - [2.3 Bounds and reference checking](#23-bounds-and-reference-checking)
  - [2.4 Understanding the output](#24-understanding-the-output)
  - [2.5 The runtime support files](#25-the-runtime-support-files)
  - [2.6 Calling convention and inline assembly](#26-calling-convention-and-inline-assembly)
  - [2.7 Running in the simulator](#27-running-in-the-simulator)
  - [2.8 Error messages](#28-error-messages)
  - [2.9 Editor support](#29-editor-support)
  - [2.10 Building for your computer (LLVM)](#210-building-for-your-computer-llvm)
  - [2.11 Code for both targets](#211-code-for-both-targets)
  - [2.12 Packages](#212-packages)
  - [2.13 Tests](#213-tests)
  - [2.14 The standard library](#214-the-standard-library)
- [Part 3: Reference](#part-3-reference)
  - [3.1 Lexical structure](#31-lexical-structure)
  - [3.2 Modules and imports](#32-modules-and-imports)
  - [3.3 Types](#33-types)
  - [3.4 Declarations](#34-declarations)
  - [3.5 Expressions and operators](#35-expressions-and-operators)
  - [3.6 Statements](#36-statements)
  - [3.7 Functions](#37-functions)
  - [3.8 User-defined types](#38-user-defined-types)
  - [3.9 Arrays, strings and slices](#39-arrays-strings-and-slices)
  - [3.10 Heap allocation and ownership](#310-heap-allocation-and-ownership)
  - [3.11 Tasks](#311-tasks)
  - [3.12 Hardware intrinsics and traps](#312-hardware-intrinsics-and-traps)
  - [3.13 Compile-time evaluation](#313-compile-time-evaluation)
  - [3.14 Keywords](#314-keywords)
  - [3.15 Known limitations and pitfalls](#315-known-limitations-and-pitfalls)
  - [3.16 Channels](#316-channels)
  - [3.17 Errors](#317-errors)
  - [3.18 Templates](#318-templates)
  - [3.19 Generic types](#319-generic-types)
  - [3.20 Loops over arrays and other containers](#320-loops-over-arrays-and-other-containers)
  - [3.21 Interfaces](#321-interfaces)
  - [3.22 The type switch](#322-the-type-switch)

---

# Part 1: Tutorial

## 1.1 Your first program

Action programs start at `main`, after the startup code has set up the stack. On bare metal there is nowhere to "return to", so when `main` finishes, the processor sits in a halt loop.

Save this as `hello.act`:

```c
// hello.act: write a greeting to a memory-mapped UART
u8 UART_TX @ 0x40000000;      // a variable bound to a hardware address

void main() {
    string msg[16] = "Hello, Particle";
    for (u32 i : 0..msg.len) {
        UART_TX = msg[i];
    }
}
```

Compile it with the compiler directly:

```sh
build/tools/action hello.act          
```

This writes Particle assembly to `build/hello.asm`. To get a binary you assemble it with `pasm`, which needs the runtime support files (see [2.5](#25-the-runtime-support-files)). 

The `pbuild` script does all of this in one step:

```sh
./pbuild hello.act 
```

and places the `hello.asm` file in the `build/` directory. It can also run the result in the simulator (see [2.1](#21-building-and-running-programs)):

```sh
./pbuild hello.act --sim           
```

The example already shows several features:

- `u8 UART_TX @ 0x40000000;` declares a variable that **lives at a fixed address**, so writing to it writes to the device.
- `string msg[16]` is a 16-byte string buffer, initialized from a literal.
- `for (u32 i : 0..msg.len)` is a **range loop**. It counts from 0 up to, but not including, `msg.len`.
- `msg[i]` is **bounds-checked** at run time by default.

## 1.2 Variables and types

Action has six integer types, `bool`, a string type and `void`:

| Type | Size | Range |
|------|------|-------|
| `u8`  | 1 byte  | 0 … 255 |
| `s8`  | 1 byte  | −128 … 127 |
| `u16` | 2 bytes | 0 … 65 535 |
| `s16` | 2 bytes | −32 768 … 32 767 |
| `u32` | 4 bytes | 0 … 4 294 967 295 |
| `s32` | 4 bytes | −2 147 483 648 … 2 147 483 647 |
| `u64` | 8 bytes | 0 … 18 446 744 073 709 551 615 |
| `s64` | 8 bytes | −9 223 372 036 854 775 808 … 9 223 372 036 854 775 807 |
| `bool` | 1 byte  | 0 (`false`) or 1 (`true`) |
| `string` | 1 byte per character | null-terminated character buffer |

```c
void main() {
    u32 count = 10;
    s16 delta = -3;
    u8  ch = 'A';           // character literals are integers (65)
    u32 mask = 0xFF00;      // hex literals use a lowercase 0x

    count = count + delta;
    count += 1;             // compound assignment
    count %= 4;             // every arithmetic operator has one
    count++;                // the same as count += 1;
    count--;                // and as count -= 1;
}
```

`true` and `false` are built-in constants, 1 and 0. A `bool` always holds 0 or 1: storing any other constant in one is an error, and a value of another type is stored as 1 if it is non-zero and 0 if it is zero:

```c
bool ready = false;
u32 flags = 0x40;
bool any = flags;       // stored as 1
bool big = flags > 10;  // comparisons already give 0 or 1
bool bad = 2;           // error: the constant 2 does not fit in bool
```

Numbers are written in decimal, hexadecimal (`0xFF`) or binary (`0b1010`), with `_` allowed between digits: `1_000_000`, `0b1010_0101`. A value is converted to another type with **`T(x)`**: `u8(x)` keeps the low byte, `s32(x)` reads the same bits as signed, and `bool(x)` is 1 when `x` is non-zero. A constant must fit the type it is converted to, so `u8(300)` is an error.

There is also floating point: `f32`, and with the LLVM compiler `f64`; see [2.10](#210-building-for-your-computer-llvm).

Arithmetic is done in 32 bits, or in 64 when one of the operands is a `u64` or an `s64`. Narrow values are zero-extended (unsigned) or sign-extended (signed) when loaded, and truncated when stored. Division, remainder, right shift and comparisons are **signed** when an operand has a signed type (see [3.5](#35-expressions-and-operators)).

A local variable declared without a value starts at **zero**. Locals are **block-scoped**, as in Go: a variable can be used from its declaration to the end of the `{ }` block that declares it, and a variable in an inner block may reuse a name from outside, which it hides until the block ends:

```c
void main() {
    u32 x = 1;
    if (x == 1) {
        u8 x = 200;         // a different x, only in this block
        x += 1;
    }
    // x is 1 here
    for (u32 i : 0..3) {
        u32 t;              // zero on every pass of the loop
        t += i;
    }
    // neither i nor t can be used here
}
```

Action has **no pointers**. There is no `*`, `&` or `->` for addresses. Instances of user-defined types and arrays are passed to functions by reference automatically, and heap allocations are handled through references (see [1.6](#16-user-defined-types-and-methods) and [1.10](#110-heap-memory-and-ownership)).

## 1.3 Control flow

```c
u32 classify(u32 n) {
    if (n == 0) {
        return 0;
    } else if (n < 10) {
        return 1;
    } else {
        return 2;
    }
}

void main() {
    u32 i = 0;
    while (i < 100) {
        i += 1;
        if (i == 42) break;
        if (i % 2 == 0) continue;   // skip to the next iteration
    }

    for (u32 k : 0..8) {        // k = 0, 1, ..., 7
        // ...
    }

    switch (i) {
        case 1:
            i = 10;             // each case ends here: no break needed
        case 0x2A:
            i = 20;
            continue;           // fall through into the next case
        default:
            i = 0;
    }
}
```

A few things to know:

- A range has its low end and **not its high end**: `0..8` is 0 to 7. Both ends are evaluated once, before the first iteration.
- `for` counts up by 1. A second `:` gives another step, and a minus sign there counts **down**:

  ```c
  void main() {
      u32 a[5];
      for (u32 i : 0..10: 2) { }          // 0, 2, 4, 6, 8
      for (u32 i : a.len..0: -1) { }      // 4, 3, 2, 1, 0: every index of a, backwards
  }
  ```

  The high end isn't one of the numbers in that direction either, so `a.len..0: -1` starts at the last index.
- `for` also walks an array itself, or a string, or a type that says how it is walked (see [3.20](#320-loops-over-arrays-and-other-containers)):

  ```c
  void main() {
      u32 a[3] = {4, 5, 6};
      u32 total = 0;
      for (u32 x : a) total += x;             // each value
      for (u32 i, u32 x : a) a[i] = x * 2;    // each index and its value
  }
  ```
- Each `case` ends with an **implicit `break`**. To fall through into the next case, end the case with `continue`. `break` still leaves the `switch` early.
- Labels that stand together share the statements after them: `case 3: case 4: work();`. A case that does nothing is written `case 3: break;`.
- `continue` in a loop goes to the next iteration. Directly inside a `switch` case (even one inside a loop) it means "fall through". `continue` in the last case simply leaves the `switch`.
- `case` labels can be any integer constant: a literal, a character, a `const`, an `enum` member, or a constant expression.

## 1.4 Functions

```c
type Counter {
    u32 value;
}

u32 add(u32 a, u32 b) {
    return a + b;
}

void reset(Counter c) {     // c refers to the caller's Counter
    c.value = 0;
}

void main() {
    u32 total = add(2, 3);
    Counter k;
    k.value = total;
    reset(k);               // k.value is now 0
}
```

Functions may be declared before they are defined, using a prototype:

```c
u32 add(u32 a, u32 b);
```

The first four argument slots travel in registers R1–R4, and any further arguments go on the stack, so there is no fixed limit on parameters (see [2.6](#26-calling-convention-and-inline-assembly)).

**Inline functions** are expanded at each call site instead of being called. They may declare local variables:

```c
inline u32 twice(u32 v) {
    u32 r = v * 2;
    return r;
}
```

**Function types** let you store and call functions indirectly:

```c
type BinOp = fn(u32, u32) -> u32;

u32 add(u32 a, u32 b) { return a + b; }
u32 mul(u32 a, u32 b) { return a * b; }

u32 apply(BinOp op, u32 x, u32 y) { return op(x, y); }

void main() {
    BinOp f = add;          // signature is checked at compile time
    u32 r = apply(f, 6, 7);
    f = mul;
    r = f(6, 7);

    BinOp table[2] = {add, mul};
    r = table[1](6, 7);     // through an element of an array
}
```

A **lambda** is a function written where a function value is needed. It looks like a function type, with parameter names and a body:

```c
void main() {
    const u32 LIMIT = 10;
    BinOp sub = fn(u32 a, u32 b) -> u32 { return a - b; };
    u32 r = apply(fn(u32 a, u32 b) -> u32 { return a * b + LIMIT; }, 6, 7);

    BinOp power = fn pow(u32 b, u32 e) -> u32 {   // a name lets it call itself
        if (e == 0) return 1;
        return b * pow(b, e - 1);
    };
}
```

A lambda uses its parameters, its own locals, the globals, and the constants of the function it is written in, but not that function's variables: pass them as parameters.

A function whose result type is not `void` must end with a `return` on every path; running off the end is a compile error. A call gives exactly as many arguments as the function has parameters, and the call of a `void` function has no value to use.

**Overloading:** several functions may have the same name when their parameter types differ. A call uses the one that fits its arguments:

```c
u32 twice(u32 x) { return x * 2; }
u32 twice(u8 x)  { return x * 3; }
s32 twice(s32 x) { return x * 4; }

void main() {
    u8 small = 4;
    u32 a = twice(small);   // twice(u8)
    s32 b = twice(10);      // 10 fits every version: a constant counts as s32
    u32 c = twice(u32(10)); // a conversion says which
}
```

See [3.7](#37-functions) for how the version is chosen.

**Templates:** when the code is the same for every type, write it once, with a name in place of the type, and say which functions you want of it:

```c
[T] T larger(T left, T right) {
    if (left > right) return left;
    return right;
}

type largerByte = [T = u8] T larger(T, T);
type largerSigned = [T = s32] T larger(T, T);

void main() {
    u8 a = largerByte(7, 200);
    s32 b = largerSigned(-5, 3);
}
```

A type can be written once in the same way, with its methods: a list or a map of anything. See [3.18](#318-templates) and [3.19](#319-generic-types).

## 1.5 Arrays and strings

Fixed-size arrays can have one or more dimensions:

```c
void main() {
    u32 values[8];
    u8  grid[4][4];

    values[3] = 99;
    grid[1][2] = 7;

    u32 n = values.len;      // 8, known at compile time
}
```

An out-of-range index raises **trap 15** at run time, unless you compile with bounds checking off.

An array can be given its values in braces. Elements not given are zero, and an array of more dimensions takes a brace list per row:

```c
u8 grid[2][3] = {{1, 2, 3}, {4}};       // grid[1][1] and grid[1][2] are 0
const u16 SQUARES[4] = {0, 1, 4, 9};    // a constant table: it cannot be changed
string names[3][8] = {"ann", "bob"};    // names[2] is empty
```

Arrays are not assigned or compared as a whole: copy and compare their elements.

A function can accept an array of **any length** through an **open array parameter**, written `T name[]`. The array's length travels with it:

```c
u32 sum(u32 data[]) {
    u32 total = 0;
    for (u32 i : 0..data.len) {
        total += data[i];
    }
    return total;
}

void main() {
    u32 a[10];
    u32 all  = sum(a);          // whole array
    u32 part = sum(a[2..5]);    // elements 2, 3, 4
    u32 head = sum(a[..3]);     // elements 0, 1, 2
    u32 tail = sum(a[7..]);     // elements 7, 8, 9
}
```

**Slices** (`a[start..end]`) can only be used as arguments to open-array parameters.

An open array parameter can have more dimensions, `T m[][]`: each length travels with it, and `m.len` and `m[0].len` give them. A row, `m[i]`, can be passed on to a `T row[]` parameter.

```c
u32 total(u32 m[][]) {
    u32 t = 0;
    for (u32 i : 0..m.len) {
        for (u32 j : 0..m[i].len) {
            t += m[i][j];
        }
    }
    return t;
}
```

A function can also hand a heap array (or heap string) it made to its caller: its result type is written `T[]`, as in `u32[] range(u32 n)`.

**Strings** are byte buffers with a fixed capacity:

```c
void main() {
    string name[32] = "Particle";
    u32 length = name.len;        // 8: scans to the null terminator
    u32 room   = name.capacity;   // 32
    name[0] = 'p';
}
```

The literal must fit in the capacity, and the compiler checks this. Writes to a string are bounds-checked so that the final byte stays free for the null terminator.

**A text with values in it** is written `$"..."`, with each value in braces:

```c
package main;
import "github.com/jockm/Particle/lib/std/fmt";
import "github.com/jockm/Particle/lib/std/io";

void main() {
    u32 x = 48879;
    string name[8] = "ann";
    io.out.put($"x={x}, in hexadecimal {x:x8}, name={name:6}|\n");
    // x=48879, in hexadecimal 0000beef, name=ann   |

    string line[32] = $"{name}: {x + 1}";       // a buffer
    string text[] = $"{name}: {x + 1}";         // on the heap: destroy it
    text.destroy();
}
```

What comes after the colon says how the value is written. [2.14](#fmt) has the list.

Strings are not compared with `==`. `lib/string.act` gives the `string` type its methods: `s.copy(src)`, `s.concat(src)`, `s.compare(other)`, `s.equals(other)`, `s.find(ch)` and `s.hash()`. The comparisons are also static functions of `string`: `string.compare(a, b)` and `string.equals(a, b)`. Bring it in with `import "lib/string.act";` (a program made of packages has it already, see [2.12](#212-packages)).

## 1.6 User-defined types and methods

In Action, a type is a collection of fields, much like what other languages call a structure. Declare one with `type`:

```c
type Point {
    s32 x;
    s32 y;
}
```

Attach a **method** by writing `TypeName.method`. Inside the method, the receiver is called `this`:

```c
void Point.move(s32 dx, s32 dy) {
    this.x += dx;
    this.y += dy;
}

s32 Point.manhattan() {
    s32 ax = this.x;
    s32 ay = this.y;
    if (ax < 0) ax = -ax;
    if (ay < 0) ay = -ay;
    return ax + ay;
}

void main() {
    Point p;
    p.x = 3;
    p.y = -4;
    p.move(1, 1);
    s32 d = p.manhattan();
}
```

Values of user-defined types are **passed by reference automatically**. A function that receives a `Point` sees, and can change, the caller's `Point`.

A type can also hold **constants** and **static functions**, which belong to the type rather than to a value of it. A constant is written in the type's body and used as `Type.NAME`; a static function is declared with `static`, has no `this`, and is called on the type:

```c
type Temperature {
    s32 celsius;
    const s32 FREEZING = 0;
    const s32 BOILING = 100;
};

static s32 Temperature.toFahrenheit(s32 c) {
    return c * 9 / 5 + 32;
}

void main() {
    s32 f = Temperature.toFahrenheit(Temperature.BOILING);   // 212
}
```

The standard library's `Integer` type works this way: `Integer.MAX_U8`, `Integer.min(a, b)` (see [2.5](#25-the-runtime-support-files)).

A variable of a user-defined type is either **stored in place** or a **reference**:

- `Point p;` with nothing assigned to it is **stored on the stack** (or in the data section, for a global).
- `Point r = Point.create();` is a **reference** to a `Point` on the heap (see [1.10](#110-heap-memory-and-ownership)). So is a variable declared `ref Point r;` (which starts empty), or one given another reference or the result of a function that returns a `Point`.

Instances are **never copied** by assignment. Assigning to a variable stored in place is a compile error, and so is making a reference point at an instance stored on the stack. To copy one value's fields into another, use `copyFrom`:

```c
Point a = {x: 3, y: -4};          // stored in place, with its fields given by name
Point b = Point.create(x: 1);     // on the heap; y is 0
a.copyFrom(b);                    // a.x is 1, a.y is 0
b.destroy();
```

Fields not named in `{...}` or `create(...)` are zero. A type that holds references (in a `ref` field, an array of references or a heap array field) cannot be copied, since the copy would be a second owner of what they refer to.

A field can hold a reference too. `ref T name;` refers to a `T` stored elsewhere, and `T name[];` refers to a heap array (see [1.10](#110-heap-memory-and-ownership)). Without `ref`, a field of a user-defined type is stored in place, inside the outer value:

```c
type Node {
    u32 value;
    ref Node next;      // a reference: a type can refer to itself this way
    u8 payload[];       // a reference to a heap array
}
```

A field can also hold a **function value** (see [1.4](#14-functions)), which is called through the field:

```c
type Handler = fn(u32) -> u32;
type Device {
    u32 port;
    Handler onRead;     // called as dev.onRead(x)
}
```

A type cannot have a field and a method of the same name.

**Embedding** places one type inside another, without a field name. The embedded type's fields and methods become available directly on the outer type:

```c
type Sprite {
    Point;          // embedded: Sprite gets x, y and move()
    u8 frame;
}

void main() {
    Sprite s;
    s.x = 10;           // promoted field
    s.move(2, 0);       // promoted method, called on the embedded Point
    s.frame = 1;
}
```

Fields are laid out in order, each **aligned to its size** (`u16` on 2 bytes, `u32` and references on 4), and a type's size is padded to its most-aligned field. So `sizeof(Sprite)` is 12, not 9.

When code should work with values of several types, an **interface** says what they have in common. Any type with those methods fits it:

```c
interface Mover { void move(s32 dx, s32 dy); }

void step(Mover it) { it.move(1, 0); }      // a Point, a Sprite, ...
```

See [3.21](#321-interfaces).

## 1.7 Multiple return values

A function can return any number of values, as a tuple:

```c
(u32, u32) divmod(u32 a, u32 b) {
    return (a / b, a % b);
}

void main() {
    (u32 q, u32 r) = divmod(17, 5);   // declare and assign: q = 3, r = 2
    (q, r) = divmod(9, 4);            // assign to existing variables
    (u32 only_q, _) = divmod(8, 3);   // '_' discards a value
}
```

There is a target for each value, and `(a, b) = ...` is the only thing that takes more than one: `u32 q = divmod(17, 5);` is an error. A record comes back as a reference, which the caller owns. The last value is often an `Err`, which says whether the function failed ([3.17](#317-errors)). The first four values come back in registers and the others on the stack, so a function with four or fewer is a little faster.

## 1.8 Constants, enums and compile-time checks

```c
const u32 BUFFER_SIZE = 64;
const u32 HALF = BUFFER_SIZE / 2;     // constant expressions are allowed

enum Mode { IDLE, RUNNING, STOPPED = 10, FAULT }   // 0, 1, 10, 11

type Header { u16 id; u16 flags; u32 length; }

verify(sizeof(Header) == 8, "Header must be 8 bytes");
verify(FAULT == 11, "enum numbering changed");
```

- `const` values and `enum` members exist only at compile time and use no memory. Each name is declared once: a second constant of the same name is an error.
- A constant can be used **anywhere a literal can**: array sizes, `case` labels, `@` addresses, trap numbers and FIFO channels.
- `verify(condition, "message")` stops compilation with your message if the condition is false. It works at the top level and inside functions.

**An enum's name is a type.** Declare what holds one of its values with it, and print a value's name with `name(v)`:

```c
enum Color : u8 { Red, Green, Blue }     // one byte; without ": u8", a u32

type Lamp { Color color; bool on; }

void show(Lamp lamp) {
    puts(Color.name(lamp.color));        // "Green"
    switch (lamp.color) {
    case Color.Red: puts("stop");
    case Color.Green: puts("go");
    }                                    // warning: no case for Blue, and no default
}
```

`Color.Red` and `Red` are the same constant. When two enums have a member of the same name, write it with its enum. See [3.4](#enums) for the rules.

**How constants get their types.** A literal, an `enum` member, a `sizeof`, or an expression made only of those is **untyped**: it takes the type of whatever it is used with, and it is an error if the value does not fit. A `const` has the type it is declared with, and its value must fit that type.

```c
u8 b = 300;            // error: the constant 300 does not fit in u8
u32 m = ~0;            // error: ~0 is -1, which does not fit in u32; write 0xFFFFFFFF
const u32 X = -1;      // error: -1 does not fit in u32
s32 x = -1;            // fine
if (x < -1) { }        // -1 takes x's type, s32, so the comparison is signed
```

Expressions made only of constants are computed exactly, without wrapping at 32 bits, so `-1 < 0` is true and `(1 << 40) >> 20` is `0x100000`. Only the result has to fit where it is used. See [3.13](#313-compile-time-evaluation) for the full rules.

```c
const u32 CMD_READ  = 1;
const u32 CMD_WRITE = 2;
const u32 SLOTS     = 16;

u32 slots[SLOTS];

void handle(u32 cmd) {
    switch (cmd) {
        case CMD_READ:  slots[0] = 1;
        case CMD_WRITE: slots[1] = 1;
    }
}
```

**Type aliases** give another name to an existing type, the way C programs use `size_t` or `time_t`:

```c
type size_t = u32;
type millis = u32;

millis elapsed(millis start, millis now) {
    return now - start;
}
```

An alias is interchangeable with its type: a `size_t` can be used anywhere a `u32` can. Aliases can name scalars, `string`, user-defined types and function types, but not arrays.

There is no preprocessor. Constants replace `#define`, `import` replaces `#include` (see [3.2](#32-modules-and-imports)), and `-D NAME=VALUE` on the command line defines a constant (see [2.1](#21-building-and-running-programs)).

## 1.9 Talking to hardware

**Memory-mapped registers and buffers** are declared with `@ address`:

```c
u32 TIMER_CTRL   @ 0x40001000;
u32 TIMER_COUNT  @ 0x40001004;
u8  FRAMEBUFFER[1024] @ 0x00080000;

void main() {
    TIMER_CTRL = 1;
    FRAMEBUFFER[0] = 0xFF;
}
```

**Hardware FIFOs** have built-in functions:

```c
void main() {
    u32 word = readFifo(1);       // blocking read from channel 1
    writeFifo(0, word + 1);       // write to channel 0

    u32 got = 0;
    u32 ok = tryReadFifo(2, got); // non-blocking: if data is waiting, got = data and ok = 1
}
```

**Memory at an address computed at run time** (in a monitor or a loader, say) is reached with built-in functions. An `@` address must be a constant; these take any value:

```c
void dump_word(u32 addr) {
    u32 w = peek32(addr);         // read the word at addr
    poke32(addr, w + 1);          // write a word
    poke16(0xF0000010, 217);      // write a halfword
    u8 b = peek8(addr + 1);       // read a byte (peek16 reads a halfword)
    poke8(addr + 3, b);           // write a byte
}

void run(u32 entry) {
    callAddr(entry);             // call the code at entry
}
```

**Trap handlers** run when a trap is taken, raised by the `trap(N)` intrinsic or by hardware (such as a misaligned access, trap 14):

```c
u32 ticks = 0;

trap(3) on_tick() {
    ticks += 1;
}

void main() {
    trap(3);                        // executes TRAP 3: on_tick runs
    asm("NOP");
    asm("LD      R1, 5\nNOP");      // \n separates lines
}
```

A trap handler has no return value and takes no arguments, and the empty `()` is required. It runs only as a trap: calling it directly is an error.

**Mbox handlers** run when another core sends an `MBOX`. The two parameters are the value sent and the number of the core that sent it:

```c
volatile u32 news = 0;

mbox(2) onNews(u32 value, u32 source) {
    news = value;                   // runs between two instructions of main
}

void main() {
    while (news == 0) { }           // volatile: read again each time
}
```

An `MBOX` can come at any moment, so a global that a handler changes and other code reads must be `volatile`. Use `mbox(N)` for an `MBOX` and `trap(N)` for a `TRAP` or a fault: the two return in different ways.

## 1.10 Heap memory and ownership

Action provides heap allocation through built-in "constructors" and checks at compile time that you do not use or free memory after you have given it away.

```c
type Point { s32 x; s32 y; }

void main() {
    u32 samples[] = u32.createArray(100); // heap array of 100 u32
    samples[0] = 42;                      // bounds-checked against the real length
    u32 n = samples.len;                  // 100, read from the array header

    samples.resize(200);                  // grow (contents preserved by the allocator)

    string line = string.create(80);      // heap string with capacity 80

    Point p = Point.create();             // a Point on the heap: p is a reference
    p.x = 5;

    samples.destroyArray();               // free
    u32 alive = samples.exists();         // 0: the reference is now empty
    line.destroy();
    p.destroy();
}
```

Every way out of a function must free what it made. `defer` keeps that in one place: its statement runs when the `{ }` block that holds it is left, wherever that happens:

```c
bool report(u32 n) {
    string line[] = string.create(80);
    defer line.destroy();                 // runs at every return below

    if (n == 0) return false;
    line[0] = 'n';
    return line.len > 0;                  // worked out first, then line is freed
}
```

Section [3.6](#36-statements) has its rules.

A heap array is always declared with `[]` (`u32 samples[]`). Giving `createArray` to a plain `u32` or to a fixed-size array is a compile error.

A reference is never 0: Action has no null. A reference that has no value yet is **empty**. Declare one with `ref` (or, for a heap array or string, just leave out its value), test it with `.exists()`, and empty it again with `.unset()`:

```c
ref Point current;              // an empty reference to a Point
u32 buf[];                      // an empty heap array

void track(Point p) {
    if (!current.exists()) {
        current = Point.create(x: p.x, y: p.y);   // give fields their values by name
    }
}
```

Two references are compared with `a.sameAs(b)`, which tells whether they refer to the same value. `==` and `!=` on references are errors, and so is comparing one with `0`.

A heap reference has exactly one owner. Assigning it to another variable **moves** it:

```c
void main() {
    u32 a[] = u32.createArray(4);
    u32 b[] = a;        // ownership moves to b
    u32 n = a.len;      // compile error: 'a' was moved to another variable and can no longer be used
}
```

The compiler follows each reference held in a function's variables along **every path** through the function, through branches and loops, and knows at each point whether it is valid, empty (emptied with `unset()`, destroyed, or never given a value) or moved. Using a reference that is not **definitely valid** is an error:

```c
type Item { u32 id; }

Item find(u32 id) {
    if (id == 0) {
        ref Item none;
        return none;            // so a call to find may give an empty reference
    }
    Item it = Item.create();
    it.id = id;
    return it;
}

void main() {
    Item a = find(7);
    a.id = 1;                   // compile error: 'a' may be empty here; check it with 'a.exists()' first
    if (a.exists()) {
        a.id = 1;               // fine: a is valid here
        a.destroy();
    }
    a.id = 2;                   // compile error: 'a' is empty here
}
```

- `create()` and `createArray()` always give a valid reference. If the heap is exhausted, the program traps instead (see [2.3](#23-bounds-and-reference-checking)).
- A function whose every `return` gives a valid reference returns a valid reference. Otherwise its result may be empty and has to be checked.
- `x.exists()` makes `x` valid where the test is true and empty where it is false. `!x.exists()`, `x.exists() != 0` and `x.exists() == 1` work too, and so do `&&` and `||`: `if (a.exists() && a.id == 7)` is fine.
- A reference that came with an `Err` needs no `exists()`: testing the error is enough ([3.17](#317-errors)).
- `x.unset()` empties `x`. It is an error while `x` certainly still owns its value: destroy it, or move it somewhere else, first.
- A reference held in a global or a field cannot be followed this way, so a variable given one may be empty. Using an empty reference held in a global or a field traps at run time (see [2.3](#23-bounds-and-reference-checking)).
- Memory from `create()`, `createArray()` and `string.create()` is zeroed, so the reference fields of a new value start out empty.

Storing a reference in a field **moves** it into the field, which then owns it:

```c
void main() {
    Node head = Node.create();
    Node second = Node.create();
    head.next = second;         // head.next now owns it
    second.value = 2;           // compile error: 'second' was moved to another variable or field
    head.next.value = 2;        // fine (checked at run time)
    head.next.destroy();        // frees it and leaves head.next empty
    head.destroy();             // does not free anything head's fields refer to
}
```

**A type's own `destroy`.** Destroying a value frees that value, and what is stored in it. It does not free what its `ref` fields, heap arrays and heap strings refer to. Give the type a `void destroy()` method to say what goes with it. It runs first, and then the memory is freed:

```c
type Track {
    u32 length;
    string title[];
}

void Track.destroy() {
    if (this.title.exists()) this.title.destroy();
}

type Album {
    ref Track first;            // on the heap
    Track hidden;               // stored in the Album
}

void Album.destroy() {
    if (this.first.exists()) this.first.destroy();   // frees its title, then the Track
    this.hidden.destroy();                           // only runs Track's destroy: there is no memory to free
}

void main() {
    Album a = Album.create();
    a.first = Track.create(length: 240);
    a.first.title = "One";
    a.hidden.title = "Two";
    a.destroy();                // frees everything
}
```

Section [3.10](#310-heap-allocation-and-ownership) has its rules.

Reading a field into a variable (`Node n = head.next;`) copies the reference: both then refer to the same value, and the compiler does not stop you from destroying it through one and then using the other.

The compiler also rejects freeing an array that was only **borrowed** as a parameter:

```c
void process(u32 data[]) {
    data.destroyArray();   // compile error: cannot destroy borrowed parameter
}
```

## 1.11 Cooperative tasks

A **task** is a function that can pause and later resume where it left off, so several tasks can share one core without threads: a loop calls each in turn, and each runs until it pauses. Tasks are declared with `task`. They pause with `yield` or `waitUntil`, or start over with `pkExit`. These operations come from the `protokernel` package (`lib/protokernel/`), which a program made of packages imports (see [2.12](#212-packages)).

A task's first parameter is its **state**: an instance of a type whose first field is a `u16`, where the task keeps its place. `protokernel` provides the type `pt` (`u16 lc;`), or you can declare your own with a `u16` first:

```c
package main;

import "github.com/jockm/Particle/lib/protokernel";

type Blinker {
    u16 lc;          // where the task resumes: must be the first field
    u32 toggles;
}

u32 LED @ 0x40002000;

task blink(Blinker t) {
    while (1) {
        LED = 1;
        protokernel.yield(t);                          // pause; resume here next call
        LED = 0;
        protokernel.waitUntil(t, readFifo(0) == 1);   // pause until a condition holds
        t.toggles += 1;
        if (t.toggles == 100) {
            protokernel.pkExit(t);                    // stop; the next call starts from the top
        }
    }
}

void main() {
    Blinker b;
    while (1) {
        u16 status = blink(b);    // run the task until it pauses
        // ... run other tasks here ...
    }
}
```

Each call runs the task until its next pause and returns a `u16` status, which `protokernel` names (`protokernel.PK_YIELDED` and so on):

| Status | Constant | Meaning |
|--------|----------|---------|
| 0 | `PK_WAITING` | a `waitUntil` condition was false |
| 1 | `PK_YIELDED` | the task reached a `yield` |
| 2 | `PK_EXITED`  | the task called `pkExit` |
| 3 | `PK_ENDED`   | the task ran off the end or ran `return;`, and was reset to the start |

**Local variables do not survive a pause.** Keep anything you need after a pause in the task's state. The compiler enforces this: reading a local after a pause, when it was set before the pause and not set again, is an error. A `for` loop whose body pauses is also an error, because its counter is a local; use a `while` loop with the counter in the state:

```c
type Counter { u16 lc; u32 i; }

task count(Counter c) {
    c.i = 0;
    while (c.i < 10) {
        protokernel.yield(c);
        c.i += 1;
    }
}
```

---

# Part 2: User Guide

## 2.1 Building and running programs

The tools are Dart programs, built into `build/tools` with `make tools` (or one at a time: `make action`, `make pasm`, `make pasm-lint`, `make psim`).

| Tool | Does |
|------|------|
| `build/tools/action` | builds and runs programs (`action run`), and compiles Action to Particle assembly |
| `build/tools/pasm` | assembles to a binary |
| `build/tools/pasm_lint` | checks assembly for common mistakes |
| `build/tools/psim` | simulates a binary |
| `pbuild` | runs all of the above in one step |

### One command

`action` followed by a command does the whole job, for Particle and for your computer (AT-719):

```sh
build/tools/action run main.act                          # build, and run in psim
build/tools/action run --target llvm main.act -- a b     # on this computer, with arguments
build/tools/action build myprogram                       # a folder: all its files are one program
```

| Command | Does |
|---|---|
| `action build [files or folder]` | Compiles, lints and assembles, to `build/NAME.bin`. With `--target llvm`, compiles and links a program for this computer, `build/llvm/NAME`. |
| `action run [files or folder] [-- arguments]` | Builds, runs the program in psim or on this computer, and exits with its status. |
| `action test [folders]` | Builds and runs the tests of a package (see [2.13](#213-tests)). |
| `action fetch`, `action vendor`, `action verify` | Work on the modules, as `--fetch`, `--vendor` and `--verify` (see [Modules and versions](#modules-and-versions)). |
| `action asm`, `action lint`, `action sim`, `action lsp` | Are `pasm`, `pasm_lint`, `psim` and `action_lsp`, with their own options. |
| `action version`, `action help [command]` | Say which version this is, and what a command takes. |

- **A folder** stands for its `.act` files, and for Particle its `.asm` files. Tests (`_test.act`) and library interfaces are left out. The program gets the folder's name. Without any file, it is the current folder.
- **The target** is what `--target` says. Without it, it is the one that the nearest `action.json` names in `"target"`, and `particle` when that names both or nothing.
- **The options** are those of the compiler below, of `pbuild` and of `llbuild`: `-o`, `-I`, `-D`, `-O0`, `--type`, `--format`, `-l`, `--emit-llvm` and so on. `action help build` lists them. One that is for the other target is an error. `-v` shows each step, and `action run --debug` opens psim's debugger or LLDB.
- The other tools are looked for beside `action`, or in the folder that `ACTION_TOOLS` names. So a program can be built from any folder.

`pbuild` and `llbuild` work as before, and give the same files.

### The compiler

Without a command, `action` only compiles, to assembly:

```sh
build/tools/action [options] source.act [more.act ...]  
```

| Option | Meaning |
|--------|---------|
| `-o FILE`, `--output FILE` | Write the assembly to `FILE`. Default: `build/<first-source-name>.asm`. The output directory is created if needed. |
| `-D NAME` | Define the constant `NAME` with the value 1. |
| `-D NAME=VALUE` | Define the constant `NAME` with an integer `VALUE` (decimal or `0x` hex). It overrides a `const` of the same name in the source. |
| `-I DIR`, `--include-dir DIR` | Add a directory to search for `import` (repeatable). |
| `-fbounds-check` | Enable run-time array bounds checks (the default). |
| `-fno-bounds-check` | Disable run-time bounds checks. |
| `-O0` | No optimisations: every local in the stack frame, every call a call (no small function inlined) and every bounds check kept, as before the [Road to fast Action](Archived/road_to_fast_action.md). They are on by default (OPT-1); `-O0` is for comparing, or for finding a fault. |
| `-freference-check` | Enable run-time reference checks (the default). |
| `-fno-reference-check` | Disable run-time reference checks. |
| `--stack-top ADDR` | The stack pointer the startup code sets (decimal or `0x` hex, a multiple of 4). Default: `0x00010000`. The stack grows down from it. |
| `--core N` | For a program with a `network`: build core `N`'s image (see [3.16](#316-channels)). |
| `--cluster FILE` | For a program with a `network`: write the psim cluster file that joins its cores, print the cores it uses, and build nothing. `pbuild` uses both. |
| `--process NAME` | Build the image `spawn` starts for process `NAME`: the program, with a `main` that makes the process's ends and calls it (see [3.16](#316-channels)). `pbuild --process` passes it on. |
| `-h`, `--help` | Show usage. |

The compiler stops at the first error, printing `action: error: …` and exiting with status 1. A command-line mistake exits with status 2.

Examples:

```sh
build/tools/action main.act                              # -> build/main.asm
build/tools/action main.act -o out/firmware.asm          
build/tools/action -D DEBUG -D BAUD=115200 main.act      
build/tools/action -fno-bounds-check main.act            
```

The usual file extension is `.act`.

### pbuild

To make life easier there is the `pbuild` utility.  It compiles, lints, assembles, and can even optionally simulate in one step.  Additionally it makes sure the compiled/assembled output is placed in the `build/` directory

Examples:

```sh
./pbuild main.act -o build/main.bin --sim                
./pbuild main.act drivers.act asmlib.asm -o build/fw.bin 
```

It accepts `.act` and `.asm` sources together, and passes `-D`, `-I`, `--stack-top`, the bounds-check flags, the reference-check flags and `-O0` through to the tools. `--debug` makes a debug build ([below](#debugging-on-particle)). `--sim` runs the binary in psim, `--debug` runs it under psim's debugger, and `--no-exit-on-reset` is passed to psim. If a tool it needs has not been built, pbuild says which `make` target builds it. If a tool fails, pbuild exits with that tool's status; after `--sim` it exits with psim's status (see [2.7](#27-running-in-the-simulator)).

## 2.2 Multi-file projects

There is no linker (though the use of packages largely eliminates that need), so a program is built from **all of its source files at once**: `.act` files named on the command line or brought in with `import`, plus any `.asm` files given to `pbuild`. The Action files are compiled into a **single** assembly file.

- `import "file.act";` loads another module (see [3.2](#32-modules-and-imports)). Each file is loaded only once, so repeated or circular imports are harmless.
- All declarations are merged. Types, constants and functions from any file can be used in any other.
- A function may have **only one definition** across all files. Defining it twice is an error that names both files.
- **Prototypes** (`u32 f(u32 x);`) can appear anywhere. Every prototype must have a definition in some Action file, or the compiler reports it.
- **Routines written in assembly** are declared with `asm` in front of the prototype: `asm u32 checksum(u32 data[]);`. Calls to them become `RCALL _checksum`, and the `.asm` file given to `pbuild` must provide the label. Such a routine follows the calling convention ([memory_map_and_conventions.md](memory_map_and_conventions.md), "Register Roles"): in particular it keeps R5 to R10, where compiled code keeps some of its locals (Road to fast Action, step 1).
- **Every function called must be declared** somewhere in the program: defined in an Action file, or promised by a prototype. Calling a name that nothing declares is an error. A file of `asm` prototypes, imported where needed, is a convenient way to list the routines an assembly library provides.
- **Assembly libraries** (`.asm` files given to `pbuild`) are assembled after the compiled program. The heap starts after everything assembled, so they are safe from it.

A typical layout:

```
project/
├── lib/
│   ├── common.inc      (assembler support, see 2.5)
│   ├── alloc.asm       (heap allocator, see 2.5)
│   ├── int64.asm       (64-bit integers, see 2.5)
│   ├── protokernel/    (task support: a package)
│   ├── string.act      (string methods)
│   ├── integer.act     (Integer: limits and functions)
│   └── uart.act        (your shared Action module)
├── main.act
└── drivers.act
```

```c
// main.act
import "lib/uart.act";
```

**In this repository**, a program made of several files lives in a folder of its own under `apps/act/multi/`. `make apps` builds every `.act` and `.asm` file in the folder together into `build/<folder>.bin`, and a folder whose name starts with `test_` is also run by `make compiler-tests`:

```
apps/act/multi/
├── test_multi_file/        → build/test_multi_file.bin
│   ├── multi_file_main.act
│   └── multi_file_math.act
└── test_heap_after_asm/    → build/test_heap_after_asm.bin
    ├── heap_after_asm_main.act
    └── heap_after_asm_lib.asm
```

To add one, make a folder and put the files in it; there is no list to update.

## 2.3 Bounds and reference checking

With bounds checking on (the default), every array index is checked:

| Array kind | Checked against |
|------------|-----------------|
| Fixed array `T a[N]` | `N` for each dimension |
| Open array parameter `T a[]` | the length passed by the caller |
| Heap array or string | the length or capacity stored in the heap header |
| String write | capacity − 1, so the null terminator always fits |

The compiler leaves out a check that can't fail ([Road to fast Action](Archived/road_to_fast_action.md), step 5): an index a test has just shown in range, as in `for (u32 i : 0..a.len) a[i] = 0;` or `while (j < n) { a[j] = 0; j += i; }` with `n = a.len`, or a constant index below a fixed array's length. The listing marks each one (`; a[j] is in range: no check`). `-O0` keeps every check.

An out-of-range index executes `TRAP 15`. On hardware, trap 15 goes to its vector, so a `trap(15)` handler can report the fault. In psim, a `TRAP 15` instruction ends the run with exit status 15.

`-fno-bounds-check`  removes the checks, which makes the code smaller and faster.

### Reference checks

The compiler checks the references in a function's variables at compile time (see [3.10](#310-heap-allocation-and-ownership)). With reference checking on (the default), it adds run-time checks for what it cannot check there:

- Before a reference held in a global or a field is used (a field or element read or written, `.len`, `.capacity`, a method call, passing it to a function, destroying or resizing it), it is checked to have a value.
- After `create()`, `createArray()`, `string.create()` and `resize()`, the allocator's result is checked, so running out of heap traps rather than giving an empty reference.

A failed check executes `TRAP 15`, like a failed bounds check. `-fno-reference-check` removes these checks.

## 2.4 Understanding the output

The generated assembly is organized as follows:

1. A header comment, then `.include "lib/common.inc"`.
2. **If the program defines `main`:** the trap vector table at `.org 0x00000100`, one vector every `TRAP_STRIDE_BYTES` (from `lib/common.inc`, 16 bytes). Each vector fits in 8 halfwords:
   - vector 0, `_vector_reset`: `LOAD_R14_32 _start` and `JMP R14, R0`, a jump to the startup code
   - vectors 1–15 (`_vector_mbox`, then `_vector_2` … `_vector_15`): with a trap handler, `FAST_ENTER_TRAP`, `LOAD_R14_32` of the handler and `JMP R14, R0`, a jump to the handler, which returns from the trap itself; with an mbox handler, `PUSH32 R14` and a jump to its entry code (`_mbox_entry_N`), which returns with `RETI`; without one, `FAST_ENTER_TRAP` then `FAST_EXIT_TRAP`

   Every vector is emitted, so no trap can land in the middle of code.

   The **startup code**, `_start`, follows the table. It sets the stack pointer (R15) to `--stack-top` (default `0x00010000`), stores the starting values of the `fast` globals, and jumps to `_main`.
3. One block per function, with label `_name`. Methods and static functions use the label `_Type.method`, and lambdas `_outer.name` (such as `_main.pow`). A function with more than one version (see [3.7](#37-functions)) adds `..` and its parameter types: `_Integer.min..u8.u8`, `_twice..u32`, and `..void` for a version without parameters.
4. **Global variable section**: one label `_name` per global, each a whole number of words. `fast` globals are not here: they are in the zero page and have no label (see [3.4](#34-declarations)).
5. **String literal table**: `.asciz` entries.
6. `.include "lib/int64.asm"` when something divides or shifts 64-bit integers, and `.include "lib/alloc.asm"` for the heap runtime.

Unconditional jumps are written `JUMP label`, a `pasm` instruction that assembles to a one-halfword `FBRA`/`BBRA` when the target is close enough and to a longer jump through R14 when it is not, so a function of any size assembles.

Inline functions and prototypes produce no code of their own. `const` and `enum` produce no data.

## 2.5 The runtime support files

The output refers to files that you provide to the **assembler**:

- **`lib/common.inc`**: assembler macros and definitions that the generated code relies on (for example `FAST_ENTER_TRAP` / `FAST_EXIT_TRAP`, `LOAD32`, `RCALL`).
- **`lib/alloc.asm`**: the heap allocator. It provides:

| Routine | Input | Output |
|---------|-------|--------|
| `_rt_alloc`   | R1 = size in bytes | R1 = pointer to block |
| `_rt_free`    | R1 = pointer to block | — |
| `_rt_realloc` | R1 = pointer to block, R2 = new size in bytes | R1 = pointer to (possibly moved) block |

- **`lib/int64.asm`**: dividing 64-bit integers, and shifting them by a variable. It is position-independent, and is in a module or a library too. The left side is in R1 and R2, the right side in R3 and R4 (the count of a shift in R3), and the result in R1 and R2: `_i64_div`, `_i64_mod`, `_i64_sdiv`, `_i64_smod` (signed), `_i64_shl`, `_i64_shr` and `_i64_sar` (signed).

The heap starts at `__image_end`, a symbol that `pasm` defines as the first free byte after **everything** it assembled (rounded up to 4), and grows up toward the stack. Build with the Dart `pasm`, which defines it.

Heap arrays and strings store a 4-byte header (element count or capacity) **immediately before** the data that your program sees.

These Action modules are also in `lib/`:

- **`lib/protokernel/`**: the `protokernel` package, with the task operations and status constants (see [3.11](#311-tasks)).
- **`lib/string.act`**: the methods of `string`: `s.copy(src)` and `s.concat(src)` (which respect `s`'s capacity), `s.compare(other)`, `s.equals(other)`, `s.find(ch)` and `s.hash()` (a number that is the same for equal strings); and the static functions `string.compare(a, b)` and `string.equals(a, b)`.
- **`lib/integer.act`**: the type `Integer`, with the smallest and largest value of each integer type as constants (`Integer.MIN_U8`, `Integer.MAX_U8`, `Integer.MIN_S8` … `Integer.MAX_S32`), and static functions: `Integer.min(a, b)` and `Integer.max(a, b)` for each integer type, and `Integer.abs(v)`, `Integer.sign(v)` (−1, 0 or 1) and `Integer.neg(v)` for each signed type. `abs` returns the unsigned type of the same size, so `Integer.abs(Integer.MIN_S8)` is 128; `neg` wraps, so the negation of the smallest value is itself.

## 2.6 Calling convention and inline assembly

You need this when you write `asm(...)` blocks or link to hand-written assembly.

| Register | Role |
|----------|------|
| R0 | always zero |
| R1–R4 | argument slots 1–4, in order. R1 holds the return value (R1 and R2 a 64-bit one, the low word in R1). R1–R4 hold the first four words of a tuple. |
| R5–R10 | preserved (callee-saved, as in the Particle specification): compiled code keeps some locals here, and an open-array parameter's address and length, saving those it uses on entry and restoring them on return ([Road to fast Action](Archived/road_to_fast_action.md), steps 1 and 1b) |
| R13 | compiler scratch |
| R14 | link register (return address) and compiler scratch. The `LOAD16`/`LOAD24`/`LOAD32` and `RCALL` macros and long `JUMP`s overwrite it. |
| R15 | stack pointer, by software convention (grows downward; set by the startup code, see `--stack-top`) |

- Calls use `RCALL _name`, and returns use `RRET`. The callee pushes R14 on entry and restores it before returning.
- Indirect calls through function values use `JMP Rn, R14`.
- Scalars are passed by value. Instances of user-defined types are passed by **address**. An open array takes **two** slots: data address, then length. A `u64` or `s64` takes two as well: the low word, then the high one. A method's receiver (`this`) takes the first slot.
- **Slots 1–4** go in R1–R4. **Slots 5 and up** go on the stack: before evaluating the arguments, the caller reserves 4 bytes per extra slot below its stack pointer, with slot 5 at the lowest address, and releases the area after the call. The callee finds slot 5 just above its saved return address.
- **Return values 1–4** come back in R1–R4. A `u64` or `s64` counts as two values, the low word first. **Values 5 and up** come back on the stack: the caller reserves 4 bytes for each, just above the area of the argument slots, with value 5 at the lowest address. The callee writes them there, and the caller releases the area when it has taken the values.
- **R5–R10 are preserved across calls**: a function that keeps a local in one saves it first and restores it before returning. Assembly routines must preserve them too. A function whose inline assembly names one of R5–R10 (or uses `XCHG`) keeps all its locals in its frame, so its `asm(...)` blocks may use them freely. Assume R1–R4 and R11–R14 are clobbered.
- Labels: functions and globals are `_name`. Methods and static functions are `_Type.method` and lambdas `_outer.name`. A name in Action cannot contain `.`, so these never collide with a function's own name: a function may be called `Point_move` alongside the method `Point.move`. The versions of an overloaded function add `..` and their parameter types (`_twice..u8`).
- **Trap handlers** are jumped to from their vector after `FAST_ENTER_TRAP` swaps R1–R14 with the shadow registers, so the interrupted code's registers are untouched. A handler keeps no return address of its own: it ends with `FAST_EXIT_TRAP`, which swaps the registers back and returns to the interrupted code.

Inline assembly is copied verbatim into the output, one instruction per line:

```c
asm("PUSH32  R1\nTRAP    7\nPOP32   R1");
```

## 2.7 Running in the simulator

psim runs a binary until it ends. Only two trap **instructions** end a run; every other trap, and every fault (such as a misaligned access), goes to its vector as on hardware.

| Exit status | Meaning |
|-------------|---------|
| 0 | a `TRAP 0` instruction (reset) ended the run |
| 1–14 | reserved |
| 15 | a `TRAP 15` instruction ended the run (for example a failed bounds check) |
| 16 | psim error: file not found, bad arguments |
| 17 | the cycle limit (10,000,000, or `--max-cycles`) was reached |
| 18 | the PC ran past the end of memory without a trap |
| 19 | a multi-core run deadlocked: every running core was waiting on an empty FIFO |

<a id="debugging-on-particle"></a>**Debugging on Particle:** `action run --debug` (or `pbuild --debug --sim`) opens a program in psim's debugger, p4db, which knows its source:

```
$ build/tools/action run --debug apps/bench/qsort.act
(p4db) break qsort.act:35
Breakpoint 1 at apps/bench/qsort.act:35
(p4db) continue
Breakpoint 1
main at apps/bench/qsort.act:35
   35      quicksort(a, 0, 119);
(p4db) step
quicksort at apps/bench/qsort.act:9
    9      if (lo >= hi) return;
(p4db) calls
  0  quicksort at apps/bench/qsort.act:9
  1  main at apps/bench/qsort.act:35
```

`locals` shows the function's variables, and `print` one of them, or a part of it. After `calls 1` they are about the function that called this one:

```
(p4db) break 12
Breakpoint 2 at apps/bench/qsort.act:12
(p4db) continue
Breakpoint 2
quicksort at apps/bench/qsort.act:12
   12      s32 j = hi;
(p4db) locals
u32 a[] = length 120: {4310654, 9862832, 2589156, 12872603, 16337887, 9829236, 14279350, 1028804 ...
s32 lo = 0
s32 hi = 119
u32 pivot = 8886554
s32 i = 0
(p4db) print a[lo]
u32 a[0] = 4310654
```

- `step` goes into a function, `next` over it, and `out` leaves it. `list` shows the source. The [simulator's document](particle_simulator_documentation.md#4-interactive-debugger-p4db) has every command.
- **A debug build** (`--debug`) has no optimisations, so it is larger and slower: for the `qsort` benchmark, 23% more code and 1.8 times as many cycles. It does the same as a normal build. Each function keeps its frame's address in `R10`, so inline assembly in it shouldn't change `R10`.
- Its debug information is in `NAME.dbg` beside `NAME.bin`. A normal build has none, and isn't changed by any of this.
- In ParticleMan, the program `debug` has the same commands for a program on another worker: `debug wc poem.txt` ([programs.md](ParticleMan/programs.md#the-debugger)).

`--no-exit-on-reset` makes `TRAP 0` jump to the reset vector instead of ending the run. Under `--debug`, `TRAP 0` and `TRAP 15` stop at the debugger prompt. `psim -C <file.json>` runs several programs as a multi-core cluster, with FIFO channels routed between the cores; see `particle_simulator_documentation.md`.

Programs used as tests end with `trap(0)` on success and `trap(15)` on failure:

```c
void main() {
    u32 ok = 1;
    if (1 + 1 != 2) ok = 0;
    if (ok == 1) {
        trap(0);
    } else {
        trap(15);
    }
}
```

## 2.8 Error messages

Every error is printed as `action: error: …`. A message about the program starts with the `file:line:column` it refers to, such as `main.act:12:8:`. The compiler can also print warnings and information, as `action: warning: …` and `action: info: …`; they do not stop compilation or change the exit status, and `pbuild` shows them. (None are reported yet; the mechanism is in place for when they are.) Common errors:

| Message (abridged) | Cause |
|--------------------|-------|
| `Unexpected character '…'` | A character that is not part of Action, such as `#` from a C preprocessor line. |
| `Unexpected token '…'` | A syntax error. |
| `pointer type '…*' is not supported; Action has no pointers` | `T*` was used. `*x`, `&x` and `->` give similar messages. |
| `'+=' cannot be used on …` | A compound operator on something that isn't a number, or one other than `&=`, `\|=` and `^=` on a `bool`. |
| `'=' needs a variable, a field or an element on its left` | Something that can't hold a value was assigned to, such as `f() = 1;`. |
| `'.len' of an array or a string cannot be changed` | `x.len = …`. |
| `'x++;' is a statement of its own, and can't be used inside another one` | `++` or `--` was used in an expression, such as `a[i++]`. Write it on a line of its own. |
| `'++' goes after its variable, as in 'x++;'` | `++x` was written. |
| `'++' is only for a number, and '…' is …` | `++` or `--` on a `bool`, an array, a string, a value of a user-defined type, a reference or a function value. |
| `undefined identifier '…'` | A name that is not a variable, constant or function in scope. When a local of that name exists elsewhere in the function, the message adds where it is declared and that it is not in scope there. |
| `type '…' has no field '…'` | A field that the type doesn't have, nor a type embedded in it. |
| `'…' is not of a user-defined type, so it has no field '…'` | A field of a number, an array or a string. |
| `an array of '…' is expected here, not …`, `a string is expected here, not …` | A number was given for an array or a string. |
| `only an array or a string has '.len'` | `.len` or `.capacity` of a number or of a value of a user-defined type. |
| `'…' is a template; make a function of it first` | A template was called or used as a value. Give it a `type` line (see [3.18](#318-templates)); the message shows one. |
| `'…' is the loop's name for the item, and can't be given another value` | In `for (T x : a)`, `x` stands for the item. To change an array's number, use its index (see [3.20](#320-loops-over-arrays-and-other-containers)). |
| `'…' can't be destroyed inside the loop that walks it` (or resized, emptied, given another value) | Do it after the loop. |
| `a $"..." can't be used here` | It is written with `to.put($"...")` or `to.line($"...")`, or makes a text in a declaration, `string s[] = $"...";` (see [`fmt`](#fmt)). |
| `this $"..." isn't closed` | A `{` in it has no `}`. A plain `{` is written `{{`. |
| `'…' isn't a format` | What is after the colon in `{x:8}` isn't one of the formats of [`fmt`](#fmt). |
| `fmt can't write a '…'` | The value has a type of your own, or is an array. Give the type a method `pub void T.show(io.Writer to)`. |
| `cannot keep what '…' gives` | The method gives back the value that it was called on, which has an owner (see [3.10](#310-heap-allocation-and-ownership), rule 10). |
| `a switch on a kind needs a 'default'` | A value can have a type, or an error a kind, that no case is for (see [3.22](#322-the-type-switch)). |
| `'…' is the case's name for the value of '…', so it can't be …` | The name in `case T name:` only borrows the value. To take it, use `x.as(T)` in a case without a name (see [3.22](#322-the-type-switch)). |
| `'…' doesn't fit the interface '…': it doesn't have …` | The type needs every method and field of the interface, with the same types (see [3.21](#321-interfaces)). |
| `'…' is an interface, whose values are always references: write 'ref …'` | Declare the field, array or empty variable with `ref` (see [3.21](#321-interfaces)). |
| `cannot assign '…', a '…' stored on the stack, as a '…'` | A variable of an interface keeps a reference: make the value with `create()` (see [3.21](#321-interfaces)). |
| `a for loop can't walk a '…': it has no 'iterBegin' method` | The type doesn't say how it is walked (see [3.20](#320-loops-over-arrays-and-other-containers)). |
| `null reference in an item of a loop` (when the program runs) | An item is empty. If that is right, test it in the loop with `x.exists()`. |
| `'…' is a generic type; make a type of it first` | A generic type was used as a type. Give it a `type` line (see [3.19](#319-generic-types)); the message shows one. |
| `'T items[]' with T = string is one string, not an array of them; write 'ref T items[]' …` | See "One text for every type" in [3.18](#318-templates). |
| `the template is '…', not '…'` | The part of an alias after the brackets isn't the template's result, name and parameter types. |
| `… (in '…', template '…' with T = …, at …)`, or `generic type '…'` | The error is in the code of a template or a generic type, for the function or type named: the code doesn't work for that `T`. |
| `the step of a for loop is more than 0` | A step of 0, or a negative one. To count down, write the `-` in the loop: `10..0: -2`. |
| `after the '-' of a step comes one value` | Put brackets around the whole step: `-(a + b)`. |
| `this loop never runs: it counts …` | The range and the step go in different directions. |
| `… is past what '…', a '…', holds` | The range of a `for` loop is larger than its variable's type. |
| `no source files are built for …` | Every file named has a build directive that leaves it out for this compiler (see [2.11](#211-code-for-both-targets)). |
| `//act:build …` | A build directive that is misplaced, repeated, malformed, names something unknown or can never be true. |
| `variable '…' is already declared in this block` | Two declarations of one name in the same block. An inner block may reuse the name. |
| `variable '…' has the name of a parameter of '…'` | A local in a function's outermost block has a parameter's name. |
| `String literal length (N) exceeds capacity (M)` | The initializer does not fit in the buffer. |
| `Compile-time verification failed: '…'` | A `verify` condition was false. |
| `Cannot assign array allocation to non-array variable '…'` | `createArray` was given to a plain variable. Declare it with `[]`. |
| `Cannot assign array allocation to fixed-size array '…'` | `createArray` was given to `T x[N]`. Declare it as `T x[]`. |
| `cannot assign to '…': it is a '…' stored on the stack` | Instances are never copied. Make the variable a reference. |
| `cannot assign '…', a '…' stored on the stack, to reference '…'` | A reference cannot point at an instance stored on the stack. The same applies to a reference field. |
| `cannot assign a '…' stored inside another type or an array to reference '…'` | A reference cannot point into another value. |
| `cannot destroy '…': it is a '…' stored on the stack` | Only references from `.create()` can be destroyed. (A value stored in place can be, too, when its type has its own `destroy`: see [3.10](#310-heap-allocation-and-ownership).) |
| `cannot destroy '…': it is stored inside its '…', and goes with it` | A field or an array element stored in place is freed with what holds it. |
| `cannot destroy '…': it is not on the heap, so there is nothing to free` | A fixed array or string was destroyed. |
| `a type's own destroy is an ordinary method without parameters or a result` | A `destroy` method was declared in another form (see [3.10](#310-heap-allocation-and-ownership)). |
| `'…' is pub, so its destroy must be pub too` | Code outside the package that destroys one has to run it. |
| `'…' is built in for every type, so '…' cannot have a method of that name` | `createArray`, `destroyArray`, `resize`, `exists`, `unset`, `sameAs` and `copyFrom` always mean the built-in ones. |
| `'ref' needs a user-defined type` | `ref` was used with a scalar or `string`. For an array reference write `T name[]`. |
| `global '…' of type '…' is given its values as {field: value, ...}, or is a reference` | A global stored in place was given something other than a brace initializer. |
| `the constant N does not fit in bool` | A `bool` holds only 0 or 1. |
| `-D true=…: 'true' is built in and cannot be redefined` | `true` and `false` cannot be defined with `-D`. |
| `'…' is empty here (it was emptied with unset(), destroyed, or never given a value)` | A reference was used where it certainly has no value. |
| `'…' may be empty here; check it with '….exists()' first` | A reference was used where it is empty on some path, or came from a global or from a function that can return an empty one. |
| `'…' may be empty here; test the error that came with it first` | A function returned the reference and an `Err`: use it after `if (e.failed()) return …;`, or inside `if (e.ok())` ([3.17](#317-errors)). |
| `'…' still owns its value; destroy it, or move it …, before unset()` | `unset()` would lose the only reference to a value. |
| `'…': a reference cannot be 0; declare one that starts empty as 'ref T …;'` | There is no null; `ref T name;` declares an empty reference, and `T name[];` an empty heap array. `… is a reference, so it cannot be given 0; empty it with ….unset()` is the same for an assignment, and `the result of '…' is a reference, so it cannot be 0` for a `return`. |
| `references are compared with a.sameAs(b), not '=='` | `==` or `!=` on two references. `a reference is not compared with 0; use r.exists()` for a comparison with 0. |
| `strings cannot be compared with '=='; use a.equals(b) or a.compare(b) …` | Strings are compared with the methods of `lib/string.act`. |
| `no version of '…' takes (…); the versions are …` | No version of an overloaded function fits the arguments (see [3.7](#37-functions)). |
| `the call of '…' with (…) could be … or …; convert an argument …` | More than one version fits equally well. Convert an argument, as in `u8(x)`. |
| `'…' has more than one version; give it to a variable, parameter or result of a function type …` | An overloaded function used as a value where no function type says which version. |
| `'…' is a method: call it on a value …` / `'…' is a static function of '…': call it as T.name(...)` | A method was called on its type, or a static function on a value. |
| `'…' of '…' is not pub: only its own package can use it` | A field, method, static function or constant of another package's type that is not `pub` (see [2.12](#212-packages)). |
| `arrays cannot be compared with '=='` / `values of user-defined types cannot be compared` | Compare the elements or fields. |
| `arrays cannot be assigned; '…' is an array, so copy its elements` | A fixed array was assigned to. |
| `'…' takes N arguments, not M` | A call with the wrong number of arguments. |
| `'…' returns nothing, so its call has no value to use` | The call of a `void` function was used as a value. |
| `missing return at the end of '…'` | A function that returns a value can run off the end of its body (see [3.6](#36-statements)). |
| `T(...): the constant N does not fit in T` | A constant conversion that loses its value, such as `u8(300)`. |
| `invalid number '…'` | A malformed number, such as `0b102` or `1__0`. |
| `a slice of a string is an array of u8 characters with no terminator, not a string` | A slice was used as a string. |
| `'…' is a constant; its values cannot be changed` | A write to a constant table or string constant. |
| `constant '…' cannot be passed to '…': it changes its parameter '…'` | A value that must not change (also a string literal or the command line) passed to a parameter the function writes through. |
| `'…' has N elements, but M values are given` | A brace initializer with too many values. |
| `a '…' holds references, so it cannot be copied` | `copyFrom` on a type with references. |
| `type '…' has both a field and a method named '…'` | `t.f(x)` would be ambiguous. |
| `lambda … cannot use '…', a variable of the function it is written in` | Lambdas capture nothing: pass the value as a parameter. |
| `a lambda is a value; give it to a variable, field or parameter` | A lambda was written as a statement on its own. |
| `an array of N dimensions is expected here; '…' has M` | An argument for an open array parameter of more dimensions. |
| `an f32 value and a u32 value do not mix` / `f32 and f64 values do not mix` | Mixed floating-point and integer (or f32 and f64) operands; convert one. |
| `'…' was moved to another variable or field and can no longer be used` | A reference was used after it was assigned to another variable or stored in a field (`may have been moved` if on some paths only). |
| `argument N of '…' is 0` | `0` was passed for a parameter of a user-defined type. |
| `variable '…': the constant N does not fit in T` | An untyped constant does not fit the type it is used as. Assignments, arguments, return values, `case` labels and operands give the same message with their own description. |
| `constant '…': the value N does not fit in T` | A `const`'s value does not fit its declared type. |
| `constant expression overflows T` | An expression on typed constants gave a result outside its type. |
| `division by zero` | Division or remainder by a constant 0. |
| `cannot destroy borrowed reference parameter '…'` | A parameter was freed inside the function that borrowed it. |
| `Function signature mismatch: cannot assign …` | A function value does not match the function type. |
| `'…' returns N values, and is given M targets` | `(a, b) = f();` needs a target for each value; `_` takes one that isn't needed. |
| `'…' returns N values, which only (a, b) = ... takes` | A call of a function with several values was used as one value. |
| `value N of '…' is a …, and '…' is a …` | A target can't hold the value it is given. |
| `'…' returns an error, which is dropped here` | A call whose results include an `Err` can't be a statement of its own: test the error, or write `_ = f();` ([3.17](#317-errors)). |
| `this 'onerror' never runs` | No `return` after it leaves its block, and nothing else runs it ([3.6](#36-statements)). |
| `'onerror' … is only for a function whose last result is an Err` | It looks at the error that is returned, so there must be one. |
| `a '…' is expected here, not …` | A value of one user-defined type was given where another is needed. A type that starts with the one it embeds is accepted. |
| `'…' is stored in the function itself, so it is gone when the function returns` | A value of a user-defined type that was never given a reference can't be returned: make one with `T.create(...)`. |
| `the fields of an error can't be changed` | An error is made once; make a new one. |
| `… is a '…', and an Err may be of another kind` | An `Err` was given to a variable of one kind: use `e.as(Kind)`, after `e.is(Kind)`. |
| `an inline function returns one value, or none` | An `inline` function was declared with a tuple as its result. |
| `Tuple return arity mismatch` | `return (…)` has the wrong number of values. |
| `The initializer of global variable '…' must be a constant expression` | A global was initialized from a non-constant. |
| `'…' is a function value; a global starts with the name of a function, or empty` | A global (or an element or field of one) of function type was given something other than a function's name. |
| `type '…' is not declared` | A variable, parameter, result, field or function type uses a type that does not exist; declare it, or import the file that does. |
| `'len' is not a method: the length is 'x.len', without parentheses` | `x.len()` was written for an array's or string's length. |
| `method '…' of '…' is not declared` | A method call on a type that has no such method (for a string, no string function of that name; see [1.5](#15-arrays-and-strings)). Arrays and numbers have no methods. |
| `global array '…' is given its values in braces` | A global array was given something other than a brace initializer (or, for a string, a string literal or a string constant). |
| `… is a heap array, and the array '…' is not on the heap` | A heap array is given only a reference to a heap array: make a new one with `createArray()`, and copy the elements. |
| `… is a string that isn't on the heap, so it has to stay when the function returns …` | The function gives a parameter, a buffer or a variable. Give a literal or a constant, or make the result `string[]` and return a heap string (see [3.7](#37-functions)). |
| `'…' names a string that can't be changed` | `string s = CODES[1];` is the constant itself. For a copy, write `string s[] = CODES[1];`, or give `s` a size. |
| `…create(n) takes a size, a number, not the string` | `string.create("text")`: a heap string is given its text with `string s[] = "text";`. |
| `… (in deferred code, run when its block is left at 5:13)` | The code of a `defer` is wrong for the way out at that line and column: usually a value it destroys is empty, moved or already destroyed there (see [3.6](#36-statements)). |
| `'…' is returned here, but the 'defer' at … uses it after that` | The caller owns what is returned, so deferred code can't destroy or use it. |
| `a package's 'void init()' is run for it, once, …, and cannot be called` | `void init()` and `void teardown()` run by themselves (see [2.12](#a-packages-start-and-end-init-and-teardown)). Give a function that the program calls another name. |
| `a library's 'init' cannot call the OS (…)` | A dynamic library's `init` and `teardown` must not wait: do it in a function that the importer calls. The brackets show the calls that lead there. |
| `'…': a global string starts as a string literal or a string constant` | A global's value is made before any code of the program runs, so it cannot be another variable. |
| `Redefinition of function 'f' in …` | `f` is defined in two source files. |
| `'…' is an array; 'fast' applies only to single values …` | `fast` was put on an array, string, tuple or record stored in place (see [3.4](#34-declarations)). |
| `'fast' applies only to global variables, declared outside functions` | `fast` was used inside a function. |
| `fast global '…' is placed in ordinary memory: …` | A warning: the zero page is full, or the program has no `main` to store the starting value. The variable works as an ordinary global. |
| `Imported file '…' not found` | No search location contains the file. |
| `'struct' is deprecated; use 'type Name { ... }'` | Old syntax was used. |
| `Circular dependency or unknown type in struct/type definition` | Types contain each other by value, or a field's type is undefined. |
| `'break' outside of loop or switch block` | A `break` has no enclosing loop or `switch`. `continue` has the same rule. |
| `the channel must be a constant` | A FIFO channel was not a constant. |
| `'…' is a member of both '…' and '…': write … or …` | Two enums have a member of this name: write it with its enum. |
| `constant '…' is already declared` | Two `const`s, or a `const` and an enum's member, have one name. The compiler took the last one before 26 December 2026. |
| `'…' is already declared, as a function` / `a global variable` / `a constant` | A global variable has the name of something else at the top level. Before 29 December 2026 only the assembler found this. |
| `'…' is already declared, as an enum` | A global variable or a function has the name of an enum, which is a type. |
| `enum '…' : T: '…' is N, which does not fit in T` | A member is too large, or negative, for the enum's type. |
| `this switch on '…' has no case for …, and no default` | A warning: the value is declared as an enum, and some members have no case. |
| `a channel end is written '@T name' (it receives) or 'T@ name' (it sends)` | `in chan<T>` or `out chan<T>`, the syntax before 26 December 2026. |
| `'chan' takes no '< >'` | `chan<T>.create()`, or `chan<T> a;` in a network: write `chan.create()`, and `chan T a;`. |
| `a message is sent with '@='` / `a message is received with '@'` | `c.send(x)` or `c.recv()`: write `c @= x;`, and `x = @c`. |
| `'c @= x' sends, and 'c' is a receiving end (@T)` / `'@c' receives, and 'c' is a sending end (T@)` | A channel end used the wrong way round. |
| `a message of T goes into a variable, and can't be used inside an expression` | `@c` inside an expression, where the message is a record: `T x = @c;` first. |
| `'…' is a trap handler; it runs only when its trap is taken` | A trap handler was called or used as a function value. |
| `trap N is bound to both '…' and '…'` | Two handlers for the same trap. |
| `'…' is an mbox handler; it runs only when another core's MBOX comes` | An mbox handler was called or used as a function value. |
| `'…': vector N is a fault's, which an mbox handler cannot return from; …` | `mbox(14)` or `mbox(15)`. |
| `'…' returns from the task; use it as a statement` | `yield`, `waitUntil` or `pkExit` was used inside an expression. |
| `'…' can only be used in a task function` | `yield`, `waitUntil` or `pkExit` was used outside a `task`. |
| `task '…': '…' is read after a pause but was set before it` | A local's value was expected to survive a pause. Keep it in the task's state. |
| `task '…': the 'for' loop over '…' pauses` | A `for` loop's counter does not survive a pause. Use a `while` loop with the counter in the state. |
| `task '…' cannot return a value` | A task returns its status; `return;` ends it. |
| `'…' is not declared; import the file that defines it, or declare it with a prototype` | A call to a function that no Action file in the program defines and no prototype declares. |
| `'…' is declared but never defined` | A prototype has no definition. If the routine is written in assembly, declare it with `asm`. |
| `trap number N is out of range (0-15)` | `trap(N)` with a number outside 0–15. |
| `type alias '…' names unknown type '…'` | The alias's target is not a type. |

## 2.9 Editor support

`build/tools/action_lsp` is a language server for Action: an editor starts it and talks to it over the Language Server Protocol. It uses the compiler itself, so the editor shows the same errors the compiler would. `make tools` builds it (or `make action-lsp` on its own).

It provides:

- **Errors as you type:** the compiler's first error, shown after typing pauses, on open and on save. Unsaved changes are checked.
- **Hover:** the type of a variable, parameter or field; a function's signature; a constant's value; a type's layout, with each field's offset and size; and the `//` comment lines written just above a declaration.
- **Go to definition:** for local variables, parameters, globals, functions and methods, types, fields, constants and enum members, across imported files. On an `import` line, it opens the imported file.
- **Completion:** after `.`, the fields, methods and built-in members (`len`, `exists()`, …) of what is before it; elsewhere, the names in scope, keywords, types and built-in functions.
- **Outline:** the functions, methods, tasks, trap handlers, types, enums, globals and constants of the file.
- **Find all references:** every place a name is declared or used, across the program's files and the packages it imports. All the versions of an overloaded function count as one name, and so do a prototype and its definition.
- **Rename:** renames a name everywhere find all references finds it (every version of an overloaded function, `alias.name` in other packages). A new name that is not a valid name, or is a keyword, is refused, and so is renaming anything declared in a fetched module (the cache or `vendor/`).
- **Signature help:** while a call is typed, the function's parameters, with the one being typed highlighted; for an overloaded function every version, with the one the compiler chose highlighted.
- **Quick fixes**, offered on a message:
  - remove an import that is not used;
  - add a missing import: `integer.act` or `string.act` for `Integer` and the string methods, or a file in the workspace, its `lib/` or an include folder that declares the name;
  - make a member or a name `pub` (in your own module only);
  - for an ambiguous call, one fix per version, converting the arguments that call for it (`u8(x)`);
  - for "'x' may be empty here", put the statement in `if (x.exists()) { … }`, or in `if (e.ok()) { … }` when `x` came with the error `e`;
  - turn `a == b` on strings into `a.equals(b)` (and `!=` into `!a.equals(b)`);
  - name a package like its folder;
  - for a method that is not declared, write a stub of it, after the type's last method: its parameter types from the call's arguments, its result from what the call is given to.
- **Organize imports:** file imports first, then package imports, each group alphabetical, with a blank line between; imports that are not used, and duplicates, are removed. A comment on the lines just above an import moves with it.
- **Extract a constant:** a selected constant value becomes `NEW_CONSTANT`, declared just before the statement (or, with **Extract to a file constant**, after the file's imports), typed from what the value is used as. A rename starts on it at once, so its name can be typed.
- **Inline a constant:** at a constant's use, replace the use with its value, or every use, removing the declaration.

While the text does not parse, hover, definition, completion and the outline use the last version that did.

When a file is checked on its own, outside any program listed in `action.json`, the editor cannot see the other files it may be compiled with. The errors "is not declared" and "is declared but never defined" are then shown as information instead, since the definition may be in one of those files. In a listed program they are errors, as in the compiler. Warnings and information from the compiler are shown with those severities.

### VS Code

The Action extension, in `apps/tools/vscode/action`, adds syntax highlighting for `.act` files, starts the language server, and checks `action.json`. The Particle extension beside it does the same for Particle assembly. To build the language servers and both extensions and install them (this needs Node.js 22 or later and npm, and VS Code 1.91 or later):

```sh
make vscode-install
```

Then reload any open VS Code windows. If VS Code's `code` command is not available, `make vscode-install` says so; either add it from VS Code (command palette: **Shell Command: Install 'code' command in PATH**), or install `build/action.vsix` with **Install from VSIX…** in the Extensions view. `make vscode-ext` only builds the `.vsix` files.

The extension looks for the server in the setting `action.serverPath`, then at `build/tools/action_lsp` in the workspace, then as `action_lsp` on your `PATH`. After rebuilding the server, run **Action: Restart Language Server** from the command palette.

### The project file: `action.json`

A file is checked the way the compiler would check it. By default, that means the file and everything it imports, with imports searched for in the file's own directory, the workspace root and `lib`. Since there is no linker, a program built from several files named on the command line needs to be described, along with any `-I` directories and `-D` values. That goes in `action.json` at the workspace root:

```json
{
  "action": {
    "includeDirs": ["lib", "apps/act"],
    "defines": { "DEBUG": 1, "BAUD": 115200 },
    "target": ["particle", "llvm"],
    "programFolders": ["apps/act/multi"],
    "programs": [
      { "files": ["tools/gen_main.act", "tools/gen_tables.act"] }
    ]
  }
}
```

| Key | Meaning |
|-----|---------|
| `module` | The module's name, as `{ "name": "github.com/you/project" }`. Programs made of packages need it (see [2.12](#212-packages)). |
| `requires` | The modules this module uses, and their versions (see [Modules and versions](#modules-and-versions)). The editor shows a required module that cannot be used yet, such as one not fetched, as an error on its entry. |
| `includeDirs` | Directories searched by `import`, like `-I`. The workspace root and `lib` are always searched. |
| `defines` | Constants, like `-D NAME=VALUE`. |
| `programFolders` | Folders whose subfolders are each one program: all the `.act` files in the subfolder, checked together. Adding a folder or a file needs no change to `action.json`. This repository's `action.json` names `apps/act/multi` (see [2.2](#22-multi-file-projects)). |
| `programs` | Other groups of files compiled together, listed file by file. |
| `cluster` | The cluster a `network` must fit, as `{ "cores": 8, "channels": 16 }`: how many cores, and how many channels each core has, channel 0 being the console. Default: psim's, 5 cores of 4 channels. The compiler reads it from the `action.json` nearest the program's first file. |
| `target` | The compiler programs are checked for: `"particle"` (the default), `"llvm"` (see [2.10](#210-building-for-your-computer-llvm)), or both as a list. With both, an error found for only one of them is shown as a warning that names it, such as `for llvm: 'readFifo': FIFOs are Particle hardware…`. A file with a build directive, such as `//act:build llvm`, is checked for the targets it is built for (see [2.11](#211-code-for-both-targets)). The editor also warns when a file's name says it is for a target or operating system (`name_llvm.act`) that its directive does not keep it to, or that it has no directive. Types and values shown on hover are those of the first target. |

A file in a program is checked with the rest of it; any other file is checked on its own. A file that starts with a `package` line other than `package main;` is checked with the other files of its folder, as that package. Hover, go to definition and completion follow `name.declaration` into imported packages, and completion after `name.` lists the package's `pub` names.

Paths are relative to `action.json`. A mistake in the file is shown as an error on it, and the defaults are used until it is fixed.

## 2.10 Building for your computer (LLVM)

Action programs can also be built to run on the computer you work on (64-bit macOS, Linux or Windows), through LLVM. `action_llvm` compiles Action to LLVM IR (a `.ll` file), and **`llbuild`** compiles and links it with clang (LLVM 15 or later):

```sh
make llvm-tools                       # builds build/tools/action_llvm
./llbuild hello.act --run             # builds build/llvm/hello and runs it
./llbuild main.act util.act -o build/llvm/app -O2
./llbuild app.act helpers.c -lm       # with a C source and a C library
```

| Option | Meaning |
|--------|---------|
| `-o FILE` | The program (default `build/llvm/<name>`); the `.ll` is written next to it. On Windows, `.exe` is added to a name without an extension. |
| `-I DIR`, `-D NAME[=VALUE]` | As for the compiler. |
| `-l LIB`, `-L DIR`, `file.c`, `file.o`, `file.a` | Linked in by clang. |
| `-O0` … `-O3`, `-Os` | Optimization (default `-O0`). |
| `-g` / `-g0` | Debug information (default on). |
| `-fno-bounds-check`, `-fno-reference-check` | As for the compiler. (`--stack-top` is for Particle only: the program uses the stack the operating system gives it.) |
| `--emit-llvm` | Stop after the `.ll`. |
| `--run [-- ARGS]` | Run the program; `llbuild` exits with its exit status. |
| `--debug [-- ARGS]` | Run the program in LLDB (see [Debugging with LLDB](#debugging-with-lldb)). |
| `CLANG=…`, `LLDB=…` | Use another clang, or another LLDB. |

On Windows, run `llbuild` in the shell `pdev.cmd` opens, with the LLVM installed as in Getting Started. It needs a clang that uses Microsoft's UCRT C library, as llvm-mingw's UCRT build and the official LLVM for Windows do.

The language is the same, with these differences:

- **Floating point:** `f32` and `f64` (IEEE 754 single and double precision) can be used, with literals such as `1.5`, `2.0`, `1e-3` and `6.02e23` (a digit on both sides of the point). The rules:
  - A floating-point literal is an untyped constant that takes the type it is used with, and an untyped integer constant can be used where a float is expected (`x * 2`).
  - Otherwise integers and floats do not mix, and neither do `f32` and `f64`: convert one with `f64(n)`, `s32(x)` and so on. Converting a float to an integer goes toward zero.
  - `%`, the bitwise operators and the shifts are for integers. A float is not a condition: compare it, as in `x != 0.0`.
  - Dividing by zero gives infinity or NaN, as IEEE 754 defines.
  - `const f64 PI = 3.14159;` is worked out in double precision at compile time.
  - After `...` in a C call, an `f32` is passed as a `double`, as C does, so `printf("%f", x)` works for both.

  On Particle there is `f32`, and no `f64`. `--float soft`, the default, uses the routines of `lib/float32.asm`, and `--float hard` the FPU of a core that has one. The results are the same, to the last bit, and the same as on this computer.
  - `action build`, `action run` and `action test` take the option. `run` and `test` then use a psim with an FPU, and a network's cores get one too.
  - A program made with `--float hard` stops with a fault on a core without an FPU. No board has one yet.
  - `lib/std/math` has `PI`, `E`, `sqrt`, `sin`, `cos`, `tan`, `atan`, `atan2`, `exp`, `log`, `pow`, rounding, and tests for infinity and `nan`. `sin`, `cos` and `tan` lose digits as the angle grows: keep it between -TAU and TAU.
  - `strings.toF32` reads a number, and `fmt.put` and `fmt.fixed` write one. `make test-f32` tests all of this.
- **References are 8 bytes**, so types with references are larger: use `sizeof`, not fixed numbers.
- **Arithmetic is the same as on Particle:** overflow wraps; dividing by zero gives all ones (the remainder: the dividend); a shift count is masked to 5 bits (6 for a 64-bit value).
- **`trap(N)`** exits the program with status N, so `trap(0)` is success. `main` may return a `u32`, its exit status, and may take the command line as `ref string args[]` (see [3.7](#37-functions)).
- **Run-time checks** that fail print a message to standard error and exit with 15: `action: index 5 is out of range for 'a' (length 4) at main.act:12:8`, `action: null reference in field 'next' at …` (an empty reference), or `action: out of memory at …`.
- **C functions** are declared with `extern`, and may take `...`:

  ```c
  extern s32 printf(string format, ...);
  extern s32 puts(string s);

  void main() {
      u64 big = 0x123456789A;
      printf("%llx\n", big);
  }
  ```

  A package can have a **C file** in its folder (`.c`), which is compiled and linked with every program that uses the package. Its first line can be a build directive, `//act:build llvm && macos` ([2.11](#211-code-for-both-targets)).

  A `string` is passed as `char *`, a user-defined type as a pointer to it, `u32` as `unsigned`, `s64` as `long long`. After `...`, smaller integers and `bool` are passed as `int`. An open array cannot be passed to C.
- **Particle hardware is not there:** inline assembly, `asm` prototypes, FIFOs and trap handlers are errors. An `@` address is read and written exactly as written (volatile), as are `peek8/16/32` and `poke8/16/32`; on a computer with an operating system, most such addresses are not yours to use.
- **The heap** is the C library's (`calloc`, `realloc`, `free`).
- **Debugging:** the program has full debug information, for LLDB and gdb (see [Debugging with LLDB](#debugging-with-lldb)).

`make llvm-tests` builds the test programs with `llbuild` and runs them. A test that needs Particle hardware has the line `//act:build particle` and is skipped (see [2.11](#211-code-for-both-targets)). In the same way, a test that needs what only the LLVM compiler has (such as `f32`) has the line `//act:build llvm`, and `make compiler-tests` skips it. `make lldb-tests` checks what LLDB shows of a program.

### Debugging with LLDB

```sh
./llbuild --debug main.act              # builds main.act and opens it in LLDB
./llbuild --debug main.act -- one two   # with arguments for the program
```

| LLDB command | What it does |
|--------------|--------------|
| `b main.act:12`, `b sum`, `b Point.move` | Stop at a line, in a function, in a method. |
| `run`, `continue`, `next`, `step`, `finish` | Start, go on, go to the next line, step into a call, run until the function returns and show its result. |
| `bt`, `up`, `down` | The call stack, and moving in it. |
| `frame variable` | The parameters and locals. `frame variable nums[3]`, `frame variable b.items[1].x` and `frame variable *p` show one element, one field, and what reference `p` refers to. |
| `target variable count` | A global. |
| `p total * 2`, `p twice(6)` | Work out a value, which may call a function. |

Values look as Action has them:

```
(u32[]) nums = length 5: 0, 10, 20, 30, 40
(string) name = "Ada"
(Mode) mode = STOP
(Err) e = NotFound(line: 12, mode: STOP)
(Err) fine = none
(ref Point[]) points = length 2: empty, empty
(interface Shape *) s = Square(side: 3)
```

A run-time check that fails prints its message and **stops the program at that line**, before it exits, so that its variables can be looked at.

LLDB shows names, numbers and enums by itself. The lengths and elements of heap arrays and open array parameters, the kind of an `Err`, the type of a value of an interface, and the stop at a failed check come from a small script, `apps/tools/action/lldb/action_lldb.py`. `llbuild --debug` loads it. To have it in every LLDB, add this line to `~/.lldbinit`, with the folder where the repository is:

```
command script import /path/to/Particle/apps/tools/action/lldb/action_lldb.py
```

What to know:

- `p` works out C expressions: `->` for a field through a reference (LLDB corrects a `.`), `(Mode)1` for an enum's member, and no elements of an `m[][]` parameter: use `frame variable m[1][2]` for those.
- `finish` shows an enum as its number, and nothing for a function that returns several values: they are in the caller's variables after the next line.
- A local shows zero before the line that declares it.
- **Build without `-O` to debug.** An optimized program can be debugged, and stops at failed checks too, but its lines run in another order, and a variable that is no longer needed shows as missing or with an old value.
- On a Mac, LLDB may ask for permission to debug programs: `sudo DevToolsSecurity -enable` gives it once and for all.
- In VS Code, the extension CodeLLDB debugs a program built with `llbuild`; a configuration for it in `.vscode/launch.json`:

  ```json
  {
      "type": "lldb",
      "request": "launch",
      "name": "Action program",
      "program": "${workspaceFolder}/build/llvm/main",
      "initCommands": ["command script import ${workspaceFolder}/apps/tools/action/lldb/action_lldb.py"]
  }
  ```

## 2.11 Code for both targets

A program can be written for both compilers. Two things help: a **build directive**, which says which targets a whole file is for, and **target constants**, for small differences inside a file that is shared.

### Build directives

A file that only makes sense for some targets says so on a line of its own, before its first `import` or declaration:

```c
//act:build llvm

// console_llvm.act - console output through the C library
extern s32 puts(string s);

void print(string s) {
    puts(s);
}
```

```c
//act:build particle

// console_particle.act - console output through FIFO 0
void print(string s) {
    u32 i = 0;
    while (s[i] != 0) {
        writeFifo(0, s[i]);
        i = i + 1;
    }
}
```

A program can import both. Each compiler sees only the file meant for it, so `extern` never reaches Particle and FIFOs never reach LLVM:

```c
import "console_particle.act";
import "console_llvm.act";

void main() {
    print("hello world\n");
}
```

The rules:

- A build is a target and an operating system. The targets are `particle` and `llvm`. The operating systems are `none` and `particleman` for Particle, and `macos`, `linux` and `windows` for LLVM, which builds for the computer it runs on. So the builds are `particle` with `none` or `particleman`, and `llvm` with `macos`, `linux` or `windows`. A Particle build is for `particleman` when `--type` says so (`program`, `module`, `monitor`, `library` or `driver`), and otherwise for `none`.
- The directive is an expression of those names with `!`, `&&`, `||` and parentheses. `!` binds tightest, then `&&`, then `||`: `//act:build llvm && (macos || linux)`, `//act:build !particle`.
- It is written `//act:build`, with no space after `//`: `// act:build` is an ordinary comment. Only comments and blank lines may come before it, and a file has at most one.
- A file whose directive is false for the build is **left out entirely**. It is read only as far as the directive: it is not parsed or checked, and its declarations do not exist for that build. Importing it adds nothing.
- It is an error when every file named on the command line is left out (`no source files are built for llvm on macos`).
- A misplaced or repeated directive, an unknown name (such as a misspelled `llmv`) and a directive that can never be true (`particle && macos`) are errors.

By convention a file for one target or operating system says so in its name, after the last `_`: the target first, then the operating system, as in `console_llvm.act`, `console_particle.act`, `clock_macos.act`, `clock_llvm_linux.act` and `clock_windows.act`. Only the directive decides what is built; the editor warns when a file's name and its directive disagree (see [2.9](#29-editor-support)).

### Target constants

`pbuild` and `llbuild` define these constants (with `-D`) for every build:

| Constant | `pbuild` | `pbuild` for ParticleMan | `llbuild` on macOS | `llbuild` on Linux | `llbuild` on Windows |
|----------|----------|--------------------------|--------------------|----------------------|----------------------|
| `COMPILER_TARGET_PARTICLE` | 1 | 1 | 0 | 0 | 0 |
| `COMPILER_TARGET_LLVM` | 0 | 0 | 1 | 1 | 1 |
| `COMPILER_OS_NONE` | 1 | 0 | 0 | 0 | 0 |
| `COMPILER_OS_PARTICLEMAN` | 0 | 1 | 0 | 0 | 0 |
| `COMPILER_OS_MACOS` | 0 | 0 | 1 | 0 | 0 |
| `COMPILER_OS_LINUX` | 0 | 0 | 0 | 1 | 0 |
| `COMPILER_OS_WINDOWS` | 0 | 0 | 0 | 0 | 1 |

They come after any `-D` of your own, so they cannot be overridden. A constant condition decides at compile time, and the branch that is not taken is not checked, so it may use what only the other target has:

```c
void main() {
    print("hello world\n");
    if (COMPILER_TARGET_PARTICLE) {
        trap(0);        // end the run in psim; on LLVM, main returns
    }
}
```

The compilers themselves (`build/tools/action` and `action_llvm`) do not define them: a program that uses them and is compiled without `pbuild` or `llbuild` needs the same `-D` options.

## 2.12 Packages

A larger program can be divided into **packages**. A package is a folder of `.act` files that all start with the same `package` line. Its declarations are private to it unless they are marked `pub`, and other packages use them through the package's name: `geometry.Point`, `geometry.init(p, 1, 2)`.

### The module

Packages are found through the **module**, which is named in `action.json` (see [2.9](#the-project-file-actionjson)):

```json
{
  "action": {
    "module": { "name": "github.com/jockm/Particle" }
  }
}
```

A package's **import path** is the module's name followed by the package's folder inside `action.json`'s folder. In this repository, the folder `apps/act/packages/geometry` is the package `github.com/jockm/Particle/apps/act/packages/geometry`. Imports always give the full path, even between packages of the same module. Packages of other modules are imported the same way, by their full path, once the module is listed in `requires` (see [Modules and versions](#modules-and-versions) below). Importing a package when `action.json` names no module is an error.

### A program made of packages

The program's own files (those named on the command line) start with `package main;`. Only then can they import packages:

```c
package main;

import "github.com/jockm/Particle/apps/act/packages/geometry";
import "github.com/jockm/Particle/apps/act/packages/report" as rep;

void main() {
    geometry.Rect r;
    geometry.init(r.min, 1, 2);
    u32 a = rep.summarize(r);
}
```

A package import gives a folder, not a file, and makes its package's `pub` declarations available as `name.declaration`. The name is the one in the package's `package` line, or the name after `as`. Every use of an imported name has that form: an import name cannot be used on its own, and two imports of a file cannot have the same name. An import name cannot be a built-in name or a name declared in the same package, and a local variable cannot hide it. An import that is never used is a warning.

`lib/string.act` and `lib/integer.act` are the **prelude** of a program with packages: they are loaded first, and the string methods and `Integer` can be used everywhere without an import. Only the prelude functions the program uses (calls, takes as a value, or refers to as a method) are compiled into it.

### Writing a package

```c
// apps/act/packages/geometry/geometry.act
package geometry;

pub type Point {
    pub u32 x;
    pub u32 y;
};

pub const u32 UNIT = 1;
pub u32 created;            // others may read and assign it

u32 scale(u32 v) {          // private to the package
    return v * UNIT;
}

pub void init(Point p, u32 x, u32 y) {
    p.x = scale(x);
    p.y = scale(y);
    created = created + 1;
}
```

- The `package` line comes first in each file, and every `.act` file in the folder must give the same name. The name is letters and digits, starting with a letter. By convention it is the folder's name; the editor warns when it is not. Folder names in an import path follow the same rule.
- The files of a package see each other's declarations, private ones too, without a prefix.
- `pub` goes in front of a function (including an `asm` or `extern` prototype), a type, a type alias, a function type, a constant, an enum or a global. A `pub` enum makes its members visible. `pub` cannot be put on `main` or on a trap handler, and only on declarations outside functions.
- The members of a type are visible outside its package only when they are `pub` too: a field (`pub u32 x;`), a method (`pub void Point.move(...)`), a static function (`pub static ...`) and a constant of the type (`pub const ...`). Giving a field a value by name, in `{...}` or `create(...)`, counts as using it.
- A `pub` declaration cannot use a private type of its package, in its parameters, its result, its fields or its type: an importer could not name it.
- A **method** must be declared in its type's own package.
- A package can have a `void init()`, which runs before `main`, and a `void teardown()` (see [below](#a-packages-start-and-end-init-and-teardown)).
- A package cannot declare `main`, and packages cannot import each other in a cycle.
- `import "file.act";` still works inside a package: the file **joins the importing package**, and its declarations are private to it. For example, a type declared in such a file is the package's own and not `pub`, so a `pub` function cannot take one. A file that starts with a `package` line cannot be imported as a file.
- `-D NAME=VALUE` sets a constant called `NAME` in any package.

### A package's start and end: `init` and `teardown`

A package that must build something before it is used, such as a table on the heap, does it in `void init()`:

```c
package tables;

pub u32 squares[];

void init() {                       // runs once, before main
    squares = u32.createArray(10);
    for (u32 i : 0..squares.len) squares[i] = i * i;
}

void teardown() {                   // runs when a library or a mini program ends
    squares.destroyArray();
}
```

- Nothing calls them but the program's own start and end: calling one, or using it as a value, is an error, and it cannot be `pub`. With parameters or a result, `init` and `teardown` are functions like any other (`geometry.init` above).
- A package has one `init` and one `teardown` at most, in any of its files. A program's own files can have them too, also without a `package` line.
- **The order:** first the global strings on the heap get their starting values, in every package (see [3.9](#39-arrays-strings-and-slices)). Then each package's `init` runs, after those of the packages it imports; the program's own is the last, just before `main`. `teardown` runs in the opposite order. A package without them costs nothing.
- **`init` runs** before `main`; in a ParticleMan mini program, before `ModuleMain`; in a dynamic library, at the first call of any of its functions. No `mbox` handler runs before `init` is done, so it cannot wait for one.
- **`teardown` runs** only where memory stays behind: before core 0 frees a dynamic library, and when a mini program's `ModuleMain` returns. It does not run in an ordinary program, whose memory goes with it, nor when a mini program is stopped, faults, or calls `particleman.exit()`: what it has on the heap then stays behind.
- **In a dynamic library neither may call the OS** (`particleman.print`, `sleep`, ...), nor a function of another dynamic library: in core 0 another program would run meanwhile, and could call the library half set up. The compiler follows the calls they make and reports one that does. It cannot follow a function value or assembly, so the rule there is yours to keep. In programs and mini programs `init` may call the OS.

### Names in the output

The program's own declarations keep their names. A package's declarations are given **internal names** made of the package's folder path inside the module, `..`, and the name: the function `init` of `apps/act/packages/geometry` is the label `_apps.act.packages.geometry..init` in Particle assembly, and `@"act.apps.act.packages.geometry..init"` in LLVM IR. A package of another module uses its full import path instead, with `/` written `.`, `.` written `_` and `-` written `__`: `print` in `github.com/jockm/plib/console` is `_github_com.jockm.plib.console..print`. Assembly code calls a package's function by that label. `asm` and `extern` prototypes keep their plain names, because they name a label or a C function. Error messages and the editor show these names as the source writes them, `geometry.init`.

In this repository the test packages are in `apps/act/packages/`, and `apps/act/test/test_packages.act` uses them.

### Modules and versions

A **module** is a collection of packages that is shared and versioned as one unit, usually one git repository. Your program is a module, named in its `action.json`, and so is each library it uses. A module lists the modules it uses under `requires`:

```json
{
  "action": {
    "module": { "name": "github.com/jockm/firmware" },
    "requires": {
      "github.com/jockm/plib": { "version": "v1.4.0" },
      "github.com/jockm/proto": { "path": "../proto" }
    }
  }
}
```

The program then imports a library's packages by their full path, `import "github.com/jockm/plib/console";`, exactly as it imports its own. Versions appear only in `action.json`, never in the source.

**Module names** follow Go's rules. A name is parts separated by `/`. Each part is letters and digits, with single `.` or `-` between them. A module that is fetched has a dot in its first part, which names its server: `github.com/jockm/plib`. The package folders inside a module follow the rule for folders above (letters and digits, starting with a letter).

**Versions** are git tags of the form `vMAJOR.MINOR.PATCH`, such as `v1.4.0`, optionally with a pre-release part (`v1.5.0-beta.1`). They are ordered as semantic versioning orders them.

**Which version is used.** Each module states the *lowest* version it needs of each module it uses. A build uses, for each module, the highest of the versions asked for anywhere in the requirement graph (Go's *minimal version selection*). The same requirements always give the same versions, and a build never picks up a newer release by itself: to move to a newer version, raise the number in `action.json`. A build can use only one major version of a module; if two modules need different major versions (`v1.x` and `v2.x`), that is an error naming both.

**An entry of `requires`:**

| Key | Meaning |
|-----|---------|
| `version` | The lowest version needed. |
| `commit` | A commit to use instead of a version: its hash, or at least its first 7 characters (see below). |
| `git` | The repository to fetch from, when it is not `https://` followed by the module path (a private server, say). |
| `path` | A folder (relative to `action.json`) to use instead of a fetched version, so you can work on a library and a program that uses it at the same time. The folder's `action.json` must name the same module. A `path` counts only in the main module's `action.json`; in a library's, it is ignored. |

An entry has exactly one of `version`, `commit` and `path`.

**Commits.** A commit that has no version tag of its own is given a version the way Go does, ordered just after the latest version tag before it and before the next release. After `v1.2.3`, the commit `abcdef123456…` made at 19:00:00 UTC on 17 November 2026 is `v1.2.4-0.20261117190000-abcdef123456`. With no tag before it, it is `v0.0.0-20261117190000-abcdef123456`; after a pre-release tag such as `v1.3.0-beta.1`, it is `v1.3.0-beta.1.0.20261117190000-abcdef123456`. A commit that is tagged is its tag's version. `action --fetch` works this out with git and records it in `action.sum` (a line `path commit:abcdef1 version`), so builds know it without git; `action.json` is not changed. That version then takes part in choosing versions like any other: a requirement of `v1.3.0` elsewhere wins over a commit after `v1.2.3`.

**Fetching.** The compiler never uses the network while building. Fetching is a separate step:

```sh
action fetch         # or action --fetch; in Particle: make deps
```

It fetches every version the requirement graph needs into the cache and records a checksum of each one in **`action.sum`**, next to `action.json`. **Fetching needs git**, which the compiler runs to fetch each version (`git clone` of its tag). Other version control systems may be supported in the future. The cache is `~/.cache/action`, or the folder named by the `ACTION_CACHE` environment variable. A cached version is in a folder named for its path and version (`~/.cache/action/github.com/jockm/plib@v1.4.0`), and its files are read-only, so it can't be edited by accident.

**`action.sum`** has one line per module version: its path, its version and a SHA-256 checksum of its files, and one line per commit named in a `requires` entry, giving the version it was given. It is written by `action --fetch`; commit it with the project. A build checks every cached module it uses against it. When a version's contents no longer match (its tag was moved to other code, or the cache was changed), the build and `--fetch` stop with an error showing both checksums. Find out why before changing `action.sum`.

**`vendor/`.** To build without the cache, for example offline, or to keep exactly the code a build used for years:

```sh
action vendor        # or action --vendor; in Particle: make vendor
```

It copies the versions the build uses into `vendor/<module path>/` and lists them in `vendor/modules.txt`. When `vendor/` exists, builds use it and nothing else; when `action.json` asks for something `vendor/` does not have, the build says to run `action --vendor` again. Commit `vendor/` if you use it.

**Checking.** `action --verify` checks the cached versions listed in `action.sum`, and the contents of `vendor/`, against `action.sum`, without the network. It reports each one and exits with an error status if any does not match.

All three modes work on the module whose `action.json` is in the current folder or above it, and take no source files. `action_llvm` has the same modes, so a project built only with LLVM needs nothing else. `pbuild` and `llbuild` never fetch.

**Messages.** Whenever something has to be fetched or vendored first, the message names the module, the version and the command to run, for example:

```
main.act:2:8: module github.com/jockm/plib v1.4.0 is not fetched; run 'action --fetch' (in Particle: make deps)
```

A module that is imported but not listed in `requires` gets a message saying to add it there and then fetch. A library module must have an `action.json` that names it, and what other modules use from it must be packages: a file import (`import "x.act"`) names a file, not a module path, so it does not import from another module.

In this repository, `make deps-tests` tests fetching, vendoring and building with modules, using git repositories it creates in a temporary folder.

## 2.13 Tests

A **test** is a function in a file whose name ends `_test.act`, in the package it tests, so it sees that package's names that aren't `pub` too:

```c
package strings;

import "github.com/jockm/Particle/lib/std/testing";

void testTwice(testing.T t) {
    t.equal(twice(4), 8, "twice(4)");
    t.expect(twice(0) == 0, "twice(0) is 0");
}
```

Its name is `test`, alone or with a capital letter, a digit or `_` after it, and it takes a `testing.T`. A normal build leaves the test files out. `action test` builds a program of the package and its tests, and runs it:

```sh
build/tools/action test lib/strings                   # the package in that folder
build/tools/action test --target llvm lib/strings     # the same tests, on your computer
build/tools/action test ./...                         # every package with tests, here and below
```

```
testTwice ... ok
testTrim ... 
  lib/strings/trim_test.act:12: trim: got ' hi', wanted 'hi'
  FAILED
2 tests: 1 ok, 1 failed
```

| Method | Does |
|---|---|
| `t.expect(cond, what)` | Fails when `cond` is false. `what` says what was expected. |
| `t.equal(got, wanted, what)` | Fails when the two are not the same, and shows both. For the integer types and `string`. Both have the same type; convert one when they don't (`u32(x)`). |
| `t.fail(what)` | Fails. |
| `t.stop(what)` | Fails, and ends the test. Only in the test function itself: another function uses `t.fail`, and returns. |
| `t.log(what)` | Shows a text. |
| `t.golden(name, text)` | Fails when `text` is not the same as the file `testdata/<name>` in the package's folder. `action test --update` writes the file. |

- After a failure the test goes on, except with `t.stop`. `t.failed` says whether anything in it has failed.
- A failure is shown with the file and line of the call. A function that a test calls with its `t` shows the line in that function.
- **A test that ends the program**, by a failed run-time check for example, has failed. The tests after it don't run, and the last line counts them.
- **The exit status** is the number of tests that failed, at most 100. It is 1 when the tests don't compile.
- **A program** (`package main;`) can have tests too: its own `main` isn't run.
- What the package prints is shown with the test that was running.
- In psim, a test program has 1 MB of memory (`--stack-top` changes that) and stops after 100,000,000 cycles (`--max-cycles N`).
- **`--exec "COMMAND"`** runs each test program with a command of yours, which gets the program's name as its last argument and passes on what the program writes.
- **On ParticleMan:** `--type program --exec "COMMAND"` builds the tests as ParticleMan programs. `apps/particleman/kernel/exec_program.py` is such a command: it runs a program on ParticleMan in psim. `make test-std-particleman THINSRV=<path to thinsrv>` tests the standard library so.
- `action help test` lists the options.

## 2.14 The standard library

The packages in `lib/std` are imported as `github.com/jockm/Particle/lib/std/<name>`. `make test-std` runs their tests on bare Particle and on your computer, and `make test-std-particleman` on ParticleMan.

| Package | What |
|---|---|
| `os` | Files, directories, the environment, the arguments, running other programs, the time |
| `io` | Readers and writers, buffers, lines, whole files, the program's own output |
| `strings` | A text that grows (`Builder`), looking in texts, changing them, splitting and joining them, reading numbers |
| `fmt` | Writing numbers and texts to any writer: decimal, hexadecimal, with a width |
| `collections` | `List`, `Map` and `Set` of any type, sorting, searching |
| `path` | The parts of a path, joining, cleaning, the way from one to another |
| `flag` | Reading the command line, and the help for it |
| `glob` | Matching names with `*` and `?` |
| `scan` | Going through a text a character at a time, for lexers and parsers |
| `regex` | Regular expressions |
| `json` | Reading and writing JSON |
| `sha256` | The SHA-256 of bytes and of files |
| `math` | Calculating with `f32` (see [2.10](#210-building-for-your-computer-llvm)) |
| `testing` | Tests (see [2.13](#213-tests)) |

```c
package main;

import "github.com/jockm/Particle/lib/std/io";
import "github.com/jockm/Particle/lib/std/os";

// Shows the lines of a file.
Err show(string path) {
    (io.BufReader r, Err e) = io.open(path);
    if (e.failed()) return e;
    defer r.destroy();                       // closes the file too
    string line[200];
    while (true) {
        (bool more, e) = r.readLine(line);
        if (e.failed()) return e;
        if (!more) return Err.none;
        io.out.line(line);
    }
}

void main() {
    Err e = show("notes.txt");
    if (e.is(os.NotFound)) io.err.line("there is no notes.txt");
}
```

### `os`

| Call | Does |
|---|---|
| `(os.File f, Err e) = os.open(path, flags)` | Opens a file. `flags` is `os.Read`, `os.Write` or both, and with them `os.Create`, `os.Truncate` or `os.Append`, added together. |
| `f.read(buf)`, `f.write(buf)` | `(u32, Err)`: how many bytes were read (0 at the end) or written, which may be fewer than there are. |
| `f.readWithin(buf, milliseconds)` | As `read`, but it waits at most so long, or not at all with 0. The error is a `TimedOut` when nothing came. For the console, a pipe or a connection; a file never waits. |
| `f.seek(position)` | `(u32, Err)`: goes on at a place in the file. |
| `f.close()`, `f.destroy()` | `close` says whether it worked. `destroy` closes the file if it is open, and frees it. |
| `os.std(os.StdOut)` | The program's own files: `StdIn`, `StdOut`, `StdErr`. |
| `os.stat(path, info)` | Fills an `os.Info`: `size`, `kind` (`os.Kind.FILE`, `DIR`, `DEVICE`, `OTHER`), `modified` (seconds since 1970). |
| `os.remove(path)`, `os.rename(from, to)`, `os.makeDir(path)` | Each gives an `Err`. `remove` takes a file or an empty directory. |
| `(os.Dir d, Err e) = os.openDir(path)`, `d.next(name)` | `next` gives `(bool, Err)`: the name of the next entry, or false at the end. `d.destroy()` closes it. |
| `os.currentDir(out)`, `os.changeDir(path)` | The current directory. |
| `os.argCount()`, `os.arg(i, out)`, `os.getEnv(name, out)` | The arguments (0 is the program's name) and the environment. `getEnv` gives `(bool, Err)`: whether it is set. |
| `os.run(program, args)` | `(u32, Err)`: runs a program, waits, and gives its exit status. `os.runWith(program, args, in, out, errors)` gives it other files for its input, its output and its messages. |
| `os.consoleMode(mode)` | `(u32, Err)`: how the console gives its keys, and how it did before. `os.ConsoleNormal`: a line at a time, shown as it is typed. `os.ConsoleRaw`: each key as it is typed, not shown, Ctrl-C (3) among them. When the program ends, the console is as it was. |
| `os.now()`, `os.exit(status)` | `(u32, u32)`: seconds since 1970 and milliseconds. Ends the program. |

- **The errors** are kinds that embed `os.OsErr`, whose `code` is the system's own number: `NotFound`, `Exists`, `NotEmpty`, `Denied`, `NoSpace`, `NoMemory`, `InUse`, `Unsupported`, `Interrupted`, `TimedOut`, `BadArgument`, `IsDirectory` (a `BadArgument`), `ReadOnly` (a `Denied`), `TooLong` and `Failed`. A text that doesn't fit in the string it is for is a `TooLong`.
- **Sizes and positions are `u32`**: files up to 4 GB.
- **`consoleMode`** gives an `Unsupported` when the program's input is no terminal, on macOS and Linux. On ParticleMan, `Ctrl-\` stops the program in raw mode too, and a `readWithin` can take up to 100 ms longer than asked.
- **On bare Particle** (without an operating system) only the console works: `StdIn`, `StdOut` and `StdErr` are FIFO 0. Everything else gives `os.Unsupported`, so a program that uses these packages compiles there, and `now` is 0.
- **On ParticleMan** `run` takes a path, or a name without a `/`, which is `/boot/prog/<name>.prg`. More kinds of errors, each a `Failed`, are there only: `NoAnswer`, `NoWorker`, `BadProgram`, `NotRunning`, `NoChannel`, `PipeClosed` and `NoConnection`; `os.fromCode(code)` makes the error for a number of the kernel or of a driver, and `os.codeOf(e)` gives the number.
- **`rename`** replaces a file that has the new name. On ParticleMan, not when the two names differ only in upper and lower case.
- **On ParticleMan**, the messages (`StdErr`) go to the console or the program's window, or where `err>` in the shell says. `runWith` closes the files that it gives to the program. For the output and the messages in one file, give it the same file twice.
- Windows is not there yet.

### `io`

| Name | Is |
|---|---|
| `io.out`, `io.err` | The program's output and messages: `io.out.put(text)`, `io.out.line(text)`. |
| `io.Reader`, `io.Writer` | Interfaces with `read` and `write`, as an `os.File` has them. |
| `io.open(path)` | `(io.BufReader, Err)`: a file to read, with a buffer: `readLine(line)`, `next()` for one byte, `read(buf)`. |
| `io.create(path)` | `(io.BufWriter, Err)`: a new file to write, with a buffer: `put(text)`, `putByte(c)`, `write(buf)`, `flush()`. |
| `io.readText(path)`, `io.readFile(path)`, `io.readAll(reader)` | Everything, as a heap string or a heap array of bytes, with an `Err`. |
| `io.writeText(path, text)`, `io.writeFile(path, data)` | A whole file. |
| `io.writeAll(writer, data)`, `io.put(writer, text)` | Write all of it, however little the writer takes at a time. |

- **A `BufReader` keeps its reader**, and a `BufWriter` its writer: `io.BufReader r = io.BufReader.create(from: f);`. After that `f` can't be used, and `r.destroy()` destroys it.
- **`put` and `putByte` of a `BufWriter` keep an error for `flush`.** Call it at the end, and test it. `destroy` writes what is left too, but can't say whether that worked.
- `readLine` leaves out the end of the line, `\n` or `\r\n`. When a line doesn't fit, `line` has its start, and the error is an `os.TooLong`; the next call reads the next line.

### `strings`

```c
strings.Builder b;
b.put("line ");
b.put(n);                                // a number, a text or a bool
b.put(": 0x");
b.hex(address, 8);
io.out.line(b.text);
b.destroy();
```

| Call | Does |
|---|---|
| `b.put(v)`, `b.putByte(c)`, `b.write(bytes)` | Add to a `strings.Builder`. `b.write(text[2..5])` adds a part of a text. |
| `b.right(v, width)`, `b.left(text, width)`, `b.hex(v, width)`, `b.hexLower(v, width)` | The same as in `fmt`, below. |
| `b.text`, `b.length()`, `b.clear()` | The text so far, its length, and starting again with the same memory. |
| `b.take()` | The text as a heap string of its own. The `Builder` is empty after it. |
| `startsWith`, `endsWith`, `contains` `(text, part)` | `bool` |
| `indexOf(text, part)`, `indexOf(text, part, from)`, `lastIndexOf(text, part)` | `s32`: the place, or -1. |
| `trim(s)`, `trimEnd(s)`, `toLower(s)`, `toUpper(s)` | Change the string itself. Letters are those of ASCII. |
| `replace(b, text, old, with)`, `join(b, parts, between)` | Add the result to a `Builder`. |
| `split(text, separator)`, `words(text)` | The parts, as `ref string[]`, an array of heap strings. To free it: `strings.destroyEach(parts); parts.destroyArray();` |
| `copy(text, from, to)` | A part of a text, as a heap string. |
| `toU32`, `toS32`, `toU64`, `toS64` `(text)` | The number and an `Err`: `123`, `-5`, `0xFF`, `0b1010`, `1_000_000`. The error is a `strings.BadNumber`, with the place `at`, or a `strings.OutOfRange`. |
| `toF32(text)` | The same for an `f32`: `1.5`, `-2`, `6.02e23`, `inf`, `nan`. It is the nearest `f32` to the first 19 digits. One that is too large gives `strings.OutOfRange`. |
| `isSpace`, `isDigit`, `isLetter`, `lower`, `upper`, `digitOf` `(c)` | One character. |

- `b.text` is there after the first `put`, also of `""`. Read it, and don't change it. It is another string after the next `put` that makes it grow, so don't keep it.

### `fmt`

It writes values as text to any `io.Writer`: `io.out`, a file, an `io.BufWriter`, a `strings.Builder`, or a type of your own. There are three ways, and they write the same.

**A text with values in it, `$"..."`.** The file needs `import "github.com/jockm/Particle/lib/std/fmt";`. In braces is any expression, and after a colon its format:

```c
io.out.put($"{name:10}{count:6}  at 0x{address:x8}\n");
io.out.line($"{hours:02}:{minutes:02}, {celsius:.1} degrees");
```

| Format | Gives | In the chain |
|---|---|---|
| `{x}` | The value as it is: a number in decimal, an `f32` with 6 places, a text, `true` or `false` | `put(x)` |
| `{x:8}` | 8 wide, filled with spaces: a number at the right, a text at the left | `put(x, 8)` |
| `{x:<8}`, `{x:>8}` | 8 wide, at the left or at the right | `left(x, 8)`, `right(x, 8)` |
| `{x:08}` | A number 8 wide, with zeros in front of its digits. Its sign counts too: `-0000042` | `zeros(x, 8)` |
| `{x:x8}`, `{x:X8}` | In hexadecimal, with zeros up to 8 digits, in small or capital letters. `{x:x}` has no zeros. A negative number is written as the bits of its type: `{n:x}` of an `s8` with -1 is `ff` | `hexLower(x, 8)`, `hex(x, 8)` |
| `{f:.2}`, `{f:8.2}`, `{f:08.2}` | An `f32` with 2 places, rounded (a half goes up); 8 wide; 8 wide with zeros | `fixed(f, 2)`, `fixed(f, 2, 8)`, `zeros(f, 8, 2)` |
| `{c:c}` | The character with that code | `putByte(c)` |
| `{{`, `}}` | A plain `{` and `}` | |

What is longer than its width is written whole. Each value is checked when the program is compiled. The text is written in the program: for one that is made while it runs, use the chain.

A `$"..."` can be in these places:

| Written | Does |
|---|---|
| `to.put($"...")`, `to.line($"...")`, `fmt.put(to, $"...")` | Writes the parts straight to the Writer `to`, one after the other. Nothing is put on the heap, but for an `f32` with a width. `line` adds a `\n`. |
| `string s[] = $"...";` | Makes a heap string, which you destroy. |
| `string s[32] = $"...";` | Fills a buffer. What doesn't fit is cut off. The text is on the heap while it is made. |

Anywhere else it is an error, such as an argument of another function: give it a name first, with one of the last two. A global can't start with one.

**The chain.** `fmt.to(w)` starts it, and each call gives the Writer back for the next one:

```c
fmt.to(w).put("x=").put(x).put(", at ").hex(address, 8).put("\n");
```

**A value of your own type** is written by its method `show`, in a `$"{p}"` and by `put(p)`:

```c
type Point { s32 x; s32 y; }

pub void Point.show(io.Writer to) { to.put($"({this.x}, {this.y})"); }
```

An `Err` is written as its text.

**Single functions** write one value each: `fmt.put(to, v)`, `fmt.fixed(to, v, places)`, `fmt.right(to, v, width)`, `fmt.left(to, text, width)`, `fmt.hex(to, v, width)`, `fmt.hexLower(to, v, width)` and `fmt.putByte(to, c)`.

None of them gives an error. A `Builder` has none, and an `io.BufWriter` keeps it for its `flush`: write to a file through one. The first 17 digits of an `f32` that count are exact.

### `collections`

```c
type Names = [T = string] collections.List;
type Ages = [K = string, V = u32] collections.Map;

void main() {
    Names names;
    names.add("Bo");
    names.add("Ann");
    names.sort();
    for (string name : names) io.out.line(name);

    Ages ages;
    ages.put("Ann", 41);
    if (ages.has("Ann")) fmt.put(io.out, ages.get("Ann"));
    names.destroy();
    ages.destroy();
}
```

A collection starts empty and needs nothing before its first use. `x.count` is how many items it has.

| `List` | Does |
|---|---|
| `add(x)`, `insert(i, x)`, `set(i, x)` | At the end; before the item at `i`; in the place of it, which is destroyed. |
| `get(i)`, `last()` | The item, which stays the list's. A place that isn't there stops the program, as an array's index does. |
| `take(i)`, `pop()` | Take the item, or the last one, out of the list. It is yours then. |
| `remove(i)` | Takes it out and destroys it. |
| `indexOf(x)`, `contains(x)` | By `equals`. `indexOf` gives an `s32`, -1 for none. |
| `sort()`, `sortBy(before)` | Items of which neither comes first stay in their order. |
| `search(x)`, `searchBy(x, before)` | In a sorted list: `(u32, bool)`, the place and true, or the place where it would be and false. |
| `reserve(n)` | Makes room for `n` items at once. |

| `Map` and `Set` | Do |
|---|---|
| `map.put(k, v)`, `set.add(x)` | `put` replaces the value of a key that is there, and destroys the old one. `add` gives false when `x` was there. |
| `map.get(k)` | The value, which stays the map's. Without that key it is 0, or an empty reference: test it with `exists()`, or ask `has` first. |
| `map.has(k)`, `set.has(x)` | `bool` |
| `map.remove(k)`, `set.remove(x)` | Removes and destroys it; false when it isn't there. |
| `for (K k, V v : map)`, `for (V v : map)`, `for (T x : set)` | In the order of adding. |

- **A collection owns what is in it.** A string is copied into it. A value of a type of your own is the collection's once it is added, so don't destroy it yourself. When it is in two collections, one of them must `forget` it.
- `clear()` destroys the items and keeps a list's memory; `destroy()` gives all memory back, and the collection can be used again; `forget()` makes it empty and destroys nothing.
- **A key**, or an item of a `Set`, is a number, a `bool`, an enum, a string, or a type with the methods `equals` and `hash`. Don't change one that is in the collection.
- **`sort()` uses the order that the items have**, their `compare`. Numbers and strings have it. A type of your own declares it, and `sortBy` takes any other order:

  ```c
  s32 Card.compare(Card other) { return this.rank.compare(other.rank); }

  cards.sort();
  cards.sortBy(fn(Card a, Card b) -> bool { return a.name.len < b.name.len; });
  ```

- **For arrays** there are templates: `type sortWords = [T = u32] void collections.sort(ref T[]);`, and `sortBy(ref T[], fn(T, T) -> bool)` and `(u32, bool) search(ref T[], T)`. This `sort` uses no memory, but items of which neither comes first may change places.
- LLDB shows what is in each of them.

### `flag`

A program says which options it has, and asks what it was given:

```c
void main() {
    flag.Flags f;
    f.usage("copy [options] FROM TO");
    f.option("-v", "--verbose", "say what it does");
    f.value("-o", "--output", "FILE", "where the result goes");
    f.parse();
    if (f.has("--verbose")) io.out.line(f.get("--output"));
    for (string file : f.rest) io.out.line(file);
    f.destroy();
}
```

| Call | Does |
|---|---|
| `f.option(short, long, help)`, `f.value(short, long, name, help)` | Declare an option, without and with a value. Either name can be `""`. |
| `f.parse()` | Reads the program's arguments. When one is wrong it says so, and the program ends with status 2. `-h` and `--help` show the help. |
| `f.has(name)`, `f.count(name)` | Whether it was given, and how many times. `name` is either of its names; one that isn't declared stops the program. |
| `f.get(name)`, `f.all(name)` | The last value, or `""`; and all of them, as a `collections.List`. They stay the `Flags`'. |
| `f.rest`, `f.before` | The arguments that are no options, and how many of them came before a `--`. |
| `f.read(args)`, `f.problem()`, `f.help(writer)` | What `parse` is made of: read a list of arguments (false when one is wrong), what was wrong, and the help. |

- A value can be given as `-o FILE`, `-oFILE`, `--output FILE` or `--output=FILE`. Short options are not put together: `-vx` is not `-v -x`.
- After `--` everything is in `f.rest`, whatever it starts with. `-` alone is there too.

### `path` and `glob`

| Call | Gives, for `a/b.act` |
|---|---|
| `path.dir(p)`, `path.base(p)`, `path.ext(p)`, `path.withoutExt(p)` | `a`, `b.act`, `.act`, `a/b` |
| `path.join(a, b)` | `a/b`; `b` alone when it is absolute |
| `path.clean(p)` | The shortest path to the same place: `a/../b/./c` gives `b/c`. |
| `path.relative(p, from)` | The way from a directory: `a/b` from `a/c` gives `../b`. |
| `path.absolute(p)` | `(string[], Err)`: from the root |
| `path.isAbsolute(p)` | `bool` |
| `glob.matches(text, pattern)` | `bool`: `*` is any characters or none, `?` any one. |
| `glob.isPattern(text)` | `bool`: whether it has a `*` or a `?`. |

The functions of `path` that give a string give a heap string of its own, for you to destroy. Paths have `/`; those of Windows (`C:\`) come with `os` for Windows.

### `scan`

```c
scan.Scanner s;
s.start("width = 0x20;");
string name[32];
if (s.ident(name)) {
    s.skipSpace();
    if (s.accept("=")) {
        s.skipSpace();
        (u64 v, Err e) = s.number();
    }
}
s.destroy();
```

| Call | Does |
|---|---|
| `s.start(text)` | Starts at the beginning of a text, of which it keeps a copy. |
| `s.peek()`, `s.ahead(n)`, `s.atEnd()` | The next character, the one `n` places after it (0 at the end), and whether there is none left. |
| `s.next()` | The next character, and goes past it. |
| `s.accept(text)`, `s.isNext(text)` | Whether this text comes next. `accept` goes past it. |
| `s.ident(name)`, `s.number()` | A name (`bool`), and a number (`(u64, Err)`, as `strings.toU64` reads it). |
| `s.skipSpace()`, `s.skipBlanks()`, `s.skipLine()` | Past spaces and ends of lines; past spaces on this line; to the end of the line. |
| `s.at`, `s.line`, `s.column()` | Where the next character is. Lines and columns are counted from 1. |
| `s.mark(place)`, `s.back(place)` | Keep the place in a `scan.Place` (`at`, `line`, `column`), and go back to it. |
| `s.since(at)` | The text from a place up to here, as a heap string. |

### `regex`

```c
regex.Regex label = regex.must("^\\s*(\\w+):");
regex.Match m;
if (label.find(line, m)) {
    string name[] = m.group(line, 1);
    io.out.line(name);
    name.destroy();
}
m.destroy();
label.destroy();
```

| Call | Does |
|---|---|
| `regex.compile(pattern)`, `regex.compileWith(pattern, flags)` | `(regex.Regex, Err)`. The flags are `regex.IgnoreCase`, `regex.MultiLine` and `regex.DotAll`, added together. The error is a `regex.BadPattern`, with the place `at`. |
| `regex.must(pattern)`, `regex.mustWith(pattern, flags)` | The same for a pattern that is written in the program: a wrong one stops it. |
| `r.matches(text)` | `bool`: whether there is a match anywhere in the text. It is faster than `find`. |
| `r.find(text, m)`, `r.findFrom(text, at, m)`, `r.matchAt(text, at, m)` | `bool`: the first match, the first from a place on, and one that starts at that place. |
| `m.start(n)`, `m.end(n)`, `m.has(n)`, `m.group(text, n)` | Where group `n` is, whether it took part, and its text as a heap string. Group 0 is the whole match. |
| `m.next()` | Where to look for the next match: `while (r.findFrom(text, at, m)) { ...; at = m.next(); }` |
| `r.replace(b, text, with)` | Adds the text to a `strings.Builder` with every match replaced. `$1` in `with` is group 1, `$0` the match, `$$` a `$`. |
| `r.split(text)` | The parts between the matches, as `strings.split` gives them. |
| `regex.escape(b, text)` | Adds a pattern that matches just this text. |

- **What a pattern can have**: characters and `.`; sets, `[a-z_]` and `[^,]`; `\d`, `\w`, `\s` and `\D`, `\W`, `\S`; groups, `(...)` and `(?:...)`; `a|b`; `*`, `+`, `?`, `{2}`, `{2,}`, `{2,5}` (up to 1000), and a `?` after one of these for the shortest match; `^`, `$`, `\b`, `\B`; `\n`, `\r`, `\t`, `\f`, `\v`, `\x41`; and a `\` before any other sign.
- **Looking ahead and back is for one character**: `(?=[a-z])`, `(?!=)`, `(?<=\.)`, `(?<!\w)`. There are no back-references (`\1`) and no named groups.
- **It is never slow on some text.** The time grows with the length of the text times that of the pattern, whatever they are.
- A match is what Dart, JavaScript and Perl give: the first in the text, and of several there the one the pattern prefers. It differs from Dart where a repeat goes round something that can be empty, as in `(|a)+`: Dart then looks for a round that isn't.
- A character is a byte, and letters are those of ASCII.
- Making a `Regex` takes more time than using it: make it once, not in a loop.

### `json`

```c
(json.Value root, Err e) = json.parse(text);
if (e.failed()) return e;
io.out.line(root.get("action").get("target").asString());
for (string name, json.Value package : root.get("packages")) {
    io.out.line(name);
}
root.destroy();

json.Value report = json.newMap();
report.put("ok", true);
report.put("tests", 71);
report.writeIndented(io.out, "  ");
report.destroy();
```

| Call | Does |
|---|---|
| `json.parse(text)` | `(json.Value, Err)`. The error is a `json.BadJson`, with the place of the mistake, `line` and `column`, counted from 1. |
| `v.kind`, `v.isNull()` | `json.Kind.NULL`, `BOOL`, `NUMBER`, `STRING`, `LIST` or `MAP`. |
| `v.get(key)`, `v.at(i)` | The value of a key of a map, and value `i` of a list. When it isn't there, or `v` is of another kind, it is a null, so that `v.get("a").get("b")` is always safe. |
| `v.has(key)`, `v.count()` | Whether a map has the key; how many values a map or a list has. |
| `for (json.Value x : v)`, `for (string key, json.Value x : v)` | The values of a list or a map, in the order of the text. |
| `v.asString()`, `v.asBool()` | The text of a string, or `""`; `true` for `true` only. |
| `v.asU32()`, `v.asS64()` | A whole number, with an `Err`: `json.WrongKind`, or `strings.BadNumber` and `strings.OutOfRange`. |
| `v.asWritten()` | A number as it is written, such as `1.5e3`. |
| `json.newMap()`, `newList()`, `newString(text)`, `newNumber(n)`, `newBool(b)`, `newNull()` | Make a value. |
| `v.put(key, x)`, `v.add(x)` | Give a map a value, and add one to a list. `x` is a text, a number, a `bool` or a `json.Value`, which belongs to `v` then. |
| `v.write(to)`, `v.writeIndented(to, "  ")` | Write it to any writer, on one line or over several. |
| `json.quote(to, text)` | Writes a text as a JSON string. |

- What `get`, `at` and `asString` give stays the value's own: only the whole is destroyed.
- A number is kept as it is written, so that nothing is lost when it is written again. There is no `f64` on Particle, so there is no call for a number with a fraction.
- Texts are UTF-8: `\u00e9` becomes the character itself. `\u0000` is refused, as a string ends at a 0.
- A key that comes twice has its last value. Lists and maps can be 200 deep (`json.Deepest`).

### `sha256`

```c
(string sum[], Err e) = sha256.file("release.zip");
```

| Call | Does |
|---|---|
| `sha256.hex(data)` | The SHA-256 of bytes, as a heap string of 64 digits. |
| `sha256.file(path)`, `sha256.hexOf(reader)` | The same for a file, and for all that is left in a reader, with an `Err`. |
| `h.write(data)`, `h.hex()`, `h.finish(out)` | A `sha256.Hash h;` takes the bytes in parts, and is an `io.Writer`. At the end `hex` gives the digits, or `finish` puts the 32 bytes in `out`. Then it starts again. |

---

# Part 3: Reference

## 3.1 Lexical structure

**Comments:** `// to end of line` and `/* block */`. Block comments do not nest. A line `//act:build …` before the first declaration is a build directive, not a comment (see [2.11](#211-code-for-both-targets)).

**Identifiers:** a letter or `_`, followed by letters, digits or `_`. Identifiers are case-sensitive. A lone `_` is the wildcard in tuple assignment. Every identifier is available to the program: the names the compiler makes for itself (such as the hidden length of an open array) contain characters an identifier cannot, so they never clash with a program's names.

**Integer literals:**
- Decimal: `0`, `42`, `65535`
- Hexadecimal: `0x1F`, `0xdeadBEEF`. The prefix must be lowercase `0x`.
- Binary: `0b1010`. The prefix must be lowercase `0b`.
- `_` may be put between two digits: `1_000_000`, `0xFF_FF`, `0b1010_0101`.
- There are no negative literals. `-5` is unary minus applied to `5`.
- A number followed by letters or digits that do not belong to it (`0b102`, `0xFG`, `12ab`) is an error.

**Floating-point literals** (the LLVM compiler, see [2.10](#210-building-for-your-computer-llvm)): digits, a point and digits (`1.5`, `0.25`), optionally followed by an exponent (`6.02e23`, `1.0e-3`), or digits and an exponent (`1e9`). There must be a digit on both sides of the point, so `1.` and `.5` are not literals.

**Character literals:** a single character or escape in single quotes: `'A'`, `'\n'`, `'\0'`, `'\x41'`. The value is the character code.

**String literals:** `"text"`, with escapes `\n \r \t \\ \" \0 \xNN`. A string is bytes: `\xNN` is one byte, and a character that isn't ASCII is its bytes in UTF-8, so `"é".len` is 2.

**Texts with values:** `$"..."`, with the same escapes, and an expression in each `{ }`, with its format after a colon (see [`fmt`](#fmt)). An expression can have strings and brackets in it: `$"{names["ann"]:8}"`. A plain brace is written `{{` or `}}`.

**Operators and punctuation:**

```
+  -  *  /  %  &  |  ^  ~  !  <  >  =
== != <= >= << >> && || -> ..
+= -= *= /= %= &= |= ^= <<= >>=
++ --
:  ;  ,  (  )  {  }  [  ]  @  .
```

`->` appears only in function types (`fn(u32) -> u32`). `*` and `&` are only multiplication and bitwise AND. `{` and `}` also enclose initializers (`{1, 2, 3}`, `{x: 1}`), and `:` names a field in them.

Any other character, including `#`, is an error.

## 3.2 Modules and imports

```c
import "lib/string.act";
```

`import` loads another Action file and merges its declarations into the program. The trailing `;` is optional. The file is searched for in these places, in order:

1. the directory of the file that contains the `import`
2. the path exactly as written (relative to the current working directory)
3. each `-I` directory, in order
4. `lib/`
5. the current directory

Each file is loaded once, however many times it is imported, so circular imports are harmless. A path that does not end in `.act` imports a **package**, a folder of files (see [2.12](#212-packages)): `import "github.com/jockm/Particle/apps/act/packages/geometry";`, optionally followed by `as name`. For ParticleMan, `dynamic` after the path (and the name) imports the package as a library that is loaded beside the program and called through its dispatcher, rather than compiled in (Documentation/ParticleMan/modules.md, 7.5; `--type program`, `module` or `library` only). Package imports are allowed only in files that start with a `package` line. There is no preprocessor: no `#define`, `#include`, `#if` or predefined names such as `__LINE__`. A file can be limited to some targets with a build directive; an imported file that is left out adds nothing (see [2.11](#211-code-for-both-targets)).

**What isn't used is left out.** On Particle, a function of an imported package is in the program only when something in the program uses it, so a large package costs a small program little. The functions of the program itself always stay, and so do those of the package that is being built or tested. A function that only inline assembly names is kept too.

## 3.3 Types

### Scalar types

| Type | Bytes | Signed | Load | Store |
|------|-------|--------|------|-------|
| `u8`  | 1 | no  | zero-extend | low 8 bits |
| `s8`  | 1 | yes | sign-extend | low 8 bits |
| `u16` | 2 | no  | zero-extend | low 16 bits |
| `s16` | 2 | yes | sign-extend | low 16 bits |
| `u32` | 4 | no  | — | — |
| `s32` | 4 | yes | — | — |
| `bool` | 1 | no | zero-extend | 0 or 1 (non-zero becomes 1) |
| `u64` | 8 | no | — | — |
| `s64` | 8 | yes | — | — |
| `f32` | 4 | — | — | — (`--float=soft\|hard` on Particle; native on LLVM) |
| `f64` | 8 | — | — | — (LLVM only) |

Expressions are evaluated at 32 bits, or at 64 when an operand is `u64` or `s64`. `f32` and `f64` are IEEE 754 floating point; they do not mix with integers or with each other without a conversion (see [3.5](#35-expressions-and-operators)). Constants take the type they are used with (see [3.13](#313-compile-time-evaluation)). `true` and `false` are the constants 1 and 0.

### 64-bit integers

`u64` and `s64` are numbers like the others, with both compilers (AT-717). They can be variables, fields, elements, parameters, results, constants, the types of generic types, and the variable of a `for` loop or the value of a `switch`.

```c
void main() {
    u64 total = 0x1_0000_0000;
    s64 change = -5;
    u32 n = 3;
    total += n;                     // n is made 64 bits first
    total = total << 4 | 1;
    u32 low = total;                // keeps the low 32 bits
    u32 high = u32(total >> 32);    // 16
    if (total) change++;            // true: a bit of either half counts
}
```

- **An operation is done in 64 bits when an operand is 64-bit,** and else in 32. So `u64 x = a * b;` with two `u32`s keeps only 32 bits of the product: write `u64(a) * b`. An operand of 32 bits is made longer by its own signedness: an `s32` keeps its sign, a `u32` doesn't have one.
- **An index of 64 bits** is checked with all its bits. The number of elements of `createArray` and `resize`, and the ends of a slice, are cut to 32.
- **Not 64-bit:** an enum's type, a field of an `error`, the messages of a channel, and what `tryReadFifo`, `peek32` and `poke32` read or write.

**What it costs on Particle.** A 64-bit value is two registers, or two words of memory with the low word first. Adding, subtracting, the bitwise operators, comparing, multiplying and shifting by a constant are a few instructions in place. Dividing, `%` and shifting by a variable call a routine of `lib/int64.asm`, which is in the program only when something uses it. Dividing takes fewer than 50 instructions when both numbers fit in 32 bits, and about 1000 when they don't. A 64-bit local is never kept in a register (see [2.6](#26-calling-convention-and-inline-assembly)), so count in a `u32` where 32 bits are enough.

### `string`

A sequence of bytes ending in a null terminator. It is declared as a fixed buffer (`string s[N]`), as a heap string (`string.create(N)`), or as a parameter. `sizeof(string)` is 1 (one character).

### `void`

Used for functions that return nothing, and for an empty parameter list: `void f(void)`.

### References

There are no pointer types and no null. A **reference** is a 4-byte address managed by the compiler, which is either **empty** or refers to a value:

- parameters of user-defined types, variables declared `ref T name;`, and variables of those types given a reference value (see [3.8](#38-user-defined-types))
- heap arrays and strings (`T x[] = T.createArray(n)`)
- open array parameters (`T a[]`)
- fields declared `ref T name` or `T name[]` (see [3.8](#38-user-defined-types))

A reference is never `0`: declaring one as `= 0`, giving it `0`, passing or returning `0` for one, and comparing one with `0` are errors. `r.exists()` tells whether it has a value, `r.unset()` empties it, and `a.sameAs(b)` tells whether two references refer to the same value (`==` and `!=` on references are errors). See [3.10](#310-heap-allocation-and-ownership).

### User-defined types

```
type Name { fields }
```

See [3.8](#38-user-defined-types).

### Function types

```
type Name = fn(ParamType, ...) -> ReturnType;
type Name = fn(ParamType, ...);              // returns void
```

A function type is a 4-byte code address. See [3.7](#37-functions).

### Enum types

`enum Name { ... }` defines integer constants, and `Name` as a type alias of `u32`; `enum Name : T { ... }` makes it an alias of the integer type `T`. See [3.4](#enums).

### Type aliases

```
type Name = Type;
```

`Name` becomes another name for `Type`. They are interchangeable: values of one can be used wherever the other is expected, and `sizeof`, signedness, methods and `create()` behave identically.

- `Type` can be a scalar, `string`, a user-defined type, a function type or another alias. Arrays cannot be aliased.
- Aliases can be declared in any order and in any module, like types.
- An alias whose target does not exist, an alias that refers back to itself, and a name that is already a type are errors.
- Defining a method through an alias (`void Pos.shift(...)` with `type Pos = Point;`) defines it on the aliased type.

## 3.4 Declarations

### Variables

```
Type name;
Type name = expression;
Type name[D1][D2]...;          // fixed array
Type name[D] = {e1, e2, ...};  // fixed array with its values
Type name = {field: e, ...};   // a user-defined type stored in place, with its values
Type name[] = Type.createArray(n);   // heap array (a reference)
Type name[];                   // an empty heap array (or heap string)
ref Type name;                 // an empty reference to a user-defined type
Type name @ ADDRESS;           // bound to a fixed memory address
Type name[D] @ ADDRESS;        // bound array
ref Type name[D];              // array of references (see 3.9)
```

- Array dimensions and `@` addresses are **constant expressions**: literals, `const` and `enum` names, `sizeof`, and operators over them.
- **Locals** are allocated in the function's stack frame, which is zero-filled each time the function is entered. A local declared without a value is zero; one declared in an inner block is cleared each time its declaration runs (so it is zero on every pass of a loop). Blocks side by side never run at the same time, so their locals share the same words of the frame.
- **Globals** are emitted after the code. A global scalar may have a **constant-expression** initializer, a global string a string literal or a string constant (`string msg[16] = "hello";`; also a heap string, see [3.9](#39-arrays-strings-and-slices)), and a global array or record a brace initializer whose values are constants. A global, element or field of function type starts with the name of a function of that type (`Op handler = reset;`, `const Op table[2] = { start, stop };`), or empty. Anything not given a value starts zero. A global of a user-defined type is stored in the data section, unless it is a reference.
- `ref Type name;` declares a reference that starts **empty**; `Type name = 0;` is an error (there is no null).
- **Bound variables** (`@`) allocate no storage. Every access goes to the given address. Bound variables can be declared at the top level or inside functions.
- `volatile` is accepted before a top-level declaration and has no effect. Accesses to bound variables are never optimized away.

### `fast` globals

```
fast Type name;
fast Type name = constant;
```

`fast` before a global puts it in the **zero page**, the first 256 bytes of memory below the vector table, where its address loads in one instruction (`LD R14, address`) instead of a `LOAD32`. Use it for the few globals a program touches most.

- Only globals holding a single value can be `fast`: numbers, `bool`, function values and references. An array, string, tuple or record stored in place, a constant, and a variable with an `@` address are errors, and so is `fast` inside a function.
- Each `fast` global takes one word (a `u64` or `s64` two), from `0x0004` up to `0x00FF` (63 of them), in declaration order. The first word is left unused, so a null reference never points at a variable.
- When the zero page is full, the remaining `fast` globals are placed in ordinary memory, with a warning.
- The zero page is not part of the program image, so the startup code stores the starting values (`fast u32 n = 5;`). One with no value, or `0`, starts zero. A program without `main` has no startup code, so a `fast` global with a starting value is placed in ordinary memory there, with a warning.
- A `fast` global has no label in the assembly.
- A global bound with `@` to an address below `0x100` gets the same one-instruction address load.
- The LLVM compiler places `fast` globals like any other global.

### Brace initializers

```
u32 a[4] = {1, 2, 3};                  // a[3] is 0
u8 grid[2][3] = {{1, 2, 3}, {4}};      // one brace list per row
string names[3][8] = {"ann", "bob"};   // one string per row
Point p = {x: 1, y: 2};                // fields by name
Shape s = {kind: 1, corners: {{x: 1}, {y: 2}}, label: "box"};
```

- An array takes a brace list of at most as many values as its first dimension; an array of more dimensions takes one brace list per row. A string row takes a string.
- A user-defined type stored in place takes `{field: value, ...}`, each field at most once, in any order.
- Elements and fields not given are zero. In a loop, a local with an initializer starts afresh on every pass.
- A local's values can be any expressions; a global's must be constants, or names of functions for values of function type. A global's reference fields cannot be given values (they start empty).
- A heap array, a reference and a scalar do not take a brace initializer. A local declared with one must be inside `{ }` (not the whole body of an `if`, `while` or `for`).
- A heap record is given values in the same way through `create`: `Point.create(x: 1, y: 2)` (see [3.10](#310-heap-allocation-and-ownership)).

### Scope of local variables

Local variables follow Go's rules:

- A local can be used from its declaration to the end of the `{ }` block that declares it. Using it before its declaration, or after its block has ended, is an error (`undefined identifier 't'; the 't' declared at main.act:5:9 is not in scope here`).
- The initializer is evaluated before the new name is in scope: `u32 x = x + 1;` in an inner block reads the outer `x`.
- A local declared in an inner block may have the name of a local or parameter from an enclosing block, or of a global variable, constant, enum member or function. It hides that name until its block ends.
- Declaring a name twice in the same block is an error (`variable 'x' is already declared in this block`).
- A global variable has a name of its own: no function, constant or other global variable of the package has it. (Several functions may have one name, see [3.7](#37-functions).)
- A function's parameters belong to its outermost block. A local in that block cannot have a parameter's name, but a local in an inner block can.
- The variable of a `for` loop belongs to the loop. Two loops one after the other can each declare `i`, and the loop's `i` may hide an outer `i`.
- Each `switch` case is a block of its own, from its label (or a run of labels together) to the next label. A local declared in one case cannot be used in another, even when the case falls through.
- An `if`, `while` or `for` body written without braces is also a block of its own.

```c
u32 total = 0;              // a global

u32 f(u32 n) {
    // u32 n = 2;           // error: n is a parameter of f
    if (n > 3) {
        u32 n = 3;          // allowed: hides the parameter in this block
        total += n;
    }
    {
        u32 total = n;      // hides the global until the block ends
    }
    {
        u16 total = 1;      // another block may use the same name
    }
    return total;           // the global
}
```

### Constants

```
const Type NAME = constant-expression;
const Type NAME[D] = {e1, e2, ...};    // a constant table
const string NAME = "text";            // a string constant
const string ALSO = NAME;              // another, of the same text
```

The value is computed at compile time (see [3.13](#313-compile-time-evaluation)) and no storage is created. The value must fit `Type`, and the constant has that type. A constant can be used anywhere a literal can. A `-D NAME=VALUE` on the command line defines a constant, and overrides a `const` of the same name (taking its type).

A `const` declared at the top level of a file is **global**. One declared inside a function is **local**, and follows Go's rule: it can be used from its declaration to the end of the `{ }` block that contains it. It is not seen by other functions, or by an inline function expanded into this one. A constant declared in an inner block hides one of the same name from an enclosing block until the inner block ends, and two separate blocks may each declare their own. Local constants follow the same scope rules as local variables (see above), with one difference: a local constant must not have the name of a global constant, enum member, global variable, function or type. It also cannot have the name of another constant or variable in the same block, or of a parameter in the function's outermost block.

**Constant tables and string constants** do have storage: they are arrays that cannot be changed. A table is given all its values in braces (as above, and they must be constants); a string constant is sized to fit its text, and its `.len` and `.capacity` are constants (`u8 buf[GREETING.len + 1];` works). Writing to one is an error, and so is passing one to a parameter the function writes through (see [3.7](#37-functions)). On Particle they are kept with the program's data; with LLVM, in read-only memory. Declared inside a function, they follow the scope rules of locals but are stored with the globals.

`const f32` (Particle and LLVM) and `const f64` (LLVM only) constants hold floating-point values. Arithmetic with an `f32` in it is worked out as when the program runs, each step rounded to an `f32`; arithmetic on untyped constants alone, such as `1.0 / 3.0`, in double precision.

```c
void f() {
    const u32 N = 4;
    u32 a[N];               // N sizes a local array
    {
        const u32 M = N * 2;
        u32 b[M];
    }
    // M is not in scope here
    {
        const u32 N = 8;    // hides the outer N in this block
    }
}
```

### Enums

```
enum Name { A, B, C = expr, D }
enum Name : T { ... }
```

Members are numbered from 0, or from the last explicit value plus one. Here A=0, B=1, C=expr, D=expr+1. The members become **global** constants, untyped as a literal is ([3.13](#313-compile-time-evaluation)). The trailing `;` is optional.

**The type.** `Name` is a type alias: of `u32`, or of `T`, which is `u8`, `s8`, `u16`, `s16`, `u32` or `s32`. As with every alias, `Name` and its integer type are the same type, so a `Name` can hold any number of that type, and `Name(x)` converts to it. With `: T`, a member that doesn't fit in `T` is an error. To hold a negative member in a `Name`, give the enum a signed type. No other type, global variable or function can have the enum's name.

**`Name.C`** is the member `C`, and so is `C` on its own. Two enums may have a member of the same name: then it is written with its enum, `Color.None` and `Shape.None`, and `None` alone is an error. Inside an enum's own braces, its own members come first. A parameter, a variable or a constant of a function that has a member's or an enum's name hides it, as it hides any global.

**`Name.name(v)`** is the name of the member whose value is `v`, as a string that can't be changed, or an empty string when no member has that value. It can be used where a string literal can: `puts(Name.name(v));`, `string s[16] = Name.name(v);`, `Name.name(v).len`. When two members have one value, it gives the first one's name. The table of names (each as long as the longest) is made only for an enum whose `name` is used.

**A `switch` on an enum.** When a value declared as a `Name` (a variable, a parameter, a field, an element, a function's result, or `Name(x)`) is switched on, and the `switch` has neither a case for every member nor a `default`, the compiler gives a warning with the missing ones. Any other value, such as `v + 1`, gives none. A function that returns a value still needs a `return` after a `switch` with a case for every member, since a `Name` can hold other numbers.

### Compile-time assertions

```
verify(constant-expression, "message");
```

`verify` is allowed at the top level and as a statement. Compilation fails with `message` if the expression evaluates to 0.

## 3.5 Expressions and operators

### Precedence (lowest to highest)

| Level | Operators | Associativity |
|-------|-----------|---------------|
| 1 | `=` `+=` `-=` `*=` `/=` `%=` `&=` `\|=` `^=` `<<=` `>>=` | right |
| 2 | `\|\|` | left |
| 3 | `&&` | left |
| 4 | `==` `!=` `<` `<=` `>` `>=` | left |
| 5 | `&` `\|` `^` | left |
| 6 | `<<` `>>` | left |
| 7 | `+` `-` | left |
| 8 | `*` `/` `%` | left |
| 9 | unary `-` `~` `!` | right |
| 10 | postfix `()` `[]` `[a..b]` `.` | left |

**This differs from C:** bitwise `& | ^` bind **tighter** than comparisons, and all three share one level. `flags & MASK == 0` therefore means `(flags & MASK) == 0`, while `a | b & c` means `(a | b) & c`. Use parentheses when you mix them.

### Arithmetic and bitwise

`+ - * / %`, `& | ^ ~`, `<< >>`, and unary `-` (negation). Each binary arithmetic and bitwise operator has a compound assignment form, such as `%=`.

`/`, `%` and `>>` are **signed** (truncating division, remainder with the sign of the dividend, arithmetic shift) when either operand is signed: a variable, field or function result of type `s8`, `s16` or `s32`, or arithmetic involving one, such as `(a - b) / 2` with `s32 a`. Otherwise they are unsigned.

The operands of arithmetic, bitwise and comparison operators are numbers. Using one on a string, an array, a value of a user-defined type, a reference or a function value is an error (except `==` and `!=` on two function values).

**Floating point** (`f32` on Particle and LLVM; `f64` LLVM only): `+ - * /`, the comparisons and unary `-` work on `f32` and `f64`. Both operands have the same type: an untyped constant (an integer or floating-point literal, or arithmetic on them) takes the other operand's type, and anything else is converted with `T(x)`. `%`, `& | ^ ~` and the shifts are for integers.

### Conversions

`T(x)`, where `T` is a scalar type (or an alias of one), converts the number `x` to `T`, as in Go:

- To a narrower integer type, it keeps the low bits; `s8`/`s16` sign-extend them and `u8`/`u16` zero-extend them.
- Between `u32` and `s32` (or `u64` and `s64`), the bits are the same and only the signedness changes. To `u64`/`s64`, a narrower value is extended by its own signedness.
- `bool(x)` is 1 when `x` is not zero.
- A float converted to an integer goes toward zero; an integer converted to a float is rounded to the nearest float.
- A constant must fit: `u8(300)` and `s16(u32(0x8000))` are errors.
- Only numbers can be converted: `u32(s)` for a string `s` is an error.

### Comparison

`== != < <= > >=` produce 0 or 1. The comparison is **signed** under the same rule as above, and unsigned otherwise. A constant operand takes the other operand's type (see [3.13](#313-compile-time-evaluation)), so `x < -1` is a signed comparison when `x` is signed, and an error when `x` is unsigned. A comparison of two constants is computed exactly: `-1 < 0` is true.

Only numbers are compared:

- **Strings:** `==` and the other comparisons are errors; use `a.equals(b)` or `a.compare(b)` (or `string.equals(a, b)`, `string.compare(a, b)`) from `lib/string.act`.
- **Arrays** and **values of user-defined types** are not compared: compare their elements or fields.
- **References:** `a.sameAs(b)` is 1 when both refer to the same value (or both are empty). Both must be references of the same type: record references, heap arrays or heap strings. `==` and `!=` on references are errors, and so is comparing one with `0`: use `r.exists()`.

### Logical

- `!x` produces 1 if `x` is 0, and 0 otherwise.
- A condition (of `if`, `while`, `&&`, `||` and `!`) is an integer or a `bool`. A reference is tested with `r.exists()`, and a float by comparing it.
- `a && b` and `a || b` produce 0 or 1 and **short-circuit**: the right side is evaluated only when it decides the result. `1 && 2` is 1.

### Assignment

`=` stores into a variable, field or array element, and yields the stored value. Chaining (`a = b = 0`) works. The right side is evaluated once. Compound operators load the target, apply the operation and store the result; an index in the target is evaluated once. The left side of `=` and of a compound operator is a variable, a field or an array element. The `.len` and `.capacity` of an array or a string cannot be changed.

The two sides of a compound operator are numbers, as those of `+` are: `a += 1;` is an error for an array, a string, a value of a user-defined type, a reference or a function value, and so is one of those on the right. On a `bool` only `&=`, `|=` and `^=` work, as in `ok &= ready;`. They work on the bits, so their right side should be a `bool` too: with `u32 n = 6`, `ok &= n;` gives 0, and `ok &= bool(n);` keeps `ok`.

`c @= x;` sends on a channel, and `@c` receives from one ([3.16](#316-channels)). `@` binds as `-` and `!` do: `@c + 1` is `(@c) + 1`.

`x++;` and `x--;` are the same as `x += 1;` and `x -= 1;`, and are described with the statements ([3.6](#36-statements)): they are not operators, and have no value.

A whole array is not assigned: `b = a` for fixed arrays is an error (copy the elements). A string buffer is the exception: giving one a string copies the characters (up to its capacity). So does giving one to a `string out[]` parameter, which is the caller's buffer. Giving a reference variable another reference **moves** it (see [3.10](#310-heap-allocation-and-ownership)); a value of a user-defined type is copied with `a.copyFrom(b)` (see [3.8](#38-user-defined-types)).

### Order of evaluation

The parts of a statement are worked out **from left to right**, the left side of an assignment first, in both compilers:

```c
u32 log = 0;
u32 next(u32 n) { log = log * 10 + n; return 0; }

void main() {
    u32 grid[2][2];
    grid[next(1)][next(2)] = next(3) + next(4);     // log is 1234

    u32 n = 1;
    u32 x = n + (n = 5);                            // 6: the first n was read before it changed
}
```

- The arguments of a call are worked out from the first to the last, after the value the method is called on.
- A compound operator reads the target's old value first, then works out the right side: after `n += (n = 5)`, with `n` 1 before, `n` is 6.
- `&&` and `||` work out the right side only when it is needed (above).
- An array element is **found last**, when its indices and the right side are ready. So in `list[i] = f();`, `i` is read before `f` runs, but the value goes into the `list` there is afterwards, also when `f` has given it a new size. The index is checked then too.
- A field's place is found first: in `current.count = f();` the value goes into the record `current` referred to before `f` ran.

A statement is easier to read when its order doesn't matter: give a value that depends on it a variable of its own.

### Member access

`.` accesses a field or calls a method. The special members are:

| Member | Applies to | Value |
|--------|-----------|-------|
| `.len` | fixed array | first dimension (compile-time) |
| `.len` | open array parameter | length passed by the caller |
| `.len` | heap array | element count from the header |
| `.len` | string (any kind) | characters before the null terminator (scanned at run time) |
| `.capacity` | fixed array or string | last dimension (compile-time) |
| `.capacity` | heap array or heap string | value from the header |
| `.capacity` | open array parameter | length passed by the caller |

The heap operations `.create()`, `.createArray()`, `.destroy()`, `.destroyArray()`, `.resize()`, `.exists()`, `.unset()` and `.sameAs()` are described in [3.10](#310-heap-allocation-and-ownership), and `.copyFrom()` in [3.8](#38-user-defined-types). A method call on a string, `s.name(...)`, calls the method `name` of `string` (such as `find`, from `lib/string.act`). `Type.NAME` is a constant of a type, and `Type.name(args)` calls a static function of it (see [3.8](#38-user-defined-types)).

### `sizeof`

- `sizeof(u8)`, `sizeof(s8)`, `sizeof(string)` → 1
- `sizeof(u16)`, `sizeof(s16)` → 2
- `sizeof(u32)`, `sizeof(s32)`, `sizeof(f32)`, `sizeof(void)`, `sizeof(FnType)` → 4
- `sizeof(u64)`, `sizeof(s64)`, `sizeof(f64)` → 8
- `sizeof(TypeName)` → the size of a user-defined type, including alignment padding (see [3.8](#38-user-defined-types))
- `sizeof(variable)` → the variable's size: for a fixed array, the whole array; for a reference, 4
- `sizeof(CONSTANT)` → the size of the constant's type (4 for an untyped constant)
- `sizeof(expression)`, such as `sizeof(a[0])` or `sizeof(p.x)` → the size of the expression's type

A name in `sizeof` that is not a type, variable or constant in scope is an error.

`sizeof` is a compile-time constant.

### Calls

`f(args)` calls a function, an inline function or a function-typed variable. A function's bare name (`f`) evaluates to its address and can be assigned to a variable of a matching function type. Arguments are evaluated left to right.

A function value can also be called where it is stored: `table[i](x)` through an element of an array, `dev.onRead(x)` through a field of function type, and `pick(1)(x)` through a function's result.

A call gives exactly one argument per parameter (a C function with `...` takes more). The call of a function that returns nothing is a statement: using its value is an error.

## 3.6 Statements

| Statement | Form |
|-----------|------|
| Block | `{ statements }` |
| Empty | `;` |
| Expression | `expression;` |
| Step | `x++;` or `x--;` |
| Declaration | see [3.4](#34-declarations) |
| If | `if (cond) stmt` or `if (cond) stmt else stmt` |
| While | `while (cond) stmt` |
| Range for | `for (Type var : start..end) stmt`, `for (Type var : start..end: step) stmt` or `for (Type var : start..end: -step) stmt` |
| Container for | `for (Type var : container) stmt` or `for (Type key, Type var : container) stmt` (see [3.20](#320-loops-over-arrays-and-other-containers)) |
| Switch | `switch (expr) stmt` |
| Case label | `case CONST:` or `default:` (only inside a switch body); `case Type:` or `case Type name:` in a switch on a kind (see [3.22](#322-the-type-switch)) |
| Break | `break;` (exits the innermost loop or switch) |
| Continue | `continue;` (next iteration, or fall through to the next case) |
| Return | `return;`, `return expr;` or `return (e1, e2, …);` |
| Defer | `defer stmt`, only directly in a block or a case: `stmt` runs when the block is left |
| Onerror | `onerror stmt`, as `defer`: `stmt` runs when a `return` leaves the block with a failed `Err` |
| Tuple assign | `(targets) = call;` |
| Assembly | `asm("text");` |
| Task operation | `protokernel.yield(t);`, `protokernel.waitUntil(t, cond);`, `protokernel.pkExit(t);`, only in a task (see [3.11](#311-tasks)) |
| Assertion | `verify(const-expr, "msg");` |

**Conditions** are integers or `bool`s, and are true when non-zero (see [3.5](#35-expressions-and-operators)).

**`x++;` and `x--;`** add 1 to a number and take 1 from it, as in Go. `x` is a variable, a field or an array element of an integer type (or, with LLVM, a floating-point one), and it wraps as with `x += 1;`. An index in it is evaluated once. On a `bool`, an array, a string, a value of a user-defined type, a reference or a function value they are errors. They are statements: `a[i++] = 1;` and `y = x++;` are errors, and so is `++x;`. Two minus signs before a value are still a subtraction: `a--b` is `a - (-b)`.

**Range `for`:** `var` is declared by the loop header and must have a type. It starts at `start` and the body runs while `var < end`, compared signed if `var` has a signed type. `end` and the step are evaluated **once**, before the loop starts. After each pass, `var` increases by the step, or by 1 without one. The body may change `var`.

- **Counting down:** a `-` before the step says so, and only that `-` does. A range has its low end and never its high end, in both directions. So the step is taken *before* each pass, and the loop goes on while a whole step fits: `15..4: -3` is 12, 9, 6, and `n..0: -4` is the first index of each block of 4, from the last block to the first (when `n` is a multiple of 4).
- **After the `-` comes one value:** `-amount`, `-a.len`, `-(a + b)`. `-a + b` is an error.
- **The step is more than 0.** A constant that isn't, is an error. A variable is checked before the loop starts, and one that is 0 or negative stops the program as a failed bounds check does (`TRAP 15`, and not with `-fno-bounds-check`).
- **A loop with a 64-bit variable** has 64-bit ends and may have a 64-bit step.
- **A loop never wraps.** `for (u8 i : 0..250: 100)` is 0, 100, 200. A range of a small variable (`u8`, `s8`, `u16`, `s16`) is cut to the numbers its type holds: with `n` 300, `for (u8 i : 0..n)` is 0 to 255. A constant past them is an error; `0..256` is all of a `u8`.
- With a step, a range of constants in the wrong direction, such as `0..10: -1`, is an error, because the loop would never run.

**Switch:** each `case` label is a constant expression. Control jumps to the matching label, or to `default:` if none matches, or past the switch if there is no `default`. Each case ends with an implicit `break`. A `continue` that is directly inside the switch (not inside a loop within it) jumps to the next case label in source order, or out of the switch from the last case. `break` leaves the switch. Labels with nothing between them, `case 3: case 4:` or `case 3: default:`, share the statements after the last one; `case 3: break;` does nothing for 3.

**Continue in loops:** in a `while`, `continue` re-tests the condition. In a `for`, it steps the variable and re-tests.

**Defer:** `defer statement;` or `defer { statements }` runs the statement when the `{ }` block that holds it is left, however it is left: at its end, by `return`, `break` or `continue`. A case of a `switch` or a `select` is a block too.

```c
void copyAll(u32 count) {
    for (u32 i : 0..count) {
        u8 buf[] = u8.createArray(512);
        defer buf.destroyArray();         // at the end of every pass
        if (i == 3) continue;             // here too
        buf[0] = 1;
    }
}
```

- It belongs to its block, not to the function: in a loop it runs at the end of every pass. Several run in reverse order, the last one written first.
- A `return` works out its values first, and then the deferred code runs, from the inner blocks to the outer ones. It can't change what is returned.
- Only a `defer` that was reached runs: a `return` above it doesn't run it.
- The deferred code is worked out when it runs, with the values that variables have then; its names mean what they mean where the `defer` is written.
- It does not run on `trap(N)`, on a fault, on `particleman.exit()`, or when a program is stopped.
- Deferred code cannot leave its block with `return`, `break` or `continue` (a loop inside it can use its own `break`), and cannot contain another `defer`.
- The compiler checks it at each way out, as if it were written there. After `defer s.destroy();`, `s` can't be destroyed, moved or returned in that block. When `s` has no value yet at some way out, the message says which one; write `defer { if (s.exists()) s.destroy(); }`.
- In a task, the block of a `defer` cannot pause: its locals would be gone.
- The compiler puts a copy of the code at each way out. When it is long and there are many, put it in a function.

**Onerror:** `onerror statement;` or `onerror { statements }` is a `defer` that runs only when the function returns an error, for what the caller gets when all goes well. It is for a function whose last result is an `Err` ([3.17](#317-errors)):

```c
error TooMany { u32 asked; }

// The caller gets the numbers, and destroys them
(u32[], Err) firstSquares(u32 count, u32 room) {
    u32 list[] = u32.createArray(room);
    onerror list.destroyArray();          // only when an error is returned
    for (u32 i : 0..count) {
        if (i == room) return (list, TooMany.make(asked: count));
        list[i] = i * i;
    }
    return (list, Err.none);
}
```

- Only a `return` runs it, and only when the last value it gives is a failed error. The end of the block, `break` and `continue` don't: they return nothing. It is an error when no `return` after it leaves its block.
- It runs in its turn with the `defer`s, the last one written first, and the rules of `defer` hold for it.
- The compiler adds a test of the error that is returned. There is none, and no code either, at `return (n, Err.none);`, and none at a `return` of an error made there with `make(...)`.
- A reference that it destroys can be returned, as `list` is above: the caller then gets it empty.

**Tuple targets** can be `Type name` (declares a new variable), `Type name[]` (declares a heap array or string from a `T[]` result), `name` (an existing variable) or `_` (discard). There is one for each value of the function, and it can hold that value: a number for a number, and otherwise the same type.

**Missing return:** a function whose result type is not `void` must not run off the end of its body (Go's rule). Its last statement must be one that ends it: a `return`; `trap(0)` (reset); inline assembly, which leaves the result in R1 itself; a block that ends with one; an `if`/`else` whose branches both end with one; a `switch` with a `default` whose every case ends with one (a case may end with `continue` to fall into the next); or a `while` loop whose condition is a non-zero constant and that no `break` leaves. `trap(N)` for any other `N` does not end a function, since its handler can return.

## 3.7 Functions

```
ReturnType name(params) { body }
ReturnType name(params);                       // prototype
asm ReturnType name(params);                   // routine written in assembly
asm (T1, T2, ...) name(params);                // one returning a tuple, as an Action function does
extern ReturnType name(params);                // C function (LLVM only, see 2.10)
extern ReturnType name(params, ...);           // variadic C function
(T1, T2, ...) name(params) { body }            // tuple return, any number of values
T[] name(params) { body }                      // returns a heap array (string[]: a heap string)
string name(params) { body }                   // returns a string that stays (a literal, a constant)
ref T[] name(params) { body }                  // returns a heap array of references
inline ReturnType name(params) { body }
ReturnType TypeName.method(params) { body }    // method, see 3.8
static ReturnType TypeName.name(params) { body }  // static function, see 3.8
ReturnType string.method(params) { body }      // method of string
trap(N) name() { body }                        // trap handler, see 3.12
mbox(N) name(u32 value, u32 source) { body }   // mbox handler, see 3.12
```

**Parameters:**

| Parameter form | Passed as | Slots |
|----------------|-----------|-------|
| `u32 x` (any scalar) | value | 1 |
| `u64 x`, `s64 x` | value, the low word first | 2 |
| `Point p` (user-defined type) | address of the caller's instance | 1 |
| `T a[]` (open array) | data address + length | 2 |
| `T m[][]`, `T m[][][]` (open array of 2 or 3 dimensions) | data address + one length per dimension | 3, 4 |
| `BinOp f` (function type) | code address | 1 |
| `string s` | address | 1 |

Slots 1–4 travel in R1–R4 and later slots on the stack (see [2.6](#26-calling-convention-and-inline-assembly)), so there is no limit on the number of parameters. A method's `this` uses one slot, and each open array one more than it has dimensions.

**Open arrays of more dimensions:** `T m[][]` takes a fixed array of two dimensions (a local, a global, a field, or another such parameter), of the same element type. `m.len` is the number of rows and `m[i].len` the length of a row; each index is checked against its own length. A row `m[i]` can be passed to a `T row[]` parameter. For `string names[][]`, the last length is the strings' capacity: `names.len` is the number of strings, `names[i].len` the length of one string and `names[i].capacity` its capacity. An open array parameter has at most 3 dimensions; one of an inline function has one.

**Values that must not change:** arrays, strings and records are passed by reference, so a function can change its caller's value through a parameter. The compiler works out which parameters each function writes through (directly, or by passing them on to one that does), and it is an error to pass a constant table, a string constant, a string literal or `main`'s command line to one. It cannot see into `extern` and `asm` functions, which are taken not to write through their parameters; a call through a function value is taken to write through all of them.

**Lambdas:**

```
fn(params) -> ReturnType { body }
fn name(params) -> ReturnType { body }      // a name, seen only inside the body
fn(params) { body }                         // returns nothing
```

A lambda is a function value, written where one is expected: given to a variable, field or array element, passed as an argument, returned, or used in a brace initializer or `T.create(...)`. Its signature must match the function type it is given to. It is compiled as a hidden function of its own, so calling one costs the same as calling any function value.

- It can use its parameters, its own locals, the globals, the functions, and the constants (but not the variables or parameters) of the function it is written in. Using one of that function's variables is an error: pass it as a parameter. Nothing is captured, and nothing is allocated.
- The optional name is seen only inside the lambda, so that it can call itself. Outside it, the name is not declared.
- A lambda written as a statement on its own is an error: it is a value. A global can start with a function's name, but not with a lambda: declare the lambda as a function instead.
- Lambdas may be written inside lambdas. A lambda cannot be `inline` or a task.
- Messages name a lambda `lambda 'pow'`, or `lambda at main.act:12:9` when it has no name. In the debugger and the assembly it is the function `main.pow` or `main.lambda1`, named after the function it is written in.

**Return values:** a scalar, reference or function value is returned in R1. A result of a small type (`u8`, `s8`, `u16`, `s16`) keeps its low bits, as a variable of the type does: `u8 low(u32 x) { return x; }` gives 0 for 256. The values of a tuple are returned in R1 to R4, and the fifth and later on the caller's stack (see [2.6](#26-calling-convention-and-inline-assembly)). In a tuple-returning function, every `return` must give the declared number of values. In a scalar function, `return (a, b)` is an error. An `inline` function has one result, or none. A function must not run off the end of its body without returning a value (see **Missing return** in [3.6](#36-statements)).

**Returning heap arrays:** a function declared `T[] name(...)` returns a heap array of `T` (`string[]`: a heap string; `ref T[]`: a heap array of references), and a tuple element can be `T[]` too. Returning one moves it to the caller, which owns it. Only a heap array can be returned this way: an array stored in the function's frame, and an open array parameter (borrowed from the caller), are errors, and so is `return 0` (return an empty `T a[];` instead).

**Returning a string that isn't on the heap:** a function declared `string name(...)` gives a string that stays for as long as the program runs: a string literal, a string constant, a row of a constant table of strings, a member's name (`Mode.name(m)`), or what another such function gives.

```c
const string CODES[3][8] = {"syntax", "range", "jump"};

string codeName(u32 code) {
    if (code >= CODES.len) return "unknown";
    return CODES[code];
}
```

The caller doesn't own it, and can't change or destroy it. `string s = codeName(1);` gives it a name; `string s[] = codeName(1);` and `string s[16] = codeName(1);` make a copy, which can be changed. Any other string is an error, since it may be gone or changed after the return: a parameter, a global or a local buffer. One of several results can't be such a string: use `string[]` there.

**Inline functions** and inline methods are expanded at each call site, and may be declared before or after their callers. One that is used as a function value, or whose type is given to an interface, has code of its own as well. An inline method that calls itself is called as any other. An inline function that calls itself, directly or through other inline functions, is an error. They may declare locals, which live in their own frame for the duration of the expansion. The arguments are evaluated in the caller's scope; the body then has a scope of its own: the globals, its parameters, and its own locals and constants. Using a variable or constant of the function it is expanded into is an error; pass it as a parameter instead.

**Prototypes:** a function must be declared before the program can call it: by its definition (anywhere in the program) or by a prototype. Calling an undeclared name is an error. Every prototype must be matched by a definition in the Action sources, which may come later or in another file. A routine written in assembly is declared with `asm` in front of its prototype instead; it must not also be defined in Action. Its label is `_name`, and it follows the calling convention in [2.6](#26-calling-convention-and-inline-assembly).

**Overloading:** functions, methods and static functions may share a name when their parameter types differ; each is a **version** of the name. Versions cannot differ only in their result type, and `asm` and `extern` prototypes, `main`, trap handlers and tasks cannot be overloaded. A call chooses its version this way:

1. The versions that take every argument, with the conversions allowed anywhere, are kept.
2. If one of them matches every argument's type exactly, it is used. An integer constant matches exactly any integer type it fits.
3. When several match exactly, an integer constant counts as `s32` (or `u32`, when it is larger than `s32` can hold) to choose between them. So with versions for `u8`, `u32` and `s32`, `twice(10)` uses `twice(s32)`; with only `u8` and `u32`, it is ambiguous.
4. When none matches exactly, the version is used that fits at least as well as every other one in each argument. So `put(Writer to, u8 v)` and not `put(Writer to, u32 v)` is called for a `Builder` and a `u8`: both take the `Builder` as a `Writer`, and only one takes the `u8` as it is.
5. An array, or a slice of one, only fits an array parameter, and a number only one that is not an array.
6. Anything else is an error that lists the versions; convert an argument (`u8(x)`) to say which.

`true`, `false`, a comparison and what `&&`, `||` and `!` give are a `bool` here: they go to a version that takes one, when there is one.

An overloaded function used as a value is given to a variable, parameter or result of a function type, whose type picks the version: `fn(u8) -> u32 f = twice;`. Anywhere else it is an error. Each version has a label of its own (see [2.4](#24-understanding-the-output)); a name with one version keeps its plain label.

**`main`** is special. The startup code sets up the stack (at `--stack-top`) and jumps to it, and when it returns the processor enters a halt loop. `main` may be declared `void` or `u32`. It takes no parameters, or the command line as `ref string args[]`:

```c
u32 main(ref string args[]) {
    if (args.len > 1) {
        string name[64] = args[1];   // a copy that can be changed
    }
    return 0;
}
```

`args` is read-only: writing to it, or to one of its strings, is an error. As in C, `args[0]` is the program's name. On Particle there is no command line, so `args.len` is 0. Built with LLVM, `main`'s result is the program's exit status.

**Function values:** a variable of function type `F` can be assigned a function whose parameter types and return type **exactly** match `F`, or a value of the same function type. Assigning a function to a non-function variable, or a non-function to a function variable, is a compile-time error. Calling `v(args)` on a function variable `v` makes an indirect call. A global of function type, or a function-typed element or field of a global, can start with a function's name, such as a table of handlers `const Op table[2] = { start, stop };` (see [3.4](#34-declarations)). Trap handlers cannot be used as function values.

## 3.8 User-defined types

```
type Name {
    Type field;
    Type field[D1][D2];
    Type field[];           // reference to a heap array
    ref OtherType field;    // reference to an OtherType
    OtherType field;        // nested by value
    OtherType;              // embedded (anonymous)
}
```

- Field semicolons are optional, and so is the `;` after the closing brace.
- **Layout:** fields are placed in declaration order, each at the next offset that is a multiple of its **alignment**: 1 for `u8`/`s8`/`bool`/`string`, 2 for `u16`/`s16`, 4 for `u32`/`s32`/`f32`, references and function values (8 with LLVM), 8 for `u64`/`s64`/`f64`, and for a nested or embedded type, that type's alignment. A type aligns to its most-aligned field, and its size is padded to a multiple of that, so arrays of it stay aligned. Use `verify(sizeof(Name) == N, "...")` to pin a layout.
- Types may be declared in any order. Types that contain each other by value are an error.
- Embedding a scalar type (`u32;`) is not allowed.
- A `string` field has a size, `string name[32];`, or is a heap string, `string name[];`. `string name;` is an error.
- A field can't be named `len` or `capacity`: those are an array's and a string's (`.len`, `.capacity`), and would hide the field.

**Reference fields:** `ref OtherType field;` and `Type field[];` each hold one pointer-sized reference. `OtherType` may be the type being declared, which is how linked structures are built. `ref` needs a user-defined type; for an array write `Type field[]`.

- A new value from `create()` has its reference fields empty, since allocations are zeroed.
- Assigning a reference variable to the field moves it there (see [3.10](#310-heap-allocation-and-ownership)). Assigning `T.create()`, `T.createArray(n)` or another reference field also works. Assigning a value stored in place, or `0`, is an error; `obj.field.unset()` empties the field.
- `obj.field.member`, `obj.field[i]`, `.len`, `.capacity`, method calls and passing the field to a function go through the reference. With reference checks on, each first checks it is not empty; element access is also bounds-checked against the heap header.
- `obj.field.destroy()` or `obj.field.destroyArray()` frees the value and leaves the field empty. `obj.field.resize(n)` updates the field. `obj.field.exists()` tests it.
- Destroying `obj` does not free what its fields refer to, unless its type has a `destroy` of its own that does (see [3.10](#310-heap-allocation-and-ownership)).

**Embedding:** `OtherType;` inlines `OtherType`'s fields at that position, aligned as a nested field of that type would be. Its fields can then be accessed directly on the outer type. If the outer type declares a field with the same name, the outer field wins. Methods of the embedded type can be called on the outer type, and the receiver is adjusted to point at the embedded part. You can also refer to the embedded part as a whole by its type name: `sprite.Point`.

**Function fields:** a field can have a function type (`Handler onRead;`, or an array of them, `Handler table[4];`). `obj.onRead(x)` calls the function the field holds, and `obj.table[i](x)` one in the array. A type cannot have a field and a method of the same name.

**Methods:** `ReturnType TypeName.method(params)` defines a function with an implicit first parameter `this` of type `TypeName`, passed by reference. Call it as `obj.method(args)`.

**Methods of `string`:** `ReturnType string.name(params)` declares a method of the built-in `string` type (as `lib/string.act` does). Its `this` is the string as an open string, so `this.capacity` is the capacity of the string it is called on: a fixed string's size, a heap string's capacity, or, for a string whose capacity is not known there (a `string` parameter, a literal), its length plus the terminator.

**Constants of a type:** `const T NAME = value;` in a type's body declares a constant of the type, used as `TypeName.NAME` anywhere a constant can be (array sizes, `case` labels, other constants). It holds one value, uses no storage, and is not a field.

**Static functions:** `static ReturnType TypeName.name(params) { body }` declares a function of the type that has no `this`. It is called on the type, `TypeName.name(args)`; calling it on a value is an error, and so is calling a method on the type.

**Method references:** `TypeName.method` (on the type name, not on an instance) evaluates to the method's address. Its signature is `fn(TypeName, params...) -> ReturnType`; a static function's is `fn(params...) -> ReturnType`. Writing `instance.method` without calling it is an error.

**Stored in place, or a reference:** a variable of a user-defined type is a **reference** if it is declared `ref T name;` (which starts empty), or if anywhere in its function it is given `T.create()`, another reference, or the result of a function that returns that type. Parameters of user-defined types are always references. Every other such variable is **stored in place**: on the stack for a local, in the data section for a global. Assignment never copies a value, so:

- assigning to a variable stored in place is an error
- assigning a variable stored in place, or a field or array element of a user-defined type, to a reference is an error
- destroying a value stored in place (a variable, a field or an array element) is an error, unless its type has its own `destroy`, which then runs (see [3.10](#310-heap-allocation-and-ownership))

**Starting values:** a value stored in place takes a brace initializer, `Point p = {x: 1, y: 2};`, and one on the heap takes the same values by name in `create`: `Point.create(x: 1, y: 2)`. Nested values and arrays take nested braces: `Shape.create(at: {x: 1}, marks: {4, 5})`. A string field takes a string literal, and a reference field a reference (which moves into it). A field that is a heap string takes any string: a heap string moves into it, and another one is copied. One that is a heap array takes a heap array, as in `Message.create(text: "hi", numbers: u32.createArray(4))`. Fields not given are zero (references empty). `create` takes no other arguments.

**Copying:** `dst.copyFrom(src)` copies the bytes of `src` into `dst`. Both are values of the same user-defined type, each stored in place or a reference, and the type must not hold references (in `ref` fields, arrays of references, heap array fields, or a nested type that does), since the copy would be a second owner. It is a statement, and `dst` must not be a constant.

The keyword `struct` is not accepted. Use `type`.

## 3.9 Arrays, strings and slices

**Fixed arrays:** `T a[N]`, or multi-dimensional `T a[N][M]` (row-major). `a[i][j]` addresses element `i*M + j`. `.len` gives `N`, and `.capacity` gives the last dimension. A brace initializer gives the elements their values (see [3.4](#34-declarations)). Arrays are not assigned or compared as a whole.

**Open arrays:** `T a[]` as a parameter. It accepts:

| Argument | Length passed |
|----------|---------------|
| a fixed array | its first dimension |
| a row `m[i]` of an array of more dimensions | the length of a row |
| a heap array | its length, from the heap header |
| another open array | its length |
| a string variable | its current `.len` |
| a slice `x[s..e]` | `e − s` |
| a slice `x[s..]` | `x.len − s` |
| a slice `x[..e]` | `e` |
| a slice `x[..]` | `x.len` |

Slices are valid **only** as open-array arguments. Their bounds may be any expressions. A slice of a string is an array of `u8` characters with no terminator, not a string: pass it to a `u8 s[]` parameter, not a `string` one.

Open array parameters of 2 or 3 dimensions (`T m[][]`) are described in [3.7](#37-functions).

**Strings:**
- `string s[N] = "literal";` creates an N-byte buffer. The literal is copied in at run time, and must be at most N−1 characters so the terminator fits: a longer one is a compile-time error.
- **Assigning a string to a buffer copies it:** `s = "xyz";`, `s = other;` and `string s[N] = other;` copy the characters up to the terminator, at most N−1 of them, then a terminator. A literal that does not fit is a compile-time error; a longer string at run time is cut short. A `string` field of a record (`p.name = "Ada";`) is a buffer too.
- `.len` scans for the null terminator. `.capacity` is N.
- Indexing gives single bytes. Writes are bounds-checked against N−1.
- For a `string s[]` open-array parameter, `.capacity` is the string's capacity, passed by the caller: a fixed string's size, a heap string's capacity, or the capacity of a row of an array of strings. A `string s` parameter passed on to one gives its length, since its capacity is not known there. `.len` still scans for the terminator. A string passed to a `u8 b[]` parameter gives its length: `b.len` is the number of characters.
- A string literal used in an expression evaluates to the address of a read-only copy in the string table. You can pass it to a `string s` or `string s[]` parameter that the function does not write through (writing through one is found at compile time, see [3.7](#37-functions)). Its `.len` is the number of its characters and its `.capacity` one more, also in a function with a `string s[]` parameter. Methods can be called on it: `"abc".hash()`.
- Strings are not compared with `==`: use `a.equals(b)` or `a.compare(b)` from `lib/string.act`.
- `string g[N] = "text";` at the top level starts with the text; `const string NAME = "text";` is a string constant (see [3.4](#34-declarations)).
- The name of a string constant can be a starting value wherever a literal can: `string g[16] = NAME;`, in a table (`string t[2][16] = {NAME, "two"};`) and in a record's field.
- **A heap string given text:** `string s[] = "text";` makes a heap string that starts with the text, its capacity the text's length and the terminator. So does `s = "text";`, for a heap string that is a variable or a record's field. Any string that is not on the heap (a literal, a string constant, a buffer, a parameter) is **copied** into a new heap string; a heap string is moved. The string that `s` had before is not freed: destroy it first.
- `ref string w[3] = {"a", NAME};` gives elements their own heap strings; `w[2]` starts empty.
- **At the top level** both forms are made before `main`, and hold only literals and string constants:

```c
const string NAME = "particle";
string title[] = NAME;                // on the heap before main runs
ref string words[3] = {"a", "b"};     // words[2] starts empty

void main() {
    title[0] = 'P';                   // its own copy: NAME doesn't change
    title.destroy();                  // the program destroys them, as any heap value
    title = "another";                // or gives them another value
}
```

  They need code, which runs before anything else of the program: from the startup code, before `main`; in a ParticleMan mini program, before `ModuleMain`. In a ParticleMan **dynamic library** it runs at the first call of any of the library's functions, whoever makes it, and once. When core 0's kernel frees the library, the library destroys these strings first; what else it put on the heap is its own to destroy. A program is not told that it ends: destroy what it made, above all in a mini program, which uses the kernel's heap.

**Arrays of strings:** `string names[3][8]` is 3 strings, each a buffer of 8 bytes. `names.len` is 3. `names[i]` is one string: `names[i].len` scans it, `names[i].capacity` is 8, `names[i][j]` is a character, `names[i] = "abc"` copies into it, and it can be passed to a `string s` or `string s[]` parameter. `string names[3][8] = {"ann", "bob"};` gives the strings their values, and `string names[][]` is an open-array parameter that takes the whole array.

**Arrays of references:** `ref T a[N]` (and `ref T a[N][M]`) holds N references to values of a user-defined type `T`, or to strings. It can be a local or a global, and `ref T a[]` is an open-array parameter that takes one.

```c
type Node { u32 val; };

u32 total(ref Node xs[]) {
    u32 t = 0;
    for (u32 i : 0..xs.len) {
        if (xs[i].exists()) { t += xs[i].val; }
    }
    return t;
}

void main() {
    ref Node nodes[4];            // all empty
    nodes[0] = Node.create();
    nodes[0].val = 3;
    Node n = Node.create();
    nodes[1] = n;                 // n is moved into the array
    u32 sum = total(nodes);
    nodes[0].destroy();           // frees it and leaves nodes[0] empty
    nodes[1].destroy();

    ref string words[2];
    words[0] = "one";             // copied into a new heap string
    words[1] = string.create(16); // a heap string variable is moved in
    words[0].destroy();
    words[1].destroy();

    ref Node pool[] = Node.createArray(3);  // a heap array of 3 empty references
    pool.resize(5);               // the new elements are empty
    pool.destroyArray();          // frees only the array (shallow)
}

type Tree {
    u32 val;
    ref Tree kids[2];             // a fixed array of references in the record
    ref Tree more[];              // a reference to a heap array of references
};
```

- The references start empty. An element can be given `T.create()` or another reference, and `nodes[i].unset()` empties it. Giving it a variable moves the variable's reference into the array.
- The flow analysis does not follow elements: using one that is empty (`nodes[i].val`, a method call, passing it, `.len` of a string element) is checked at run time, like a `ref` field. A variable given an element may be empty, so check it with `.exists()` first.
- The elements of a `ref string` array own heap strings. A value that is not a heap string (a literal, a fixed buffer, another element) is copied into a new heap string whose capacity is its length plus the terminator; a heap string variable, and what a function gives as a `string[]`, is moved in. Every element that is set must be destroyed.
- `a.len` is N. `words[i].len` scans the string and `words[i].capacity` reads its heap header. `words[i][j]` is a character of the string and may be written. The strings of `main`'s command-line array are the exception: they are read-only and have no capacity.
- `nodes[i].destroy()` frees the value and leaves the element empty.
- An open-array parameter `ref T xs[]` takes an array of references, and `T xs[]` an array of values; passing one for the other is an error.
- `ref T a[] = T.createArray(n)` makes a heap array of n empty references (locals, globals and fields; `string.createArray(n)` for strings). The declaration decides whether `createArray` makes values or references; giving an array of values to an array of references, or the reverse, is an error. `a.len` is the current length.
- `a.resize(m)` keeps the first elements; growing adds empty references, and shrinking drops the last ones without destroying what they point at, so destroy them first.
- `a.destroyArray()` frees only the array (it is shallow): destroy the elements first. This holds even when their type has its own `destroy`.
- A record field can be a fixed array of references (`ref T kids[4]`) or a reference to a heap array of references (`ref T more[]`). The element type must be a user-defined type or `string`.

## 3.10 Heap allocation and ownership

### Operations

| Expression | Effect |
|------------|--------|
| `T.createArray(n)` | Allocates an array of `n` zeroed elements of type `T` (any scalar or user-defined type). Assign it to `T name[]`. |
| `string.create(cap)` | Allocates a string buffer of capacity `cap`, initially empty. |
| `T.create()` | Allocates one `T`, zeroed, and returns a reference to it. |
| `T.create(f: v, ...)` | The same, with fields given values by name (see [3.8](#38-user-defined-types)). |
| `h.resize(n)` | Resizes heap array `h` to `n` elements and updates `h`. New elements are zero. |
| `h.destroyArray()` / `h.destroy()` | Frees `h` and leaves the reference empty. Runs the type's own `destroy` first, if it has one (see below). |
| `h.exists()` | 1 if `h` has a value, 0 if it is empty. |
| `h.unset()` | Empties the reference (a statement). |
| `a.sameAs(b)` | 1 if `a` and `b` refer to the same value (or are both empty), else 0. |

Declare the variable to match:

```c
type Point { s32 x; s32 y; }

void main() {
    u32 buf[] = u32.createArray(64);
    Point pts[] = Point.createArray(8);
    string s = string.create(128);        // 'string s[] = ...' also works
    Point p = Point.create();
    ref Point q;                          // empty until given a value
    p.destroy();
    s.destroy();
    pts.destroyArray();
    buf.destroyArray();
}
```

There is no null: a reference is never `0`. One declared `ref T name;` (a user-defined type) or `T name[];` (a heap array or string) without a value starts empty. Giving a reference `0`, passing or returning `0` for one, and comparing one with `0` are errors.

Heap arrays and strings carry a 4-byte header that holds the length (arrays) or capacity (strings). `.len`, `.capacity` and bounds checks read this header.

### A type's own `destroy`

`void T.destroy() { ... }` says what must happen when a `T` is destroyed, usually destroying what its fields refer to. A type without one works as if it were not there.

- `x.destroy()`, where `x` is a reference to a `T` on the heap, empties `x`, runs `T.destroy`, and then frees the memory. `T.destroy` must not free the value itself: `this.destroy()` is an error, as for any parameter.
- `x.destroy()`, where `x` is a `T` stored in place (a variable, a field or an array element), only runs `T.destroy`: there is no memory to free. `x` can still be used afterwards.
- `a.destroyArray()`, where `a` is a heap array of `T`s stored in it, runs `T.destroy` for each element, from the first, and then frees the array. An array of references (`ref T a[]`) leaves its elements alone.
- Nothing else runs it: not the end of a block or of the program, not `unset()`, not destroying the value that holds `x`, and not the elements that `resize()` drops. A type destroys the values stored in its own fields by calling their `destroy()`.
- A type that embeds `T` (`T;`) and has no `destroy` of its own uses `T`'s. One that has its own can call `this.T.destroy();`.
- It has no parameters and no result, and there is one for each type. In a package, the `destroy` of a `pub` type is `pub`.
- It must be ready for fields that are empty: test them with `exists()`.

### Ownership rules

These rules are checked at compile time, along every path through each function, for the references held in its variables and parameters:

1. A variable that receives a heap allocation **owns** it. `create()`, `createArray()` and `string.create()` give a valid reference.
2. `b = a`, `T b = a;` and `obj.field = a`, where `a` is a reference variable, **move** the reference to `b` or the field. After that, `a` cannot be used at all, not even tested, until it is given a new value.
3. `x.unset()`, `x.destroy()` and `x.destroyArray()` make `x` empty. A local reference declared without a value is empty. `x.unset()` is an error while `x` is certainly still the owner of a value: destroy it, or move it, first.
4. A reference must be **definitely valid** to be used: reading or writing a field or element, `.len`, `.capacity`, calling a method on it, passing it to a function, destroying or resizing it. On every path to the use, it must have been allocated, received from a function that always returns a valid reference, or tested with `exists()`; or it came with an `Err` that was tested ([3.17](#317-errors)).
5. Assigning, returning, comparing (`sameAs`) and testing (`exists()`) a reference only require that it has not been moved.
6. Where paths meet (after an `if`, at the top of a loop), a reference that is valid on one path and empty or moved on another **may be** empty or moved, and must be tested before it is used.
7. A function returns a valid reference when every `return` in it gives a definitely valid one, even when it calls itself. Otherwise a call's result may be empty. The same holds for each reference of a tuple result, position by position.
8. Parameters are valid on entry and **borrowed**: they cannot be destroyed, or moved into a variable that owns a reference.
9. References in globals and fields are not followed. A variable given one may be empty. With reference checks on, using an empty reference held in a global or a field traps (see [2.3](#23-bounds-and-reference-checking)). Reading a field into a variable copies the reference; using one copy after the value was destroyed through the other is not caught.

10. **What a method gives back:** a method whose every `return` gives `this` gives the value that it was called on, which has an owner already. The result can be used at once: another method called on it, a field read, given to a function. Keeping it in a variable or a field, returning it, or destroying it is an error. When the value has no other owner, it can be kept:

```c
type Path { u32 steps; }
Path Path.go(u32 n) { this.steps += n; return this; }

void main() {
    Path a = Path.create();
    a.go(1).go(2);                      // a chain
    u32 n = a.go(3).steps;
    // Path b = a.go(1);                // error: 'a' owns it
    Path c = Path.create().go(1);       // c is its only owner
    a.destroy();
    c.destroy();
}
```

Nothing frees memory automatically.

## 3.11 Tasks

```
task name(State t, other parameters...) { body }

protokernel.yield(t);
protokernel.waitUntil(t, condition);
protokernel.pkExit(t);
```

A task is a function that can pause and resume. The `protokernel` package (`lib/protokernel/`, imported as `github.com/jockm/Particle/lib/protokernel`) declares the three operations as prototypes, together with the status constants `PK_WAITING` (0), `PK_YIELDED` (1), `PK_EXITED` (2) and `PK_ENDED` (3), the state type `pt` (`u16 lc;`) and the inline initializer `pkInit(p)`. A program uses them through the package's name: `protokernel.yield(t)`, `protokernel.PK_YIELDED`, `protokernel.pt` (or the name it imports the package as).

**Declaring a task:**
- The first parameter is the task's **state**: an instance of a type whose **first field is `u16`**. The resume point is kept there. More parameters are allowed; they are passed afresh on every call.
- A task returns a `u16` status and has no declared return type. `return;` ends the task; `return value;` is an error.
- A task can be called like a function and used as a function value of type `fn(State, ...) -> u16`.
- A task must have a body, and cannot be `inline`.

**Operations:**
- They are allowed only inside a task, and their first argument must be the task's state parameter.
- They are statements, because they return from the task. Using one inside an expression is an error.
- The compiler numbers the resume points itself.

**Behavior:**
- On entry, the task reads its resume point. At the start (0) it runs from the top; otherwise it continues where it paused.
- `yield(t)` returns `PK_YIELDED`. The next call resumes just after it.
- `waitUntil(t, cond)` evaluates `cond`. If it is true, execution continues. If it is false, the task returns `PK_WAITING`, and the next call evaluates `cond` again.
- `pkExit(t)` resets the resume point and returns `PK_EXITED`. The next call starts from the top.
- Running off the end, or `return;`, resets the resume point and returns `PK_ENDED`.

**Locals:**
- Locals do not survive a pause. Reading a local after a pause, when it was set before the pause and not set again since, is an error. Keep such values in the state.
- A `for` loop whose body pauses is an error, because its counter is a local. Use a `while` loop with the counter in the state.
- Parameters other than the state are passed on every call, so they can be read after a pause.

## 3.12 Hardware intrinsics and traps

| Call | Generates | Notes |
|------|-----------|-------|
| `trap(N)` | `TRAP N` | `N` is a constant from 0 to 15; anything else is an error. Evaluates to 0. |
| `readFifo(CH)` | `FIFO.R` | Blocking read from channel `CH`. Returns the word read. |
| `writeFifo(CH, value)` | `FIFO.W` | Writes `value` to channel `CH`. |
| `tryReadFifo(CH, x)` | `FIFO.TRYR` | Non-blocking read into the variable, field or element `x`. Returns 1 and stores the word if data was waiting; otherwise returns 0 and leaves `x` unchanged. |
| `peek8(addr)` | `LD8` | Reads the byte at `addr`. Returns it, zero-extended. |
| `peek16(addr)` | `LD16` | Reads the halfword at `addr`. Returns it, zero-extended. |
| `peek32(addr)` | `LD32` | Reads the word at `addr`. Returns it. |
| `poke8(addr, value)` | `ST8` | Writes the low byte of `value` at `addr`. |
| `poke16(addr, value)` | `ST16` | Writes the low halfword of `value` at `addr`. |
| `poke32(addr, value)` | `ST32` | Writes the word `value` at `addr`. |
| `callAddr(addr)` | `JMP R13, R14` | Calls the code at `addr`, which must return with `RRET`. Returns what it leaves in R1. |
| `asm("text")` | verbatim | Each line of `text` becomes one assembly line. |
| `osCall(call, a2, a3, a4)` | `TRAP 1` | ParticleMan's OS call: the call number in R1, the arguments in R2–R4; returns `(u32 result, u32 error)`. An array or a string passed to it goes as its address. Particle only; the `particleman` package uses it (ParticleMan's toolchain.md). |

`CH` must be a constant. The address of the `peek` and `poke` functions and `callAddr` can be any value computed at run time (where an `@` address must be a constant); a word address should be a multiple of 4 and a halfword address a multiple of 2 (a misaligned access raises trap 14). They are for monitors, loaders and drivers; nothing checks what is at the address. A program that declares a function with one of these names calls its own function instead (`osCall` too).

### Trap handlers

```
trap(N) name() { body }
```

declares the function that runs when trap `N` is taken, by a `TRAP N` instruction or by hardware (a fault). For an `MBOX` from another core, see [Mbox handlers](#mbox-handlers).

- `N` is a constant from 1 to 15; in a ParticleMan program (`--type program`), 5 to 13, as the others are the worker stub's. Binding trap 0 (reset) is not supported yet, since vector 0 runs the startup code.
- A handler has no return value and takes no arguments. The empty `()` is required, and so is a body.
- A handler runs only as a trap. Calling it or using it as a function value is an error.
- At most one handler per trap, `trap(N)` and `mbox(N)` together.

### Mbox handlers

```
mbox(N) name(u32 value, u32 source) { body }
```

declares the function that runs when another core's `MBOX` on vector `N` comes. `value` is the word sent, and `source` the core that sent it.

- `N` is a constant from 1 to 13. 14 and 15 are the faults' vectors.
- The two `u32` parameters are required, their names are free, and there is no return value.
- It runs only when an `MBOX` comes. Calling it or using it as a function value is an error.
- The interrupted code keeps every register: the vector's entry code saves them on the stack (36 bytes, besides the handler's own frame), calls the handler and returns with `RETI`. Trap handlers use the shadow registers instead; an `MBOX` may come while one runs.
- No other `MBOX` is taken while a handler runs. Keep it short: the core's queue holds 4.
- Don't use `trap(N)`, the heap (`create`, `destroy`, `resize`) or an OS call in an mbox handler: the interrupted code may be in the middle of one.
- `MBOX` traps are off until the program has its stack and its `fast` globals. `asm("DI");` turns them off and `asm("EI");` on.
- `--type bare` (the default), `--type os` and `--type program` have them; a ParticleMan program has vectors 5 to 13, for `trap(N)` too. A module, library or driver can't have one: the vectors belong to its host.
- In a ParticleMan program, `particleman.sendMbox(core, vector, value)` sends one to the program on another worker; `core` is its process id, from `run` or a handler's `source`. Without a handler there, or before that program's `main`, it is dropped. A handler that never returns holds up Ctrl-C and `kill`.
- `mbox` is a word of its own only here: a function or variable may still be called `mbox`.

The vectors are defined by the Particle specification:

| Vector | Address | Use |
|--------|---------|-----|
| 0 | `0x100` | reset (the startup code) |
| 1 | `0x110` | inbound mailbox / inter-core notification |
| 2–13 | `0x120`–`0x1DF` | software and user-defined traps |
| 14 | `0x1E0` | misaligned memory access |
| 15 | `0x1F0` | undefined / illegal opcode |

A vector with no handler simply returns. For a fault such as a misaligned access, that returns to the faulting instruction, which faults again.

## 3.13 Compile-time evaluation

Constant expressions are used by `const`, `verify`, `enum` values, array dimensions, `@` addresses, `case` labels, trap numbers, FIFO channels and global initializers. Any other expression made only of constants is also computed at compile time. They may contain:

- integer literals and character literals
- names of `const` values and `enum` members, in any order (a cycle is an error)
- constants defined with `-D`
- `sizeof(...)`
- unary `- ~ !`
- binary `+ - * / % & | ^ << >> == != < <= > >= && ||` (`&&` and `||` are logical operators)

Constant expressions are computed **exactly**, with no limit on size: `-1 < 0` is true, and `(1 << 40) >> 20` is `0x100000`. Division truncates toward zero, and the remainder has the sign of the dividend. Division or remainder by zero is an error, and so is a negative shift count.

**Types of constants:**
- Literals, character literals, `true`, `false`, `enum` members, `sizeof`, constants from `-D`, and expressions made only of those are **untyped**. Comparisons, `!`, `&&` and `||` give an untyped 0 or 1.
- A `const` has its declared type, and its value must fit it. An expression involving a typed constant has that type, and its result must fit: with `const u8 A = 200;`, `A + A` is an error. `~` on an unsigned typed constant flips the bits of its width: with `const u16 M = 0xFFFF;`, `~M` is 0. Two typed constants of different types combine like variables: `s32` if either is signed, otherwise `u32`.
- An untyped constant takes the type it is used as, and must fit it: the variable it initializes or is assigned to (also with `+=` and the like), the parameter it is passed as, the function's return type, the `switch` value's type for a `case` label, or the type of the other operand of a binary operator. The result of an operator on variables is a 32-bit value: `s32` if it is signed under the rule in [3.5](#35-expressions-and-operators), otherwise `u32`. A shift count only has to be non-negative.
- Anywhere else, an untyped value must fit in 32 bits (−2³¹ to 2³²−1).
- A typed constant used where another type is expected behaves like a variable of its type, and is not checked.

| Integer type | Range |
|--------------|-------|
| `bool` | 0 to 1 |
| `u8` | 0 to 255 |
| `s8` | −128 to 127 |
| `u16` | 0 to 65535 |
| `s16` | −32768 to 32767 |
| `u32` | 0 to 4294967295 |
| `s32` | −2147483648 to 2147483647 |

## 3.14 Keywords

**In use:** `asm` `bool` `break` `case` `const` `continue` `default` `defer` `else` `enum` `extern` `f32` `f64` `false` `fast` `fn` `for` `if` `import` `inline` `onerror` `package` `pub` `ref` `return` `s8` `s16` `s32` `s64` `sizeof` `static` `string` `switch` `true` `type` `u8` `u16` `u32` `u64` `verify` `void` `volatile` `while`

**Built-in names** (identifiers with special meaning): `this`, `trap`, `readFifo`, `writeFifo`, `tryReadFifo`, `peek8`, `peek16`, `peek32`, `poke8`, `poke16`, `poke32`, `callAddr`, and the methods `create`, `createArray`, `destroy`, `destroyArray`, `resize`, `exists`, `unset`, `sameAs`, `copyFrom`, `len`, `capacity`. `task` starts a task declaration when it is followed by a name and `(`, and `interface` an interface when it is followed by a name and `{`. `as` names an import only after a package import's path. `yield`, `waitUntil` and `pkExit` are task operations when they come from the `protokernel` package.

## 3.15 Known limitations and pitfalls

These come from the current compiler's behavior. Code around them until they change.

| Issue | What happens | Workaround |
|-------|-------------|------------|
| Trap 0 cannot be bound | Compile error | Not decided yet. |

## 3.16 Channels

Typed, one-way channels between cores, layer 1 of [Channels and Processes in Action](Proposals/Completed/action_csp_proposal.md) (PM-674 to 676). Particle only for now: the LLVM compiler reports a program that uses them.

```c
type Job {
    u32 id;
    s32 x;
}

u32 square(u32@ to, @u32 from, u32 n) {   // ends given as arguments
    to @= n;
    return @from;
}

u32 main() {
    u32@ toW = chan.output(1);   // the end of local channel 1
    @u32 fromW = chan.input(2);
    Job@ jobs = chan.output(3);
    Job j;
    j.id = 1;
    j.x = 7;
    jobs @= j;                              // two words, never split
    return square(toW, fromW, 5);
}
```

**Types.** `@T c` declares an end that receives messages of type `T`, and `T@ c` one that sends them. The `@` is on the same side as when the end is used: `x = @c` receives, `c @= x` sends (AT-725). `T` is a scalar (`u8` to `u32`, `s8` to `s32`, `bool`), or a type whose fields are scalars, fixed arrays of them, or such types, at most 64 words: a message carries values, never references. A channel end is a local variable, a global, or a parameter (passed as its channel number), not a field, an array element or a return value. It is used only as one: to send or receive, by its methods, given to a parameter of the same channel type, or assigned from an end of the same type; anything else (arithmetic, giving it to a `u32`) is an error.

(An address has its `@` after the name, `u32 REG @ 0x8000;`, so the two are never confused: see [3.4](#34-declarations).)

**Ends.** `chan.input(n)` and `chan.output(n)` are the ends of local channel `n`, which the cluster's routing joins to another core's. The message type is that of the end they are given to (AT-727). Networks (`process`, `network`) and `spawn` hand ends out instead.

**Sending and receiving** wait until they can go ahead:

| Written | On | Does |
|---|---|---|
| `c @= x;` | `T@` | Waits until the channel has room for the whole message, then sends it (`FIFO.STAT`, then a `FIFO.W` a word) |
| `x = @c;` | `@T` | Waits for a message and puts it in `x`: a variable, a field or an element, also one declared there, `Job j = @c;` |
| `@c;` | `@T` | Waits for a message and drops it |

- `c @= x;` is a statement: it has no value, and can't be used inside another one.
- `@c` is a value when the message is a scalar, so it can be part of an expression: `sum += @c;`, `if (@c == 0) return;`. Each `@c` takes a message of its own.
- A record goes into a variable: `x = @c;` or `Job j = @c;`, not inside an expression. Its fields are copied into `x`. (Other records can't be copied with `=`; see [3.8](#38-user-defined-types).)

**Methods** never wait:

| Call | On | Does |
|---|---|---|
| `c.trySend(x)` | `T@` | Sends and gives `true` if there's room; otherwise `false`, and sends nothing |
| `c.tryRecv(x)` | `@T` | If a whole message is waiting, puts it in `x` and gives `true`; otherwise `false`, `x` unchanged |
| `c.ready()` | both | `@T`: a whole message is waiting. `T@`: there's room for one |
| `c.count()` | `@T` | How many whole messages are waiting |

**`select`** (layer 2) waits until one of several channel operations can go ahead, does that one, and runs its case:

```c
select {
case jobs @= next if (next < last):   // a guard: the case is left out while it is false
    next = next + 1;
case u32 sq = @squares:               // declares sq, for this case only
    sum = sum + sq;
case n = @counts:                     // or puts the message in an existing variable
    if (n == 0) break;                   // break leaves the select
    total = total + n;
default:                                 // no case is ready: don't wait
    idle = idle + 1;
}
```

- Each case sends (`case c @= x:`) or receives (`case x = @c:`, `case u32 x = @c:`, or `case @c:` to drop the message), then a colon and its statements, up to the next `case`, `default` or the closing brace. A case ends by itself, and `break` leaves the `select` early. `continue` directly in a case is an error (in a `switch` it would mean fall through); in a loop inside a case it is the loop's.
- Guards are evaluated once, when the `select` starts.
- Without `default`, the `select` waits (polling with `FIFO.STAT`) until a case is ready. With one, it runs `default` when none is.
- When several cases are ready, the one after the case chosen last time, at this `select`, goes first (round robin), so a busy channel can't keep the others waiting. Every run chooses the same way.
- `select` is a keyword only before `{`; elsewhere it is an ordinary name.

**`process` and `network`** (layer 4) say, at build time, what runs on each core and how the channels join them:

```c
process worker(@u32 jobs, u32@ answers) {
    while (true) {
        u32 n = @jobs;
        if (n == 0) return;          // the core stops
        answers @= n * n;
    }
}

process boss(u32@ jobs, @u32 answers, u32 count) { ... }

network farm {
    chan u32 jobs, answers;         // both ends of each

    core 0: boss(jobs, answers, 10);
    core 1: worker(jobs, answers);
}
```

- A `process` is a function that returns nothing and that a network places on a core. Its parameters are channel ends and values; when it returns, its core stops (`TRAP 0`).
- A `network` declares its channels, a `chan T` here being both ends, and places a process on each core with `core N:`. Each channel goes to exactly one sending parameter (`T@`) and one receiving parameter (`@T`) of the same message type. A core runs one process, and the cores must exist on the cluster. A program has one network, and with it no `main`.
- The compiler numbers each core's ends itself, 1 up in the order of the process's parameters (PM-679); a psim core has channels 1 to 3, 0 being the console. The cluster's size is psim's unless `action.json`'s `cluster` says otherwise (PM-680).
- The program is built once for each core (PM-678). `pbuild farm.act -o build/farm.bin` makes `build/farm.core0.bin`, `build/farm.core1.bin` and so on, and `build/farm.json`, the psim cluster file that joins them; `pbuild --sim` runs it. By hand: `action farm.act --cluster build/farm.json`, then `action farm.act --core N` for each core it prints. Each image holds the whole program, with a `main` that makes its core's ends and calls its process.
- `process`, `network` and `core` are keywords only in these places; elsewhere they are ordinary names.

**`spawn`** (layer 5, ParticleMan) starts one of the program's processes while it runs, on a free worker:

```c
process squarer(@u32 jobs, u32@ answers) { ... }

u32 main() {
    (u32@ toA, @u32 aJobs) = chan.create();
    (u32@ aAnswers, @u32 fromA) = chan.create();
    if (!spawn squarer(aJobs, aAnswers)) {    // the ends go to the child
        ...                                    // no worker free
    }
    toA @= 7;
    u32 sq = @fromA;
    ...
}
```

- `chan.create()` makes a channel and gives both its ends, as a pair: `(T@ a, @T b) = chan.create();`. The number comes from ParticleMan (`PmCallChannel`). A worker has two channels to give, 2 and 3, and each carries a link each way, to different children (PM-708): its output half and its input half are routed apart. When one end of a pair goes to a `spawn` in the same function, `create` tells ParticleMan which end the parent keeps, so it takes only that half; otherwise it takes the whole channel, as before. So a parent can talk both ways with two children at once, and a child with two ends can still give its free halves to children of its own. A half goes back when its child ends.
- `spawn p(ends)` is true when the process started. It is false at once when no worker is free, and the ends given are closed (PM-681). An end given to `spawn` goes to the child: the parent can't use it anywhere else in the function (PM-685). A spawned process takes channel ends only, two at most: send it values over a channel (PM-686). `spawn` on its own is a statement too.
- The child is its own image, `<program>.<process>.prg` beside the program's (PM-677); `make particleman-programs` builds one for each `process` in a standard program, with `pbuild --process NAME`, which gives it a `main` that makes its ends (channels 2 and 3, in the order of its parameters) and calls it. It writes where its parent writes (PM-684), and ParticleMan stops it when its parent ends (PM-683). A process may spawn the program's processes too: its children's images are the program's, as its parent's are (PM-708).
- `apps/particleman/prog/farm` is an example; `make test-particleman-shell` runs it, and `test/prog_spawn.prg`, which spawns until no worker is free. `prog/mandel` talks both ways with two children at once, and `prog/heat` makes a chain, each part spawning the next (PM-708); `make test-particleman-prog-run` runs both.

`readFifo`, `writeFifo` and `tryReadFifo` stay, for raw channel numbers. A program with no channels compiles exactly as before. `make test-csp` runs the tests in `apps/act/csp` as psim clusters (`l1`: the operations; `l4_forms`: every way to write them; `l2`: `select`, a boss and two workers on three cores; `l4_farm`: a network of three cores, built by `pbuild`). Not yet: a timeout case in `select`, several processes on one core, `spawn` (with the moves that keep a channel to one sender and one receiver), channels in tasks, and LLVM.

## 3.17 Errors

A function that can fail returns an **`Err`**, as its last value or its only one. It is a built-in type, in both compilers:

```c
error SyntaxErr {
    u32 line;
    const string TEXT = "syntax error";
}

(u32, Err) digit(string s, u32 at) {
    if (s[at] < '0' || s[at] > '9') return (0, SyntaxErr.make(line: 1));
    return (s[at] - '0', Err.none);
}

void main() {
    (u32 d, Err e) = digit("x1", 0);
    if (e.failed()) {
        string why[40];
        e.message(why);               // "syntax error"
        trap(1);
    }
    trap(0);
}
```

**Kinds.** `error Name { ... }` declares a kind of error, and `error Name;` one with no fields. A kind may be `pub`, and is then named with its package as usual (`os.NotFound`).

- Its fields are numbers of up to 32 bits, bools and enums, and take at most 12 bytes. An error has no strings and no references: keep a text in a table, and its index in the error. The fields are seen wherever the kind is, without a `pub` of their own.
- It may **embed** other kinds, as a type embeds a type, and is then each of them, and has their fields: `error ParseErr { SyntaxErr; u16 col; }`. Inside it, an embedded kind takes whole words (4 bytes).
- `const string TEXT = "...";` is its text.

**An error is a plain value** of four words, wherever it is: a variable, a parameter, a field, an element or a result. It is copied when it is given to something, uses no heap, and is not destroyed. An `Err` holds an error of any kind, or none; a variable of a kind (`ParseErr p`) holds that kind only.

| Written | Meaning |
|---------|---------|
| `Err e;`, `Err.none` | no error |
| `ParseErr.make(line: 3, col: 7)` | an error; fields that are left out are 0 |
| `e.failed()`, `e.ok()` | whether it is an error, or none |
| `e.is(SyntaxErr)` | whether it is that kind, or one that embeds it at any depth |
| `e.kind == ParseErr`, `!=` | whether it is exactly that kind |
| `switch (e.kind) { case ParseErr p: ... default: ... }` | the case of its kind (see [3.22](#322-the-type-switch)) |
| `e.as(SyntaxErr)` | its fields as that kind; `TRAP 15` when `e.is(SyntaxErr)` is false |
| `e.message(out)` | its text, copied into a string buffer as far as it fits |

- **The fields don't change.** They are given once, in `make`, and read from a value of the kind: `e.as(SyntaxErr).line`, or `p.line`. For other values, make a new error: `e = ParseErr.make(line: p.line, col: 9);`.
- **An error is not dropped by accident.** A call whose results include an error can't be a statement of its own. `_ = f.close();`, or `(n, _) = f.read(buf);`, drops the error on purpose. `defer f.close();` drops it too: there is nowhere left to give it to. `onerror f.close();` runs only when the function returns an error ([3.6](#36-statements)).
- **What comes with an error is there when there is no error.** A reference that a function returns with an `Err` may be empty, and testing the error is all it needs:

  ```c
  (File f, Err e) = open("a");
  if (e.failed()) return e;
  f.read();                            // f has a value here: no f.exists()
  ```

  The compiler checks this in the function too: every `return` there that may give no error must give a reference that has a value. When one doesn't, the caller tests `f.exists()` as before. It also does for a function whose code the compiler doesn't see (`asm`, `extern`, a dynamic library), and for one called through a function value. `e.ok()`, `e.failed()` and `e.is(...)` are followed, also in `&&`, `||` and `!`, for errors in local variables and parameters. `trap(N)` doesn't count as leaving the function: write a `return`.
- Errors are not compared with `==`, and there is no short way to pass one on: write `if (e.failed()) return (0, e);`.
- **The text** is that of the kind's own method when it has one, then its `TEXT`, then that of the first kind it embeds that has either, and else its name:

  ```c
  error Port { u32 number; }

  void Port.message(string out[]) {
      out = "port 0 is in use";
      out[5] = u8('0' + this.number);
  }
  ```

- **Dynamic libraries.** A kind is known by a number made from its full name (its package's import path and its name), so it is the same kind in a program and in the libraries it uses. A library may return a kind that the program doesn't know: `is` finds the kinds that it embeds, and its text is there. The compiler reports two kinds of a program that have the same number.
- An error can't be sent on a channel: it is known by an address in its core's memory. Send a number.
- `error` is an ordinary name everywhere but at the start of such a declaration. A program that has a type of its own named `Err`, and no `error`, keeps it.

**In a register or on the stack.** An error is passed by address, as a value of any user-defined type is. A function that returns one takes the address of the place for it as a parameter more, after its own: `(u32, Err) f(u32 n)` is called as `u32 f(u32 n, Err out)`, and `Err g()` returns the address it was given. An `asm` or `extern` routine that returns an error does the same. The first word is the address of the kind's descriptor, or 0 for no error (a pointer, so an `Err` is 24 bytes in a 64-bit program).

## 3.18 Templates

A **template** is a function with one or more type parameters, in brackets before its result:

```c
[T] void sort(T list[]) {
    for (u32 i : 1..list.len) {
        T held = list[i];
        u32 j = i;
        while (j > 0 && list[j - 1] > held) {
            list[j] = list[j - 1];
            j--;
        }
        list[j] = held;
    }
}
```

It makes no code of its own, and it can't be called. A `type` line makes a function of it, with a name of its own, a type for each type parameter, and the template's result, name and parameter types as the template has them:

```c
type sortWords = [T = u32] void sort(T[]);
type sortSigned = [T = s16] void sort(T[]);

void main() {
    u32 words[4] = {7, 1, 9, 3};
    sortWords(words);
}
```

`sortWords` is an ordinary function: it can be called, given to a variable of a function type, and overloaded (two `type` lines may use one name when their parameters differ). It costs what the same function written by hand costs.

**What `T` can be:** a number type, `bool`, `string`, an enum, a user-defined type, a function type, or an alias of one of them. It can't be an array; a template takes an array as `T list[]`. The code is checked for each type it is used with, as if it were written with that type. So `sort` works for numbers, and for a `Point` it is an error, because `>` doesn't compare two `Point`s. A template that nothing uses is only checked for its syntax.

**One text for every type.** Some things differ between numbers, strings and values of user-defined types. In the code of a template or a generic type, write what is right for a user-defined type, and it is right for all of them:

| In the code | For a number, `bool`, enum or function | For `string` | For a user-defined type |
|---|---|---|---|
| `T a` as a parameter | `u32 a` | `string a` | `Point a` |
| `ref T held;` or `ref T held = list[i];` | `u32 held` | `string held[]`, a heap string | `ref Point held` |
| `ref T items[]` | `u32 items[]` | `ref string items[]` | `ref Point items[]` |
| `T` or `(T, bool)` as the result | `u32` | `string[]`, a heap string | `Point` |
| `a.equals(b)`, `a.compare(b)`, `a.hash()` | built in (not for a function; `hash()` not for `f32` and `f64`) | in `lib/string.act` | the type's own methods |
| `a.exists()` | true | tests it | tests it |
| `a.destroy()` | does nothing | frees it | frees it |
| `a.unset()` | makes it 0 | makes it empty | makes it empty |

`T items[]` without `ref` is an array of values in place, and an error for `string`, where it would be one string. A string that is a parameter can't be returned, in a template as elsewhere: it is the caller's. `equals()`, `compare()` and `hash()` of a number, a `bool` or an enum work everywhere, not only in a template: `a.equals(b)` is `a == b`, `a.compare(b)` is less than 0 when `a` is less, more than 0 when `b` is, and 0 when they are the same, and `a.hash()` is a `u32` in which every bit of `a` counts. A user-defined type that is compared or hashed in a template declares the methods itself (`s32 Place.compare(Place other)` for an order):

```c
type Place {
    s32 x;
    s32 y;
}
bool Place.equals(Place other) { return this.x == other.x && this.y == other.y; }
u32 Place.hash() { return this.x.hash() ^ this.y; }
```

Two values that are equal must have the same hash.

**A function as a parameter** has its type written out in a template or a generic type's method, since it can have `T` in it. Elsewhere a function type has a name (see [3.7](#37-functions)).

```c
[T] u32 howMany(T list[], fn(T) -> bool yes) {
    u32 n = 0;
    for (T x : list) if (yes(x)) n++;
    return n;
}
type howManyWords = [T = u32] u32 howMany(T[], fn(T) -> bool);

void main() {
    u32 list[4] = {3, 9, 1, 7};
    u32 large = howManyWords(list, fn(u32 x) -> bool { return x > 5; });     // 2
}
```

**Order of the words:** `pub`, `static` and `inline` come first, as everywhere: `pub inline [T] T max(T left, T right) { ... }`.

**Methods and static functions of a type** are made in the same way, with the type's name in front:

```c
type Port {
    u16 id;
    u32 value;
}

[Self, K, V] V getOr(Self target, K id, V fallback) {
    if (target.id == id) return target.value;
    return fallback;
}

[T] T larger(T left, T right) {
    if (left > right) return left;
    return right;
}

Port.get = [Self, K = u16, V = u32] V getOr(Self, K, V);     // a method
static Port.larger = [T = u16] T larger(T, T);               // a static function

void main() {
    Port p = {id: 80, value: 42};
    u32 v = p.get(80, 0);
    u16 id = Port.larger(p.id, 443);
}
```

The first parameter of a method's template is the value it is called on. A type parameter named `Self` needs no type there: it is the type in front. As with any method, the line belongs in the type's own package.

**Packages:** a `pub` template can be used in another package, as `[T = u32] T geo.pick(T, T)`. Its code still belongs to its own package: it uses that package's names, also those that are not `pub`, and of your type only what is `pub`, when that type is in a package too. A dynamic library's interface has its templates whole. A function that the library itself makes of one (`pub type`) is in the library; one that your program makes is in your program, so it can't use what is private in the library.

A task, a process and a trap handler can't be templates.

## 3.19 Generic types

A **generic type** is a type with one or more type parameters, in brackets before `type`. Its methods have the same brackets before their result, and its static functions too:

```c
[T] type List {
    ref T items[];
    u32 count;
}

static [T] List List.of(u32 size) {
    List made = List.create();
    made.items = T.createArray(size);
    return made;
}

[T] void List.add(T value) {
    if (this.count == this.items.len) this.items.resize(this.count * 2);
    this.items[this.count] = value;
    this.count++;
}

[T] T List.get(u32 i) { return this.items[i]; }

[T] s32 List.find(T value) {
    for (u32 i : 0..this.count) {
        if (this.items[i].equals(value)) return i;
    }
    return -1;
}

[T] T List.sum() {
    T total = 0;
    for (u32 i : 0..this.count) total += this.items[i];
    return total;
}

type Numbers = [T = u32] List;

void main() {
    Numbers primes = Numbers.of(4);
    primes.add(2);
    primes.add(3);
    u32 total = primes.sum();       // 5
    s32 at = primes.find(3);        // 1
}
```

It can't be used itself, only the types made from it: a `type` line gives a name, and a type for each type parameter. `Numbers` is then an ordinary type, with its fields, its methods and its static functions, and costs what the same type written by hand costs. In the code of a generic type, its name (`List`) means the type being made.

What a type parameter can be, and how to write code that is right for every type, is as for a template (see [3.18](#318-templates)). Several type parameters are given in any order, by name:

```c
[K, V] type Entry {
    K key;
    V value;
}
type PortName = [V = u8, K = u16] Entry;
```

**Only what is used is made.** A method of a made type is checked, and is in the program, when something uses it. So `List` can have `sum()`, which is right for numbers only: a list of strings has every other method, and it is an error only to call `sum()` on it. The message says for which type:

```
list.act:27:44: '+=' cannot be used on the string (in 'Names', generic type 'List' with T = string, at list.act:31:5)
```

A method that nothing uses is only checked for its syntax.

**More methods.** A made type can have methods of its own, as any type can: `u32 Numbers.last() { return this.get(this.count - 1); }`. They are for that type alone.

**Packages:** a `pub` generic type can be used in another package: `type Ports = [T = u16] geo.List;`. Its fields and methods still belong to its own package, so your package sees only those that are `pub`, and the generic type's own code sees everything of its package. The methods are written in the generic type's package; those that you add to your type, in yours. A dynamic library's interface has its generic types whole, and a program has its own copy of the methods it uses; those can't call what is private in the library.

**Limits:** a generic type can't be made from another one that isn't made yet (`[T] type Set { List items; }`); a `type` line for the inner one comes first. A type parameter can't be an array or a number. Generic types have no tasks or processes.

## 3.20 Loops over arrays and other containers

`for (T x : container)` runs its body once for each item, in order, with `x` as the item. With two variables, `for (K k, T x : container)`, the first is the item's index, or its key:

```c
type Point {
    s32 x;
    s32 y;
}

void main() {
    u32 list[4] = {1, 2, 3, 4};
    u32 total = 0;
    for (u32 v : list) total += v;              // 10
    for (u32 v : list[1..3]) total += v;        // a slice: 2 and 3
    for (u32 i, u32 v : list) list[i] = v * 2;

    Point corners[4];
    for (Point p : corners) p.x = 5;            // changes the array's points

    string names[2][8] = {"Ann", "Bo"};
    for (string name : names) total += name.len;

    string text[8] = "hello";
    for (u8 c : text) total += c;               // each character
}
```

**What can be walked:**

| Container | `x` | `k`, if there |
|---|---|---|
| An array: fixed, open or on the heap | the element | its index, any integer type |
| A slice, `a[2..5]` | the element | its place in the slice, from 0 |
| A row of an array with more dimensions, `m[2]` | the element | its index |
| A string | each character, a `u8`, up to the end of the text | its index |
| A type with the methods below | what `iterValue()` gives | what `iterKey()` gives |

The container is a variable, a field or an element of an array. The result of a call is given a name first.

**The loop variables** are as a function's parameters: a number is a copy, and a value of a user-defined type is a reference to the item, so `p.x = 5` changes the one in the container. They can't be given another value. A number in an array is changed through its index, as above.

**Empty items.** An array of references can have empty elements. When the loop's body tests `x.exists()`, `x` may be empty, and the compiler checks its use as for any reference. When the body doesn't, the program stops at an item that is empty, as at any null reference (not with `-fno-reference-check`).

**During the loop** the container can't be destroyed, resized, emptied or given another value by its name; that is an error. An array's length is read once, before the first item. A type's methods may be called, `list.add(x)` too: whether the loop sees the new item is up to the type.

`break`, `continue` and `defer` work as in any loop.

**A type that can be walked** has three methods, and a fourth for loops with two variables. The loop keeps a *place*, which means something only to the type:

| Method | Gives |
|---|---|
| `(P, bool) T.iterBegin()` | the first place, and whether there is an item there |
| `(P, bool) T.iterNext(P at)` | the place after `at`, and whether there is an item there |
| `V T.iterValue(P at)` | the item at `at` |
| `K T.iterKey(P at)` | its key; needed only for `for (K k, V v : ...)` |

The place can be a number, as in a list:

```c
[T] type List {
    ref T items[];
    u32 count;
}

[T] (u32, bool) List.iterBegin() { return (0, this.count > 0); }
[T] (u32, bool) List.iterNext(u32 at) { return (at + 1, at + 1 < this.count); }
[T] T List.iterValue(u32 at) { return this.items[at]; }
[T] u32 List.iterKey(u32 at) { return at; }

type Numbers = [T = u32] List;

void main() {
    Numbers primes;
    primes.items = u32.createArray(4);
    primes.items[0] = 2;
    primes.items[1] = 3;
    primes.count = 2;
    u32 total = 0;
    for (u32 p : primes) total += p;            // 5
}
```

or a reference, as in a chain of nodes:

```c
type Node {
    u32 value;
    ref Node next;
}
type Chain {
    ref Node head;
}

(Node, bool) Chain.iterBegin() { return (this.head, this.head.exists()); }
(Node, bool) Chain.iterNext(Node at) { return (at.next, at.next.exists()); }
u32 Chain.iterValue(Node at) { return at.value; }
```

The loop asks for the next place after each pass, so there is no iterator to make or to destroy, and nothing on the heap. In a package, the methods must be `pub` for other packages to walk the type.

In a task, a loop over a container can't pause, because its place doesn't survive a pause; keep the place in the task's state and use `while`.

## 3.21 Interfaces

An **interface** says what a value can do, and not what type it has. Code that takes an interface works with values of every type that fits it:

```c
interface Shape {
    u32 area();
    void grow(u32 by);
}

type Square { u32 side; }
u32 Square.area() { return this.side * this.side; }
void Square.grow(u32 by) { this.side += by; }

type Box { u32 wide; u32 high; }
u32 Box.area() { return this.wide * this.high; }
void Box.grow(u32 by) { this.wide += by; this.high += by; }

u32 total(ref Shape shapes[]) {
    u32 sum = 0;
    for (Shape s : shapes) sum += s.area();
    return sum;
}

void main() {
    ref Shape all[2];
    all[0] = Square.create(side: 3);
    all[1] = Box.create(wide: 2, high: 5);
    all[1].grow(1);
    u32 sum = total(all);           // 9 + 18
}
```

**What fits.** A type doesn't say that it fits an interface: it fits when it has all of the interface's methods and fields, and that is checked where a value of it is given to the interface. The parameters and the result of each method must be exactly those of the interface, and a field must have the same type. What is missing is in the message:

```
draw.act:21:11: 'Box' doesn't fit the interface 'Shape': it doesn't have the method 'void grow(u32)' (its 'grow' is 'void grow(u16)')
```

The methods and fields of an embedded type count too. Only user-defined types fit an interface: numbers, enums, strings, arrays and an `Err` don't.

**In the braces of an interface** are methods without a body, which each type has for itself, and fields. A field is read and changed as any field, `s.id = 5`. There is no `pub`, `static` or `inline` in it: whoever can use the interface can use everything in it. The name `interface` has a meaning only at the start of a declaration.

**A value of an interface is always a reference**, so a field, an array or a variable that starts empty is written with `ref`:

| Written | What it is |
|---|---|
| `void draw(Shape s)` | a parameter |
| `Shape make(u32 n)` | a result |
| `Shape s = Square.create(side: 2);` | a variable with a value |
| `ref Shape s;` | a variable that starts empty |
| `ref Shape next;`, `ref Shape parts[4];`, `ref Shape many[];` | fields |
| `ref Shape list[8];`, `ref Shape list[] = Shape.createArray(n);` | arrays |
| `u32 total(ref Shape shapes[])` | an array parameter |
| `type Shapes = [T = Shape] List;` | the type of a generic type's items |

Everything else is as for a reference to any type (see [3.10](#310-heap-allocation-and-ownership)): it moves when it is given to another variable or field, `s.exists()` tests it, `s.destroy()` frees it, and the type's own `destroy` runs then. A value stored in place can be given to a parameter, and not to a variable, a field or a result, which would keep a reference to it. A reference that a method of an interface returns may be empty, since the compiler doesn't know which method runs: test it with `exists()` first.

**An interface made of others** has all that is in them, and what it adds:

```c
interface Reader { (u32, bool) read(); }
interface Writer { void write(u32 value); }
interface File {
    Reader;
    Writer;
    void close();
}

void copy(Reader from, Writer to) {
    while (true) {
        (u32 value, bool more) = from.read();
        if (!more) break;
        to.write(value);
    }
}

void append(File from, File to) {
    copy(from, to);                 // a File is a Reader, and a Writer
    from.close();
}
```

A value of an interface can be given to any interface that it is made of, and to one with the same methods and fields, in the same order. It can't be given to another one that its type happens to fit.

**Methods of an interface with a body** are written after it, as a type's are. They work for every type that fits, and call what is in the braces:

```c
interface Shape { u32 area(); }

bool Shape.isLarge() { return this.area() > 100; }
u32 Shape.both(Shape other) { return this.area() + other.area(); }

void show(Shape s) {
    if (s.isLarge()) { }
}
```

Such a method is one function, the same for every type: a type can't have another one in its place. It is called on a value of the interface (a parameter, a variable, a result), and not on one of a type that fits: give a `Square` to something that takes a `Shape` first. An interface that is made of others has their methods with a body too. In a package, they are declared in the interface's own package, and are `pub` for others to use. `destroy` can't be one: `s.destroy()` runs the one of the value's type.

**Versions of a function:** when one version takes `Square` and another takes `Shape`, a `Square` goes to the first.

**Which type it has:** `x.kind == Square`, `x.as(Square)` and a `switch` on `x.kind` (see [3.22](#322-the-type-switch)). So a field of an interface can't be named `kind`.

**Loops:** an interface that has `iterBegin`, `iterNext` and `iterValue` can be walked (see [3.20](#320-loops-over-arrays-and-other-containers)).

**Packages:** `pub interface` can be used by other packages. When code outside a type's package gives a value to an interface, the methods and fields it needs must be `pub`; inside the package they needn't be, so a package can hand out a value of a type that is private. A dynamic library can take and return values of its `pub` interfaces. It can't export a method of an interface with a body.

**What it costs.** A value of an interface is two words: the reference, and the address of a table with the type's methods. A call reads the method's address from the table and calls it, so it can't be put inline. There is one table for each type and interface that are used together. A type pays nothing for fitting an interface: its values have no extra word, and its own calls are as before.

**Limits:** an interface has no type parameters, no constants and no static functions, and `sizeof`, `create` and `copyFrom` can't be used on it. `Shape.area` can't be a function value, since it is another function for each type: a small function that calls it can, `fn(Shape s) -> u32 { return s.area(); }`. A C function, a routine in assembly and a channel take no interfaces. An array of `Square` can't be given where an array of `Shape` is expected.

## 3.22 The type switch

Code that has a value of an interface can ask which type it has. `x.kind` is that type, and a `switch` on it has a case for each type that the code knows:

```c
interface Expr {
    u32 line;
}
type Literal { u32 line; u32 value; }
type Binary  { u32 line; u8 op; ref Expr left; ref Expr right; }
type Name    { u32 line; u32 id; }

u32 depth(Expr e) {
    switch (e.kind) {
        case Literal:
            return 1;
        case Binary b:
            u32 left = depth(b.left);
            u32 right = depth(b.right);
            if (left > right) return left + 1;
            return right + 1;
        default:
            return 0;
    }
}

bool isZero(Expr e) {
    return e.kind == Literal && e.as(Literal).value == 0;
}
```

| Written | Meaning |
|---|---|
| `switch (x.kind) { case T: ... default: ... }` | the case of the value's type runs |
| `case T name:` | the same, and `name` is the value, as a `T` |
| `x.kind == T`, `!=` | whether the value's type is `T` |
| `x.as(T)` | the value, as a `T`; `TRAP 15` when it has another type |

`x.kind` is used in these ways only. A `T` is a type that fits the interface, or the name of an alias for one; an interface can't be a case. `default` is required, since any type can fit an interface. As in any `switch`, a case ends by itself, `continue` goes on in the next one, and labels that stand together, `case Literal: case Name:`, share their statements ([3.6](#36-statements)).

**The name in a case** is for that case only, and only borrows the value: its fields can be read and changed, its methods called, and it can be given to functions. It can't be destroyed, kept in a variable or a field, or returned. In that case, `x` can't be destroyed, moved or given another value by its name; it can be returned. A case with a name has one type, and its own statements. With a name, `x` is a variable, a field or an element of an array. A `continue` can't go into a case with a name.

**`x.as(T)`** is for one use of the value, `x.as(Literal).value`, and for taking it out of the interface: `Literal n = x.as(Literal);` moves the value from `x` to `n`, as giving a reference to a variable always does. `n` can then be kept, returned or destroyed.

```c
Expr rightOf(Expr e) {
    if (e.kind != Binary) return e;
    Binary b = e.as(Binary);            // e has no value now
    Expr right = b.right;
    b.destroy();
    return right;
}
```

An empty reference has no kind: the compiler asks for a test with `exists()` first where it follows the reference, and elsewhere the program stops, as at any use of an empty reference.

**The kind of an `Err`** is switched on in the same way:

```c
error Missing { u32 id; }
error Late;

u32 code(Err e) {
    switch (e.kind) {
        case Missing m: return 100 + m.id;
        case Late:      return 1;
        default:        return 0;       // no error, or one of another kind
    }
}
```

- A case is for exactly that kind. For a kind and all that embed it, use `e.is(...)` ([3.17](#317-errors)).
- The name is a copy of the error's fields, so it can be used freely; the fields don't change, as in any error.
- No error goes to `default`.

**What it costs.** For an interface, `x.kind` is one number, read from the type's table; the number is made from the type's full name, so a type is the same in a program and in the dynamic libraries it uses. For an `Err`, each case is one call.
