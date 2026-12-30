// ------------------------------------------------------------------------------
// Networks (CSP layer 4): which process runs on which core
// ------------------------------------------------------------------------------
//
// A `network` names the channels of a cluster and places a `process` on each
// core:
//
//   network farm {
//       chan u32 job1, res1;
//       core 0: boss(job1, res1);
//       core 1: worker(job1, res1);
//   }
//
// The program is built once for each core (PM-678): `action --core N` takes
// the network out and gives the program a `main` that makes the core's
// channel ends and calls its process, then ends the core with TRAP 0. The
// compiler numbers each core's ends itself, 1 up, in the order of the
// process's parameters (PM-679): channel 0 is the console. `action
// --cluster FILE` writes the psim cluster file that joins them. The cluster's
// size (how many cores, how many channels a core has) is psim's unless
// action.json says otherwise (PM-680).

import 'dart:convert';
import 'dart:io';

import 'ast.dart';
import 'channels.dart';
import 'errors.dart';
import 'lexer.dart';
import 'parser.dart';
import 'paths.dart' as p;

/// How many cores a cluster has, and how many channels each core has
/// (channel 0 being the console).
class ClusterSize {
  final int cores;
  final int channels;
  const ClusterSize({this.cores = defaultClusterCores, this.channels = defaultClusterChannels});
}

/// psim's cluster for ParticleMan: 5 cores
const defaultClusterCores = 5;

/// A psim core's channels: 0 (the console) to 3
const defaultClusterChannels = 4;

/// The cluster size in the nearest action.json, in [startDir] or a folder
/// above it (`"cluster": { "cores": 8, "channels": 16 }` in its "action"
/// section, or at the top level); psim's when none says.
ClusterSize clusterSizeFor(String startDir) {
  var dir = p.realPath(startDir);
  while (true) {
    final f = File(p.join(dir, 'action.json'));
    if (f.existsSync()) {
      Object? json;
      try {
        json = jsonDecode(f.readAsStringSync());
      } on FormatException {
        throw CompileError('${f.path}: not valid JSON');
      }
      final section = json is Map ? (json['action'] is Map ? json['action'] : json) : null;
      final cluster = section is Map ? section['cluster'] : null;
      if (cluster != null) {
        if (cluster is! Map) throw CompileError('${f.path}: "cluster" must be an object');
        int field(String name, int fallback, int min) {
          final v = cluster[name] ?? fallback;
          if (v is! int || v < min || v > 256) {
            throw CompileError('${f.path}: "cluster": "$name" must be a number from $min to 256');
          }
          return v;
        }

        return ClusterSize(
            cores: field('cores', defaultClusterCores, 1),
            channels: field('channels', defaultClusterChannels, 2));
      }
    }
    final parent = p.dirname(dir);
    if (parent == dir) return const ClusterSize();
    dir = parent;
  }
}

/// One channel end on a core: the process's parameter it is given as, and
/// its channel number there.
class EndPlan {
  final int param;
  final int number;
  final bool isIn;
  final String elem;
  final String chan;
  const EndPlan(this.param, this.number, this.isIn, this.elem, this.chan);
}

/// One core of a network: its process, and its ends.
class CorePlan {
  final int core;
  final String process;
  final List<AstNode> args;
  final List<EndPlan> ends;
  CorePlan(this.core, this.process, this.args, this.ends);
}

/// A checked network: each core's process and ends, and each channel's
/// route from its sending core's end to its receiving core's.
class NetworkPlan {
  final String name;
  final List<CorePlan> cores;
  final List<({String chan, int fromCore, int fromNum, int toCore, int toNum})> routes;
  NetworkPlan(this.name, this.cores, this.routes);

  /// The psim cluster file: each core's image is `<stem>.core<N>.bin`, in
  /// the cluster file's folder.
  /// With [fpu], for images made with --float=hard, the cores have an FPU.
  String clusterJson(String stem, {bool fpu = false}) {
    final images = [
      for (final c in cores)
        {
          'id': c.core,
          'name': c.process,
          'binary': '$stem.core${c.core}.bin',
          if (fpu) 'fpu32': true,
          'fifo_connections': {
            'tx': [
              for (final r in routes.where((r) => r.fromCore == c.core))
                {'channel': r.fromNum, 'target_core': r.toCore, 'target_channel': r.toNum}
            ]
          }
        }
    ];
    return '${const JsonEncoder.withIndent('  ').convert({
          'topology': 'point_to_point_fifo',
          'network': name,
          'cores': images
        })}\n';
  }
}

