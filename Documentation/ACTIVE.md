# Active Step: AT 10.2, AST and parser in `lib/tools/action`

Phase 10 of the Road to Action Tools (sections 7.5 and 9).
The other steps are in ROADMAP.md.

## Goal
Port the Action compiler's AST (`ast.act`) and recursive-descent parser (`parser.act`) into `lib/tools/action`, using interfaces and the type switch (AT-716), tested on both `llvm` and `particle`.

## Constraints
- Agree on real design questions before big changes (next free: AT-794; ParticleMan: PM-767, PM-713 open).
- Pure ASCII, CamelCase, no `cd` in hand-back commands.
- Don't edit `road_to_ghz.md`; leave `Documentation/Notes/` alone; ThinServer: proposals only.

## Tasks
- [ ] Write `lib/tools/action/ast.act` (Loc, Node/Decl/Stmt/Expr interfaces, core AST node types)
- [ ] Write `lib/tools/action/parser.act` (programs, imports, enums, types, interfaces, errors, functions, statements, expressions)
- [ ] Write `lib/tools/action/parser_test.act` and test on both `llvm` and `particle`

## Current State / Blockers
- AT 10.1 (`errors.act`, `lexer.act`) is done and passing on both `llvm` and `particle` (4/4 tests).
- Blockers: none.
