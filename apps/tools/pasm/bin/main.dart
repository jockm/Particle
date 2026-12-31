// =============================================================================
// File: apps/tools/pasm/bin/main.dart
// Project: Particle RISC Architecture
// Description: CLI entry point for pasm (Particle Two-Pass Macro Assembler).
// Matches argument parsing and error reporting of tools/pasm.py:main().
// =============================================================================

import "dart:io";
import "package:pasm/isa.dart";
import "package:pasm/preprocessor.dart";
import "package:pasm/assembler.dart";

/// Prints exact CLI usage matching tools/pasm.py
void printUsage() {
  stdout.writeln("usage: pasm [-h] [-I INCLUDE] [-o OUTPUT] [-D DEFINE] [--format {bin,hex}] [--no-long-branches] [--symbols FILE] [--debug-info FILE] source [source ...]");
  stdout.writeln("");
  stdout.writeln("Particle Two-Pass Macro Assembler");
  stdout.writeln("");
  stdout.writeln("positional arguments:");
  stdout.writeln("  source                One or more source assembly files (.asm)");
  stdout.writeln("");
  stdout.writeln("optional arguments:");
  stdout.writeln("  -h, --help            show this help message and exit");
  stdout.writeln("  -I INCLUDE, --include INCLUDE");
  stdout.writeln("                        Include directory search paths");
  stdout.writeln("  -o OUTPUT, --output OUTPUT");
  stdout.writeln("                        Output binary file (default: a.out)");
  stdout.writeln("  -D DEFINE, --define DEFINE");
  stdout.writeln("                        Define symbol (NAME or NAME=VAL)");
  stdout.writeln("  --format {bin,hex}    Output format (default: bin)");
  stdout.writeln("  --no-long-branches    For a core without the 2-word branches, RJUMP label and LEA");
  stdout.writeln("  --no-fpu32            For a core without XTRA FPU32 and F0-F15 registers");
  stdout.writeln("  --symbols FILE        Also write each symbol and its value to FILE, a line each");
  stdout.writeln("                        (0x0000ABCD name), in order of value");
  stdout.writeln("  --debug-info FILE     Also write the program's debug information, from the .debug");
  stdout.writeln("                        lines of action --debug, to FILE (for psim -d)");
}