/// Checks the program's network, if it has one, against [size].
NetworkPlan? planNetwork(ProgramNode program, ClusterSize size) {
  final nets = program.decls.whereType<NetworkNode>().toList();
  if (nets.isEmpty) return null;
  if (nets.length > 1) {
    throw CompileError("${nets[1].loc}: a program has one network, and '${nets[0].name}' is it");
  }
  final net = nets.single;
  String at(String? loc) => loc ?? net.loc ?? '';
  final mainDecl = program.decls.whereType<FuncDeclNode>().where((f) => f.name == 'main');
  if (mainDecl.isNotEmpty) {
    throw CompileError("${at(mainDecl.first.loc)}: a program with a network has no 'main': "
        "each core runs the process network '${net.name}' places on it");
  }
  final funcs = {for (final f in program.decls.whereType<FuncDeclNode>()) f.name: f};
  final chans = <String, ({String name, String elem, String loc})>{};
  for (final c in net.chans) {
    if (chans.containsKey(c.name)) throw CompileError("${c.loc}: channel '${c.name}' is declared twice");
    chans[c.name] = c;
  }
  final senders = <String, (int, int)>{};
  final receivers = <String, (int, int)>{};
  final cores = <CorePlan>[];
  final used = <int, String>{};
  for (final place in net.places) {
    final core = place.core;
    if (core is! IntLitNode) {
      throw CompileError("${place.loc}: a core is given by its number, as in 'core 1:'");
    }
    final n = core.val;
    if (n < 0 || n >= size.cores) {
      throw CompileError("${place.loc}: the cluster has cores 0 to ${size.cores - 1}, not $n "
          '(action.json\'s "cluster" can say it has more)');
    }
    if (used.containsKey(n)) {
      throw CompileError("${place.loc}: core $n already runs '${used[n]}'");
    }
    used[n] = place.process;
    final f = funcs[place.process];
    if (f == null) throw CompileError("${place.loc}: '${place.process}' is not declared");
    if (!f.isProcess) {
      throw CompileError("${place.loc}: '${place.process}' is a function; a network places processes "
          "('process ${place.process}(...) { ... }')");
    }
    if (f.params.length != place.args.length) {
      throw CompileError("${place.loc}: process '${f.name}' takes ${f.params.length} argument"
          "${f.params.length == 1 ? '' : 's'}, and is given ${place.args.length}");
    }
    final ends = <EndPlan>[];
    for (var i = 0; i < f.params.length; i++) {
      final param = f.params[i];
      final arg = place.args[i];
      final chanName = arg is VarAccessNode && chans.containsKey(arg.name) ? arg.name : null;
      final t = param.chanType;
      if (t == null) {
        if (chanName != null) {
          throw CompileError("${place.loc}: '$chanName' is a channel, and parameter '${param.name}' "
              "of '${f.name}' is not an end");
        }
        continue;
      }
      if (chanName == null) {
        throw CompileError("${place.loc}: parameter '${param.name}' of '${f.name}' is ${t.shown}: "
            "give it one of the network's channels");
      }
      final c = chans[chanName]!;
      if (c.elem != t.elem) {
        throw CompileError("${place.loc}: channel '$chanName' carries ${c.elem}, and parameter "
            "'${param.name}' of '${f.name}' is ${t.shown}");
      }
      final number = ends.length + 1;
      if (number >= size.channels) {
        throw CompileError("${place.loc}: '${f.name}' on core $n needs more channel ends than the "
            "core has: channels 1 to ${size.channels - 1} (0 is the console)");
      }
      final side = t.isIn ? receivers : senders;
      if (side.containsKey(chanName)) {
        throw CompileError("${place.loc}: channel '$chanName' already has its "
            "${t.isIn ? 'receiver' : 'sender'}, on core ${side[chanName]!.$1}: a channel has one "
            'of each');
      }
      side[chanName] = (n, number);
      ends.add(EndPlan(i, number, t.isIn, t.elem, chanName));
    }
    cores.add(CorePlan(n, f.name, place.args, ends));
  }
  for (final c in net.chans) {
    if (!senders.containsKey(c.name)) {
      throw CompileError("${c.loc}: channel '${c.name}' has no sender: give it to a sending end (${c.elem}@)");
    }
    if (!receivers.containsKey(c.name)) {
      throw CompileError("${c.loc}: channel '${c.name}' has no receiver: give it to a receiving end (@${c.elem})");
    }
  }
  cores.sort((a, b) => a.core.compareTo(b.core));
  return NetworkPlan(net.name, cores, [
    for (final c in net.chans)
      (
        chan: c.name,
        fromCore: senders[c.name]!.$1,
        fromNum: senders[c.name]!.$2,
        toCore: receivers[c.name]!.$1,
        toNum: receivers[c.name]!.$2
      )
  ]);
}

