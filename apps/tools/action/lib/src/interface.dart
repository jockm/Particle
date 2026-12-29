// ------------------------------------------------------------------------------
// Library interfaces (ParticleMan, PM-621)
// ------------------------------------------------------------------------------
//
// Building a library made of a package (--type library) also writes its
// interface, `<package>.interface.act` in its folder: the package's imports,
// its pub types, enums and constants and its templates as written, and a
// prototype (no body) for each pub function. A program that imports the library dynamic is built
// against the interface when it is there, so the library's source needn't be
// (Documentation/ParticleMan/modules.md, 7.5).

import 'dart:io';

import 'lexer.dart';

/// The ending of an interface file's name: `calc.interface.act`.
const interfaceSuffix = '.interface.act';

/// The interface of library [name], version [version], from its source
/// [files] (their declarations' text, cut out of each file).
String libraryInterface(String name, (int, int) version, List<String> files) {
  final imports = <String>[];
  final decls = <String>[];
  for (final path in files) {
    final text = File(path).readAsStringSync();
    final tokens = tokenize(text, fname: path);
    final lineStarts = <int>[0];
    for (var i = 0; i < text.length; i++) {
      if (text.codeUnitAt(i) == 10) lineStarts.add(i + 1);
    }
    int startOf(Token t) => t.type == 'EOF' ? text.length : lineStarts[t.lineno - 1] + t.col;
    int endOf(Token t) => startOf(t) + t.val.length;

    var i = 0;
    while (tokens[i].type != 'EOF') {
      // One top-level declaration: to a ';' outside brackets, or to the '}'
      // closing its first '{' outside brackets (a body, a type, an enum or an
      // initializer), and a ';' after it
      final start = i;
      var depth = 0;
      var assigns = false, parens = false;
      int? brace;
      var j = i;
      while (tokens[j].type != 'EOF') {
        final t = tokens[j];
        if (t.type == 'PUNCT' && (t.val == '(' || t.val == '[' || t.val == '{')) {
          if (t.val == '(' && depth == 0) parens = true;
          if (t.val == '{' && depth == 0) brace ??= j;
          depth++;
        } else if (t.type == 'PUNCT' && (t.val == ')' || t.val == ']' || t.val == '}')) {
          depth--;
          if (depth == 0 && t.val == '}' && j == _closing(tokens, brace)) {
            j++;
            if (tokens[j].val == ';') j++;
            break;
          }
        } else if (t.type == 'PUNCT' && t.val == ';' && depth == 0) {
          j++;
          break;
        } else if (t.type == 'OP' && t.val == '=' && depth == 0 && brace == null) {
          assigns = true;
        }
        j++;
      }
      i = j;
      final first = tokens[start];
      final whole = text.substring(startOf(first), endOf(tokens[j - 1]));
      if (first.val == 'import') {
        if (!imports.contains(whole)) imports.add(whole);
        continue;
      }
      // Templates, whole: a function is made of one where its alias is
      // (templates.dart), and an alias here may use one that isn't pub
      var head = start;
      while (const {'pub', 'static', 'inline'}.contains(tokens[head].val)) {
        head++;
      }
      if (tokens[head].val == '[') {
        decls.add(whole);
        continue;
      }
      if (first.val != 'pub') continue;
      if (tokens[head + 1].val == '.' && tokens[head + 3].val == '=' && tokens[head + 4].val == '[') {
        decls.add(whole);
        continue;
      }
      final kind = tokens[start + 1].val;
      if (kind == 'const' || kind == 'type' || kind == 'enum' ||
          (kind == 'error' || kind == 'interface') && tokens[start + 2].type == 'IDENT' && tokens[start + 3].val != '(') {
        decls.add(whole);
      } else if (brace != null && !assigns) {
        // A function: an inline one whole, since it is copied into its
        // callers; any other as a prototype
        final inline = tokens.sublist(start, brace).any((t) => t.val == 'inline');
        decls.add(inline ? whole : '${text.substring(startOf(first), startOf(tokens[brace])).trimRight()};');
      } else if (parens && !assigns) {
        decls.add(whole);
      }
      // pub variables are left out: a library's globals are reached only by
      // calling its functions
    }
  }
  return [
    "// The interface of library '$name' ${version.$1}.${version.$2}, written by the Action",
    '// compiler (--type library) from its source: a program that imports it dynamic is',
    "// built against this file when the library's source isn't there",
    "// (Documentation/ParticleMan/modules.md, 7.5). Don't edit it: build the library.",
    'package $name;',
    '',
    if (imports.isNotEmpty) ...[...imports, ''],
    for (final d in decls) ...[d, ''],
  ].join('\n');
}

/// The index of the '}' that closes the '{' at [open] (null: none).
int? _closing(List<Token> tokens, int? open) {
  if (open == null) return null;
  var depth = 0;
  for (var k = open; tokens[k].type != 'EOF'; k++) {
    final v = tokens[k].val;
    if (tokens[k].type != 'PUNCT') continue;
    if (v == '(' || v == '[' || v == '{') depth++;
    if (v == ')' || v == ']' || v == '}') {
      depth--;
      if (depth == 0) return k;
    }
  }
  return null;
}