void main(List<String> args) {
  final sources = <String>[];
  String output = "a.out";
  String format = "bin";
  final includes = <String>[];
  final defines = <String, int>{};
  String? symbolsFile;
  String? debugFile;

  // Parse command-line options
  for (int i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == "-h" || arg == "--help") {
      printUsage();
      exit(0);
    } else if (arg == "-o" || arg == "--output") {
      if (i + 1 < args.length) output = args[++i];
    } else if (arg == "-I" || arg == "--include") {
      if (i + 1 < args.length) includes.add(args[++i]);
    } else if (arg.startsWith("-I")) {
      includes.add(arg.substring(2));
    } else if (arg == "-D" || arg == "--define") {
      if (i + 1 < args.length) {
        final d = args[++i];
        if (d.contains("=")) {
          final parts = d.split("=");
          defines[parts[0].trim()] = int.tryParse(parts[1].trim()) ?? 1;
        } else {
          defines[d.trim()] = 1;
        }
      }
    } else if (arg.startsWith("-D")) {
      final d = arg.substring(2);
      if (d.contains("=")) {
        final parts = d.split("=");
        defines[parts[0].trim()] = int.tryParse(parts[1].trim()) ?? 1;
      } else {
        defines[d.trim()] = 1;
      }
    } else if (arg == "--format") {
      if (i + 1 < args.length) format = args[++i];
    } else if (arg == "--symbols") {
      if (i + 1 < args.length) symbolsFile = args[++i];
    } else if (arg == "--debug-info") {
      if (i + 1 < args.length) debugFile = args[++i];
    } else if (arg == "--no-long-branches") {
      // For a core without the 2-word PC-relative instructions
      defines[ParticleAssembler.noLongBranchesSymbol] = 1;
    } else if (arg == "--no-fpu32") {
      // For a core without XTRA FPU32
      defines[ParticleAssembler.noFpu32Symbol] = 1;
    } else if (!arg.startsWith("-")) {
      sources.add(arg);
    }
  }

  if (sources.isEmpty) {
    printUsage();
    exit(1);
  }

  for (final source in sources) {
    if (!File(source).existsSync()) {
      stderr.writeln("\n[ERROR] File not found: $source\n");
      exit(1);
    }
  }

  // Initialize preprocessor and assembler
  final prep = Preprocessor(includeDirs: [".", ...includes], defines: defines);
  final asm = ParticleAssembler(prep);

  Map<int, int> binData;
  int maxAddr;
  List<String> listingLines;

  try {
    final result = asm.assemble(sources);
    binData = result.$1;
    maxAddr = result.$2;
    listingLines = result.$3;
    final symbolsPath = symbolsFile;
    if (symbolsPath != null) {
      // The symbol table, for tools that need an address (psim's --core-stats)
      final entries = asm.symbols.entries.toList()
        ..sort((a, b) => a.value != b.value ? a.value.compareTo(b.value) : a.key.compareTo(b.key));
      final f = File(symbolsPath);
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(entries
          .map((e) => "0x${(e.value & 0xFFFFFFFF).toRadixString(16).toUpperCase().padLeft(8, "0")} ${e.key}\n")
          .join());
    }
  } on AssemblerError catch (e) {
    stderr.writeln("\n[ERROR] $e\n");
    exit(1);
  } on AssemblerErrors catch (e) {
    stderr.writeln("");
    for (final line in reportLines(e)) {
      stderr.writeln(line);
    }
    stderr.writeln("");
    exit(1);
  } on FileSystemException catch (e) {
    stderr.writeln("\n[ERROR] ${e.message}: ${e.path}\n");
    exit(1);
  } catch (e) {
    stderr.writeln("\n[INTERNAL ERROR] $e\n");
    exit(1);
  }

  const int startAddr = 0x00000100;
  final int size = (maxAddr > startAddr) ? (maxAddr - startAddr) : 0;
  final outBytes = List<int>.filled(size, 0);

  // Fill contiguous binary array from sparse address map
  for (final entry in binData.entries) {
    final addr = entry.key;
    final val = entry.value;
    if (addr >= startAddr && (addr - startAddr) < size) {
      // A character of an .asciz that isn't ASCII has more than 8 bits
      outBytes[addr - startAddr] = val & 0xFF;
    }
  }

  // Ensure output directory exists
  final outFile = File(output);
  outFile.parent.createSync(recursive: true);

  // Write machine code output in requested format
  if (format == "hex") {
    final buf = StringBuffer();
    for (int i = 0; i < outBytes.length; i += 2) {
      final b0 = outBytes[i];
      final b1 = (i + 1 < outBytes.length) ? outBytes[i + 1] : 0;
      final word = (b1 << 8) | b0;
      buf.writeln(word.toRadixString(16).padLeft(4, "0").toUpperCase());
    }
    outFile.writeAsStringSync(buf.toString());
  } else {
    outFile.writeAsBytesSync(outBytes);
  }

  final debugPath = debugFile;
  if (debugPath != null) {
    File(debugPath)
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(asm.debugInfo.bytes(outBytes, startAddr, asm.symbols));
  }

  // Automatically emit .lst listing file alongside the binary
  final dot = output.lastIndexOf(".");
  final baseName = dot > output.lastIndexOf("/") ? output.substring(0, dot) : output;
  final lstPath = "$baseName.lst";
  final lstFile = File(lstPath);
  final lstBuf = StringBuffer();

  lstBuf.writeln("; Listing for: ${sources.join(", ")}");
  lstBuf.writeln("; Total Emitted: ${outBytes.length} bytes [${startAddr.toRadixString(16).padLeft(8, "0").toUpperCase()}..${maxAddr.toRadixString(16).padLeft(8, "0").toUpperCase()}]\n");

  for (final line in listingLines) {
    lstBuf.writeln(line);
  }

  lstBuf.writeln("\n; ------------------------------------------------------------------------------");
  lstBuf.writeln("; SYMBOL TABLE");
  lstBuf.writeln("; ------------------------------------------------------------------------------");

  final sortedSymbols = asm.symbols.keys.toList()..sort();
  for (final sym in sortedSymbols) {
    lstBuf.writeln("; ${sym.padRight(32)} = 0x${asm.symbols[sym]!.toRadixString(16).padLeft(8, "0").toUpperCase()}");
  }

  lstFile.writeAsStringSync(lstBuf.toString());

  stdout.writeln("Assembly succeeded: ${outBytes.length} bytes emitted [${startAddr.toRadixString(16).padLeft(8, "0").toUpperCase()}..${maxAddr.toRadixString(16).padLeft(8, "0").toUpperCase()}]. Listing emitted to: $lstPath");
}

/// The lines reporting [e]: each error, with an undefined symbol reported
/// once (naming the other lines that use it), then the count.
List<String> reportLines(AssemblerErrors e) {
  final out = <String>[];
  final shown = <String>{};
  var count = 0;
  for (final err in e.errors) {
    final sym = err.code == "undefined-symbol" ? err.symbol : null;
    if (sym != null) {
      if (!shown.add(sym)) continue;
      final others = [
        for (final o in e.errors)
          if (!identical(o, err) && o.code == "undefined-symbol" && o.symbol == sym)
            o.filename == err.filename ? "${o.lineno}" : "${o.filename}:${o.lineno}"
      ];
      final also = others.isEmpty ? "" : " (also used on ${others.length == 1 ? "line" : "lines"} ${others.join(", ")})";
      out.add("[ERROR] ${err.filename ?? "input"}:${err.lineno ?? "?"}: error: ${err.message}$also${err.traceText} [${err.code}]");
    } else {
      out.add("[ERROR] $err");
    }
    count++;
  }
  out.add(e.truncated
      ? "$count errors; too many errors, stopped"
      : "$count ${count == 1 ? "error" : "errors"}");
  return out;
}

