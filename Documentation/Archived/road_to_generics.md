# Road to Generics: Type Interfaces and Alias-Gated Simple Templates in Action

**Document Identifier:** ACT-PROP-GENERICS

**Status:** Built, and archived (PM-766), 29 December 2026: phase 3 of the [Road to Action Tools](../road_to_action_tools.md#9-plan-of-action). The language guide says how it works now. Two things were added to it there: generic types, such as `Map` and `List` ([4.4](../road_to_action_tools.md#44-generics), AT-715), and a `switch` on the type behind an interface ([4.7](../road_to_action_tools.md#47-what-else-the-port-needs), AT-716).

**Target Language:** Action (`action` for Particle RISC & `action_llvm` for LLVM IR)

**Author:** Particle & Parcore

**Built:** template functions (section 4), tested on the Mac 29 December 2026; the guide's [3.18](../action-language-guide.md#318-templates). Generic types ([4.4](../road_to_action_tools.md#44-generics) of the Road to Action Tools), tested on the Mac 29 December 2026; the guide's [3.19](../action-language-guide.md#319-generic-types). Interfaces (section 3), tested on the Mac 29 December 2026; the guide's [3.21](../action-language-guide.md#321-interfaces). The type switch, tested on the Mac 29 December 2026; the guide's [3.22](../action-language-guide.md#322-the-type-switch). Where a detail differs from the first text, it is corrected below: `pub`, `static` and `inline` come before the brackets (AT-747); `T` is never an array (AT-748); nothing in an interface is written `pub` (AT-760), and an interface can be made of others (AT-759).

## 1. Executive Summary & Design Philosophy

Action is a small, systems-oriented programming language built for direct hardware control, predictable memory layouts, implicit pass-by-reference for user-defined types, and zero-overhead execution on both bare-metal Particle cores and LLVM host targets.

Traditional generics and C++-style templates introduce significant complexity: angle-bracket parsing ambiguities, deep type-inference solvers, unconstrained monomorphization bloat, and obscured machine-level ABIs. At the same time, writing systems code without *any* polymorphism forces repetitive boilerplate for common algorithms (such as `min`/`max` helpers or routines operating across multiple driver/device types).

This proposal introduces a **two-pillar systems alternative** to full generics that preserves Action's minimalist philosophy:

1. **Type-Only Interfaces (`interface`)**: Structural/contractual interfaces over user-defined `type`s (requiring specific methods and fields) without introducing boxing or primitive wrapper hierarchies.

2. **Alias-Gated Simple Templates (`[T]` + Explicit Materialization)**: Lightweight, monomorphized function templates declared with `[T]` brackets that **cannot be called directly**, and must instead be explicitly instantiated and named via a `type` alias or type-bound binding (`Port.lookup = ...` / `static Port.lookup = ...`).

3. **No Primitive Numeric Interfaces**: Intrinsic scalar types (`u8`–`s64`, `f32`/`f64`, `bool`) do *not* use `INumber` / `ISignedNumber` / `IUnsignedNumber` interfaces. Instead, they rely on Action's existing **widening rules**, **function overloading**, and **alias-gated `[T]` templates** where exact width and signedness preservation are required.

## 2. Why No Primitive Numeric Interfaces?

A central conclusion of this design is that **primitive numeric interfaces (`INumber`, `ISignedNumber`, `IUnsignedNumber`, `IFloat`) are unnecessary and counterproductive** in a systems language like Action:

### 2.1 The ABI & Return-Type Erasure Problem

* In Action, user-defined types are passed automatically by **reference** (32-bit address on Particle, 64-bit on LLVM), whereas scalars are passed by **value**.

* If a function took or returned `ISignedNumber`, the compiler would have to normalize values to a single common width (e.g., `s32` on Particle or `s64` on LLVM).

* Returning `ISignedNumber` from a helper like `min(a, b)` or `clamp(x, lo, hi)` would either lose the caller's exact width (`s8` $\rightarrow$ `s32`) or require hidden narrowing/boxing conversions at call sites.

* Furthermore, Action determines whether `/`, `%`, `>>`, and relational operators (`<`, `<=`, `>`, `>=`) are **signed or unsigned** directly from operand types. Erasing concrete numeric types behind a generic numeric interface obscures signedness semantics.

### 2.2 How Action Solves Primitives Cleanly Instead

1. **Widening at Call Sites**: Narrower integer or floating-point values can widen cleanly when passed to wider parameters (e.g., `s8` $\rightarrow$ `s32`, `f32` $\rightarrow$ `f64`), matching Action's register-width evaluation model.

2. **Function Overloading**: Action already supports overloading functions and static methods by parameter types (as seen in `lib/integer.act` with `Integer.min` and `Integer.max`).

3. **Alias-Gated `[T]` Templates**: When a single generic algorithm must preserve exact input/output width and signedness (e.g., `u8` in $\rightarrow$ `u8` out, `s16` in $\rightarrow$ `s16` out), an explicit `[T]` template materializes the exact monomorphized function with zero runtime overhead.

## 3. Pillar 1: Type-Only Interfaces (`interface`)

Interfaces apply exclusively to **user-defined `type`s**. They define a compile-time contract of required methods and fields that any conforming `type` must provide.

### 3.1 Syntax

```c
type Point {
    pub u32 foo;
    u32 x;
    u32 y;
}

void Point.move(u32 dx, u32 dy) {
    this.x += dx;
    this.y += dy;
}

u32 Point.getX() {
    return this.x;
}

u32 Point.getY() {
    return this.y;
}

interface IPoint {
    u32 foo;
    u32 getX();
    u32 getY();
}
```

### 3.2 Conformance Rules

* **Structural**: A type doesn't say that it fits an interface. Any type that has the methods and fields fits, and that is checked where a value of it is given to the interface (AT-758).

* **Interfaces Made of Others**: An interface named inside another one, `interface File { Reader; Writer; void close(); }`, gives it all its methods and fields. A `File` can be given to a `Reader`: its table has the addresses of its parts' tables (AT-759).

* **Method Signatures**: Every method listed in `interface IPoint` must exist on the conforming `type` with matching parameter types and return type (excluding the implicit `this` receiver). Note that interface method signatures omit a concrete type prefix (`u32 getX();`, not `u32 Point.getX();`) so any type (`Point`, `Vec2`, `Cursor`) can conform.

* **Field Requirements**: Any field declared in the interface (e.g., `u32 foo;`) must exist on the conforming `type` with the exact same type and accessible visibility (`pub` when the value is given to the interface in another package).

* **Promoted Members**: Fields and methods promoted via Action's **type embedding** (`OtherType;` inside a `type` body) count toward satisfying an interface.

* **Package Visibility**: `pub` is never written inside an interface: whoever can use it can use all of it, and `pub interface` says whether other packages can (AT-760). Across package boundaries, only `pub` fields and `pub` methods of a `type` satisfy an interface. Private members cannot fulfill a public interface outside their defining package.

* **No Implicit Boxing of Primitives**: Scalar types (`u32`, `s16`, `f32`, `bool`, `string`) cannot satisfy a user-defined `interface`.

### 3.3 Usage & Representation

An interface parameter or variable accepts a reference to any conforming user-defined type:

```c
u32 manhattanFromOrigin(IPoint p) {
    return p.getX() + p.getY() + p.foo;
}

void main() {
    Point pt = {foo: 1, x: 3, y: 4};
    u32 d = manhattanFromOrigin(pt);
}
```

#### ABI & Lowering Strategy

Because user-defined types in Action do **not** embed hidden vtable headers in their memory layout (preserving exact `sizeof(T)` and hardware/MMIO overlay compatibility):

* **Fat Reference Representation (2 Slots)**: At runtime, an interface value consists of two machine words:

  1. `instance_addr`: Address of the underlying `type` instance (matching Action's automatic pass-by-reference convention).

  2. `witness_addr`: Address of a compiler-generated static **witness/dispatch table** for `(ConcreteType, Interface)` containing:

     * A number that says which type it is (for the type switch), the type's own `destroy` if it has one, and the tables of the interfaces it is made of.

     * Byte offsets for each required interface field (allowing direct `LOAD`/`STORE` at `instance_addr + field_offset`).

     * Function pointers for each required interface method (invoked with `instance_addr` passed in `R1` as `this`).

* **Calling Convention**: Passing an `IPoint` parameter occupies **two argument slots** (analogous to open arrays `T a[]` taking `(data_addr, length)` in `R1`–`R2`).

* **Ownership & Null Safety**: Interface references obey the exact same ownership, borrowing, `.exists()`, `.unset()`, and `.sameAs()` rules as `ref T` references. They are never `0` (null).

* **Restrictions**: An interface value cannot be sent across typed hardware channels (`@T`, `T@`), which only carry value-copied scalars/records without references.

## 4. Pillar 2: Alias-Gated Simple Templates (`[T]`)

To support zero-overhead generic algorithms (like `max`, `min`, `clamp`, or typed table lookups) without unconstrained template instantiation across the codebase, Action introduces **Simple Template Syntax with Strict Limits**.

### 4.1 Core Philosophy

1. **Simple Declaration**: Type parameters are declared in leading square brackets `[T]` or `[K, V]` directly before the function signature.

2. **Strict Instantiation Gate**: A template function **cannot be called directly**. Every concrete instantiation must be explicitly declared and given a concrete name using either:

   * A standalone `type` alias (`type maxUnsigned = ...`), or

   * A type-scoped binding (`Port.lookup = ...` or `static Port.lookup = ...`).

### 4.2 Template Declaration Syntax

```c
[T] T max(T left, T right) {
    if (left > right) {
        return left;
    }
    return right;
}

[K, V] V lookup(K key, V fallback) {
    // ...
    return fallback;
}
```

* Type parameters (`T`, `K`, `V`) are scoped strictly to that template function declaration.

* Template declarations produce **no machine code** on their own; they are stored in the compiler's AST/symbol table as uninstantiated templates.

### 4.3 Standalone Instantiation via `type` Alias

To make a template usable as a standalone function, it must be instantiated with **named `Param = ConcreteType` bindings** and a signature pattern that echoes the template's shape:

```c
type maxUnsigned = [T = u32] T max(T, T);
type maxSigned   = [T = s32] T max(T, T);
type maxByte     = [T = u8]  T max(T, T);

type lookupPort  = [K = u16, V = u32] V lookup(K, V);
```

#### How the Compiler Validates the Alias

1. **Named Binding Resolution**: The bracket list `[K = u16, V = u32]` binds each template type parameter by name to a concrete, in-scope type. Unknown parameter names, duplicate bindings, or missing parameters are compile-time errors.

2. **Signature Pattern Verification**: In `V lookup(K, V)`, `K` and `V` refer to the template's type parameter names (not types in the surrounding scope). The compiler verifies that the return type and parameter list structure match the target template `lookup`.

3. **Monomorphization & Type Checking**: The compiler clones the template AST, substitutes `K -> u16` and `V -> u32`, and runs full Action semantic and type checking on the instantiated body.

   * For example, `[T = Point] T max(T, T)` fails cleanly during semantic checking because `>` is not defined on user-defined types in Action.

4. **Resulting Symbol**: `maxUnsigned` becomes a standard, first-class concrete function (`fn(u32, u32) -> u32`) that can be called directly (`maxUnsigned(a, b)`) or assigned to a matching function-type variable.

### 4.4 Attaching Instantiated Templates to a `type` (Static & Instance)

Templates can also be instantiated and attached directly to a user-defined `type` using Action's qualified dot syntax (`Type.name = ...`), supporting both **non-static (instance methods)** and **`static` (type-level functions)**:

#### Static Type-Bound Instantiation

Prefixing the binding with `static` creates a static function on the target type with no `this` receiver. Because there is no instance receiver, every type parameter in the bracket list must be explicitly bound (`Param = ConcreteType`):

```c
type Port {
    u16 id;
    u32 default_val;
}

static Port.lookup = [K = u16, V = u32] V lookup(K, V);

void main() {
    u32 val = Port.lookup(80, 0);
}
```

#### Non-Static (Instance Method) Instantiation & Implicit `Self` Derivation

Omitting `static` binds the instantiated template as an **instance method** on the target type, receiving `this` (passed by reference in `R1`) as its first parameter.

Because the host type is already known from the left-hand side (`Port.getOrDefault = ...`), the receiver type parameter (`Self`) **does not need `= Port` repeated**—leaving `Self` bare in the bracket list automatically derives `Self = Port` from the target type:

```c
[Self, K, V] V getOrDefault(Self target, K key, V fallback) {
    // target is passed by reference (this)
    return fallback;
}

Port.getOrDefault = [Self, K = u16, V = u32] V getOrDefault(Self, K, V);

void main() {
    Port p = {id: 80, default_val: 42};
    u32 val = p.getOrDefault(1, p.default_val);
}
```

*(Note: If desired, `Self = ConcreteType` may still be written explicitly, e.g., when adapting a helper onto an embedded sub-type, while bare `Self` defaults to the enclosing host `TypeName`.)*

#### Rules for Type-Bound Template Instantiations

* **Implicit `Self` Derivation (Non-Static)**: In a non-static `TypeName.method = ...` binding, a bare type parameter `Self` (listed without `= ConcreteType`) automatically binds to `TypeName`, and the instantiated template's first parameter must resolve to `TypeName` (passed by reference as `this`).

* **Explicit Bindings Required for `static` and Standalone `type` Aliases**: In `static TypeName.fn = ...` and standalone `type Alias = ...` declarations, there is no implicit `this` receiver, so every type parameter in `[...]` must specify `= ConcreteType`.

* **No Member Collisions**: As with normal methods in Action, `TypeName.method` must not collide with an existing field or method name on `TypeName`.

* **Package Ownership**: Consistent with Action's method rules, `TypeName.method = ...` and `static TypeName.method = ...` must be declared in `TypeName`'s owning package, and `pub` controls visibility to importing packages.

## 5. Interaction with Existing Action Features

| Action Feature | Interaction & Rules |
| :--- | :--- |
| **Overloading** | Instantiated aliases (`maxUnsigned`, `maxSigned`) are concrete functions and may share an overloaded name if explicitly declared as versions, or remain distinct named aliases. Uninstantiated `[T]` templates cannot be called directly via overload resolution. |
| **Function Values & Lambdas** | Both concrete template instantiations (`maxUnsigned`) and type-bound method references (`Port.getOrDefault`) evaluate to standard Action function values (`fn(...) -> ...`). |
| **Ownership & `ref` Tracking** | When a template is instantiated with a user-defined type (`T = Node`), the monomorphized body undergoes full affine move/borrow checking just like any hand-written function. |
| **Inline Functions** | `[T]` templates may be marked `inline` (`inline [T] T max(T left, T right)`), expanding directly at call sites of the concrete alias with zero call overhead. |
| **Compile-Time Evaluation** | Instantiations over constant expressions or `sizeof(T)` inside `[T]` bodies evaluate per concrete specialization. |
| **Target Directives (`particle` / `llvm`)** | Instantiated templates compile identically across `action` (Particle assembly) and `action_llvm` (LLVM IR), including `u64` and `s64` on both, and `f32` and `f64` on LLVM. |

## 6. Compiler Implementation Roadmap

### Phase 1: Lexer & AST Additions (`action` & `action_llvm`)

1. **Keywords**: `interface` starts a declaration when a name and `{` follow it; elsewhere it is an ordinary name.

2. **AST Nodes**:

   * `InterfaceDeclNode(name, is_pub, fields, methods)`

   * `TemplateFuncDeclNode(type_params, ret_type, name, params, body, is_inline, is_pub)`

   * `TemplateAliasNode(target_type_opt, is_static, is_pub, alias_name, bindings, sig_ret, template_name, sig_params)`

3. **Parser Updates**:

   * Parse `interface Name { ... }` blocks (fields, method signatures without bodies, and other interfaces' names).

   * Parse leading `[IDENT, ...]` before function declarations as `TemplateFuncDeclNode`.

   * Parse `type Name = [K = T, ...] Ret fnName(Params);` and `[static] TypeName.name = [Self?, K = T, ...] Ret fnName(Params);` as `TemplateAliasNode` (allowing bare `Self` without `= Type` on non-static type-bound declarations).

### Phase 2: Semantic Analysis & Monomorphization Pass

1. **Template Instantiation Pass (Pre-Typecheck / Early Semantic)**:

   * Resolve each `TemplateAliasNode` against the symbol table of `TemplateFuncDeclNode`s.

   * For non-static `TypeName.method = ...` bindings, automatically resolve a bare `Self` binding to `TypeName` (and reject bare `Self` in `static` or standalone `type` aliases).

   * Validate named type bindings (`K = u16`) and signature pattern (`V lookup(K, V)`).

   * Deep-clone the template AST, substitute type parameters, and register a concrete `FuncDeclNode` (or `MethodDeclNode` / static function on `TypeName`).

   * Reject any direct call to an uninstantiated `TemplateFuncDeclNode` with a clear diagnostic (`cannot call template 'max' directly; instantiate it via a 'type' alias first`).

2. **Interface Conformance Checker**:

   * When a concrete `type` is passed to a parameter, assigned to a variable, or stored in a field of type `IMyInterface`, verify all required interface methods and fields exist with matching signatures/types.

   * Emit clear diagnostics naming the missing or mismatched member (`'Point' doesn't fit the interface 'IPoint': it doesn't have the method 'u32 getY()'`).

   * Generate a unique static witness table symbol `itab~ConcreteType~InterfaceName` for each conforming pair used in the program.

### Phase 3: Backend Code Generation (Particle & LLVM)

1. **Monomorphized Templates**: Emit through the standard concrete function/method pipeline (labels `_maxUnsigned`, `_Port.lookup`, etc.)—requiring zero special backend instructions.

2. **Interface Dispatch & Field Access**:

   * **Particle Backend**: Pass interface values as `(instance_addr, witness_addr)` across two argument slots (`R1`–`R4` / stack). Field reads/writes load the byte offset from the witness table and access `*(instance_addr + offset)`. Method calls load the function pointer from the witness table, place `instance_addr` in `R1`, and execute `JMP Rn, R14`.

   * **LLVM Backend**: Represent interface values as `{ ptr, ptr }` structs (`{ instance_ptr, witness_ptr }`), loading field byte offsets via GEP and invoking method pointers indirectly.

### Phase 4: LSP (`action_lsp`) & Verification Suite

1. **Editor Support**:

   * Hover over `interface` names to show required fields and methods.

   * Hover over `maxUnsigned` or `Port.lookup` to display the concrete instantiated signature.

   * Go-to-definition from a template alias jumps to the underlying `[T]` template declaration.

2. **Test Cases (`apps/act/`)**:

   * `test_interface.act`: Multiple types implementing `IPoint`, embedded types satisfying interfaces, field + method access through interfaces, and compile-time rejection of non-conforming types and primitives.

   * `test_template_alias.act`: `[T]` `max`/`min` over `u8`, `s32`, `u32`, multi-parameter `[K, V]` lookup, `static Type.fn = ...` and instance `Type.method = [Self, ...] ...` bindings, and compile-time rejection of direct `[T]` calls.

## 7. Summary of Grammar Extensions

```text
InterfaceDecl     := "pub"? "interface" IDENT "{" InterfaceMember* "}" ";"?
InterfaceMember   := "ref"? Type IDENT ("[" ConstExpr? "]")* ";"
                   | IDENT ";"
                   | Type IDENT "(" ParamTypeList? ")" ";"

TemplateFuncDecl  := "pub"? "inline"? "[" IdentList "]" ReturnType IDENT "(" ParamList? ")" Block

TemplateBinding   := IDENT ("=" Type)?
TemplateBindList  := TemplateBinding ("," TemplateBinding)*
SigPattern        := ReturnType IDENT "(" SigParamList? ")"

TemplateAliasDecl := "pub"? "type" IDENT "=" "[" TemplateBindList "]" SigPattern ";"
                   | "pub"? "static"? IDENT "." IDENT "=" "[" TemplateBindList "]" SigPattern ";"
```