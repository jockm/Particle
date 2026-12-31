# Road to `action.json` Builds

Today `action.json` only names a module, its dependencies (`requires`), and an
optional `"target"`. Every other build flag must be passed on the command line
or wrapped in a `Makefile` target or shell script.

This road expands `action.json` into a declarative project build file with four
concepts:

1. **Default build settings (`build`)**: standard flags used by a plain
   `action build`.
2. **Named configurations (`configs`)**: inherit from `build` and add or
   override flags (for example `debug`, `release`, `particleman`, or an LLVM
   target).
3. **Tasks (`tasks`)**: named shell commands or scripts for work not built into
   `action build` (for example `clean`).
4. **Pseudo-targets (`targets`)**: named sequences of configurations, tasks,
   and/or other pseudo-targets (for example `rebuild` or `all`).

This is part of the ParticleMan line of work (`Documentation/working_rules.md`),
aligned with Phase 9 of [road_to_action_tools.md](../road_to_action_tools.md)
(`pbuild` and `action build` sharing one `build` package). Its questions use
`AT-` numbers (AT-777 to AT-779 recorded below).

**Status:** Design draft. No code yet.

---

## 1. Current State Today

In `apps/tools/action/lib/src/modules.dart` and `commands.dart`:

- `action.json` is parsed for:
  - `"action.module.name"`: the module path.
  - `"action.target"`: `"particle"` or `"llvm"` (a list of both or omitted
    defaults to `"particle"`).
  - `"action.requires"`: module dependencies (`version`, `commit`, `git`,
    `path`).
- `action build [options] [files or folder]` and `action run [options] [files or folder] [-- args]`
  accept all flags on the command line for both `--target particle` and
  `--target llvm`.
- `action_llvm` emits machine-independent `.ll` IR with no target triple, and
  `commands.dart` links it with the host `clang` (`-Wno-override-module`).

---

## 2. Proposed `action.json` Format

All new keys live inside the existing `"action"` object and are optional.
Existing `action.json` files continue to work unchanged.

```json
{
  "action": {
    "module": { "name": "github.com/you/app" },
    "target": "particle",
    "requires": {},
    "build": {
      "files": ["."],
      "output": "build/app.bin",
      "type": "program",
      "defines": ["BOARD=1"],
      "includes": ["include"],
      "boundsCheck": true,
      "referenceCheck": true
    },
    "configs": {
      "debug": {
        "debug": true,
        "optimize": "O0"
      },
      "release": {
        "optimize": "O2",
        "boundsCheck": false,
        "defines": ["NDEBUG=1"]
      },
      "host": {
        "target": "llvm",
        "output": "build/llvm/app",
        "optimize": "O2",
        "link": ["m"]
      }
    },
    "tasks": {
      "clean": "rm -rf build"
    },
    "targets": {
      "rebuild": ["clean", "release"],
      "all": ["release", "host"]
    }
  }
}
```

### 2.1 `build` (default configuration)

Holds the standard flags for `action build`. When `action build` runs with no
name, it uses `build` (with command-line flags overriding it).

Supported fields mirror the existing `action build` flags:

| Field | JSON type | Equivalent flag | Scope |
|---|---|---|---|
| `files` | `string[]` | positional files/folders | both |
| `target` | `"particle" \| "llvm"` | `--target` | both |
| `output` | `string` | `-o, --output` | both |
| `includes` | `string[]` | `-I, --include` | both |
| `defines` | `string[]` | `-D, --define` | both |
| `optimize` | `"O0" \| "O1" \| "O2" \| "O3" \| "Os"` | `-O0..-O3, -Os` | both (`O0` on Particle today) |
| `boundsCheck` | `bool` | `-f[no-]bounds-check` | both |
| `referenceCheck` | `bool` | `-f[no-]reference-check` | both |
| `verbose` | `bool` | `-v, --verbose` | both |
| `format` | `"bin" \| "hex"` | `--format` | Particle |
| `type` | `string` | `--type` | Particle |
| `stackTop` | `string \| int` | `--stack-top` | Particle |
| `process` | `string` | `--process` | Particle |
| `float` | `"soft" \| "hard"` | `--float` | Particle |
| `symbols` | `string` | `--symbols` | Particle |
| `debug` | `bool` | `--debug` | both |
| `debugInfo` | `bool` | `-g / -g0` | LLVM |
| `emitLlvm` | `bool` | `--emit-llvm` | LLVM |
| `link` | `string[]` | `-l` | LLVM |
| `linkDirs` | `string[]` | `-L` | LLVM |
| `objects` | `string[]` | extra `.c`/`.o`/`.a`/lib inputs | LLVM |