/// Takes the network out of [program]. With [core], gives the program the
/// `main` that core runs; without it, [needCore] says a network is an
/// error (building code, which needs a core), and otherwise it is only
/// checked (an editor).
void lowerNetwork(ProgramNode program, ClusterSize size, {int? core, bool needCore = false}) {
  final plan = planNetwork(program, size);
  final net = program.decls.whereType<NetworkNode>().firstOrNull;
  program.decls.removeWhere((d) => d is NetworkNode);
  if (plan == null) {
    if (core != null) throw CompileError('--core $core: the program has no network');
    return;
  }
  if (core == null) {
    if (needCore) {
      throw CompileError("${net?.loc ?? ''}: network '${plan.name}' is built once for each core: "
          'build it with pbuild, or give --core N');
    }
    return;
  }
  final mine = plan.cores.where((c) => c.core == core).firstOrNull;
  if (mine == null) {
    throw CompileError("--core $core: network '${plan.name}' places nothing on core $core "
        '(it uses ${plan.cores.map((c) => c.core).join(', ')})');
  }
  // main: the ends, then the process, then TRAP 0 (the core is done)
  final text = StringBuffer('u32 main() {\n');
  final args = <String>[];
  for (var i = 0; i < mine.args.length; i++) {
    final end = mine.ends.where((e) => e.param == i).firstOrNull;
    if (end == null) {
      args.add('__netArg$i');
      continue;
    }
    text.writeln('    ${ChanType(end.isIn, end.elem).written} __netEnd$i = '
        'chan.${end.isIn ? 'input' : 'output'}(${end.number});');
    args.add('__netEnd$i');
  }
  text.writeln('    ${mine.process}(${args.join(', ')});');
  text.writeln('    trap(0);');
  text.writeln('}');
  final mainDecl = Parser(tokenize(text.toString(), fname: '<network ${plan.name}, core $core>'))
      .parseProgram()
      .decls
      .single as FuncDeclNode;
  // The constant arguments, as the network wrote them
  rewriteTree(mainDecl, (n) {
    if (n is VarAccessNode && n.name.startsWith('__netArg')) {
      return mine.args[int.parse(n.name.substring('__netArg'.length))];
    }
    return n;
  });
  program.decls.add(mainDecl);
}

/// `--process NAME` (CSP layer 5): the image `spawn` starts for process
/// NAME. The program's own main goes; a main that makes the process's ends,
/// on its worker's channels 2 and 3 in the order of its parameters (PM-682),
/// and calls it, takes its place.
void lowerProcessImage(ProgramNode program, String name) {
  final f = program.decls.whereType<FuncDeclNode>().where((d) => d.name == name).firstOrNull;
  if (f == null) throw CompileError("--process $name: the program has no process '$name'");
  if (!f.isProcess) throw CompileError("--process $name: '$name' is a function, not a process");
  final problem = spawnableProblem(f);
  if (problem != null) throw CompileError("--process $name: $problem");
  program.decls.removeWhere((d) => d is FuncDeclNode && d.name == 'main');
  final text = StringBuffer('u32 main() {\n');
  final args = <String>[];
  for (var i = 0; i < f.params.length; i++) {
    final t = f.params[i].chanType!;
    text.writeln('    ${t.written} __procEnd$i = chan.${t.isIn ? 'input' : 'output'}(${2 + i});');
    args.add('__procEnd$i');
  }
  text.writeln('    $name(${args.join(', ')});');
  text.writeln('    return 0;');
  text.writeln('}');
  program.decls.add(Parser(tokenize(text.toString(), fname: '<process $name>')).parseProgram().decls.single);
}