Relative paths (`files`, `output`, `includes`, `linkDirs`, `objects`,
`symbols`) are resolved relative to the directory containing `action.json`.

### 2.2 `configs` (named configurations)

A map from configuration name to an object with the same fields as `build`.
Each configuration inherits from `build` and adds or overrides fields:

- **Scalar fields** (`target`, `output`, `optimize`, `boundsCheck`,
  `referenceCheck`, `type`, `format`, `stackTop`, `process`, `float`,
  `symbols`, `debug`, `debugInfo`, `emitLlvm`, `verbose`): the config value
  replaces the default.
- **Additive list fields** (`defines`, `includes`, `link`, `linkDirs`,
  `objects`): the config entries are appended after `build`'s entries.
- **`files`**: if set in a config, replaces `build.files`.

An optional `"extends": "<other-config>"` field can be added if needed for
config hierarchies, with cycle detection.

### 2.3 `tasks` (named shell commands)

Per **AT-778 (Option A)**, a task maps a name to a shell command string:

```json
"tasks": {
  "clean": "rm -rf build",
  "info": "echo Building with Action"
}
```

Tasks run with the working directory set to the directory containing
`action.json`:

- On POSIX (macOS, Linux): executed via `/bin/sh -c <command>`.
- On ParticleMan: executed via ParticleMan's shell.

A non-zero exit status stops execution and is returned as the exit status of
`action build`.

### 2.4 `targets` (pseudo-targets)

A map from pseudo-target name to an ordered array of names. Each entry may be a
configuration name, a task name, or another pseudo-target name:

```json
"targets": {
  "rebuild": ["clean", "release"],
  "all": ["release", "host"]
}
```

Entries run in order. Execution stops on the first non-zero exit status.
Before running, the loader checks that every referenced name exists and that
there are no cycles among pseudo-targets.

### 2.5 Name Uniqueness

Within one `action.json`, a name may not appear in more than one of `configs`,
`tasks`, and `targets`. Duplicate names are reported as a configuration error.

---

## 3. Command-Line Interface & Precedence (AT-777)

All existing options and subcommands remain unchanged (`action file.act`,
`action build [options] [files or folder]`, `action run`, `action test`,
`--fetch`, `--vendor`, `--verify`, `pbuild`, `llbuild`).

When `action build {name} [options]` is invoked:

1. Find the nearest `action.json` from the current directory upward (as today).
2. If `{name}` has no path separator and no source extension (`.act`, `.asm`,
   `.c`, `.o`, `.a`, `.so`, `.dylib`, `.lib`, `.obj`), check whether it matches
   a key in `configs`, `tasks`, or `targets`.
   - If it matches a **config**: build using `build` merged with that config
     and overridden by CLI options.
   - If it matches a **task**: run the task's shell command.
   - If it matches a **target**: execute its entries in order (passing any CLI
     override options to config entries).
3. Otherwise, treat `{name}` as a file or folder path (existing behavior).
4. To force a folder whose name happens to match a config/task/target, pass
   `./{name}`.

**Precedence order (highest to lowest):**

1. Command-line flags
2. Selected entry in `configs`
3. Default `build` object
4. Legacy `"action.target"` field
5. Built-in defaults

For `action run {name} [options] [-- args]`: if `{name}` is a config, build
and run it with that config (CLI options override); running a task or
pseudo-target with `action run` is an error unless decided otherwise.

---

## 4. Cross-Compilation Notes (`action_llvm`)

Today `action_llvm` generates machine-independent `.ll` IR without a target
triple and invokes the host `clang`. Supporting cross-compilation configs in
the future requires:

- Optional fields in `build` / `configs` for LLVM targets:
  - `triple` (passed to `clang` as `-target <triple>`).
  - `sysroot` (passed to `clang` as `--sysroot=<path>`).
  - `os` override so `COMPILER_OS_*` defines match the target OS rather than
    the host OS.
- Keeping host compilation as the default when those fields are absent.

This is a separate follow-up step once the core `action.json` build format is
in place.

---

## 5. Validation & Error Reporting

Errors are reported cleanly with `action: error: <path-to-action.json>: ...`
(exit status 1 for bad config files, exit status 2 for CLI usage errors):

- Unknown fields in `build` or `configs`.
- Wrong JSON type for any field.
- Target-specific options set for the wrong target (for example `--format` in
  an `llvm` config or `-l` in a `particle` config).
- Duplicate name across `configs`, `tasks`, and `targets`.
- Unknown reference or cycle in `targets` (and in `extends`, if added).

---

## 6. Implementation Plan

### Phase 1: Schema, Loader, and Merging (Dart `action`)
- Add a focused module (e.g. `apps/tools/action/lib/src/project_config.dart`)
  that reads `build`, `configs`, `tasks`, and `targets` from `action.json`.
- Validate types, unknown keys, target-specific options, name collisions, and
  pseudo-target cycles.
- Implement merge logic (`built-in -> build -> config -> CLI`).
- Keep `modules.dart` unchanged for dependency resolution.

### Phase 2: Command Dispatch (Dart `action`)
- Update `_Build` in `apps/tools/action/lib/src/commands.dart` to resolve
  `{name}` against `configs`, `tasks`, and `targets` (AT-777).
- Add the shell task runner using `/bin/sh -c` on POSIX (AT-778).
- Pass CLI overrides through to config builds and pseudo-targets.
- Update `action help build` to mention `action.json` configs, tasks, and
  targets.

### Phase 3: Tests and Documentation
- Unit tests for config parsing, validation errors, path resolution, list
  merging, override precedence, and cycle detection.
- Integration tests covering `build` defaults, `debug`/`release` configs, CLI
  overrides, a `clean` task, and a multi-step pseudo-target.
- Update `Documentation/action-language-guide.md` (2.1 and 2.12) and
  `Documentation/SPEC.md` (7.1).

### Phase 4: Port to the Shared Action `build` Package
- In Phase 9 of [road_to_action_tools.md](../road_to_action_tools.md), carry
  the same schema and semantics into the Action `build` package using
  `lib/std/json` and `os.run` (with ParticleMan's shell for tasks).
- Ensure `action build` and `pbuild` read the exact same `action.json` format.

### Phase 5 (Later): LLVM Cross-Compilation
- Add `triple`, `sysroot`, and `os` override support for `action_llvm` /
  `clang` builds.

---

## 7. Decisions

| # | Decision |
|---|---|
| AT-777 | Existing parameters remain. `action build {name}` runs `{name}` if it matches a config, task, or pseudo-target in `action.json`; CLI parameters override the JSON file. |
| AT-778 | Tasks are shell command strings (Option A), run via `/bin/sh -c` on POSIX and the shell on ParticleMan. |
| AT-779 | Capture this design and implementation plan in `Documentation/Roadmaps/road_to_build.md`. |

---

## 8. Working Rules & Compatibility

- Existing `action.json` files without the new keys keep working unchanged.
- Existing CLI usage (`action file.act`, `--fetch`, `--vendor`, `--verify`,
  `pbuild`, `llbuild`) keeps working unchanged.
- No changes to `apps/bench` assembly output.
- No hardware changes.
- Pure ASCII in all code, configs, and documentation.
