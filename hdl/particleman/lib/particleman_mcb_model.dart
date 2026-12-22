// =============================================================================
// File: hdl/particleman/lib/particleman_mcb_model.dart
// Architecture: ParticleMan on Particle cores
// Description: A model of one port of MIG's memory controller, for running
//              the design in Verilator (make test-particleman-hdl): written
//              into the design in place of the port (phase 10, step 3).
// =============================================================================
//
// The native port, 64 bits, as ParticleManMcbArbiter uses it: a command queue
// of four, a write queue and a read queue of 64 words (the read queue first-
// word fall-through), the commands done in order, each [latency] clocks
// after the last. A write takes its words from the write queue (wr_mask: 1 =
// a byte not written); a read puts its words in the read queue. A command is
// of one or two words (cmd_bl 0 or 1), as the arbiter makes them. The memory
// is [bytes] (a power of two): a byte address is taken modulo it. It starts
// filled with 0xA5, not zeros: real DDR2 holds what a run before left (the
// boot copy must clear what a core needs clear).
//
// It is SystemVerilog only (instantiationVerilog): ROHD's own simulation
// doesn't run it; hdl/particleman's tests use test/mcb_port_model.dart.

import 'package:rohd/rohd.dart';

class ParticleManMcbModel extends Module with SystemVerilog {
  Logic get cmdFull => output('cmd_full');
  Logic get wrFull => output('wr_full');
  Logic get rdEmpty => output('rd_empty');
  Logic get rdData => output('rd_data');

  /// The memory's size, in bytes
  final int bytes;

  /// Clocks between commands
  final int latency;

  ParticleManMcbModel({
    required Logic clk,
    required Logic reset,
    required Logic cmdEn,
    required Logic cmdInstr,
    required Logic cmdBl,
    required Logic cmdByteAddr,
    required Logic wrEn,
    required Logic wrMask,
    required Logic wrData,
    required Logic rdEn,
    this.bytes = 16 * 1024 * 1024,
    this.latency = 6,
    super.name = 'particleman_mcb_model',
  }) : super(definitionName: 'particleman_mcb_model') {
    if (bytes < 8 || bytes & (bytes - 1) != 0) throw ArgumentError('bytes must be a power of two: $bytes');
    addInput('clk', clk);
    addInput('reset', reset);
    addInput('cmd_en', cmdEn);
    addInput('cmd_instr', cmdInstr, width: 3);
    addInput('cmd_bl', cmdBl, width: 6);
    addInput('cmd_byte_addr', cmdByteAddr, width: 30);
    addInput('wr_en', wrEn);
    addInput('wr_mask', wrMask, width: 8);
    addInput('wr_data', wrData, width: 64);
    addInput('rd_en', rdEn);
    addOutput('cmd_full');
    addOutput('wr_full');
    addOutput('rd_empty');
    addOutput('rd_data', width: 64);
  }

  @override
  String instantiationVerilog(String instanceType, String instanceName, Map<String, String> ports) {
    final p = instanceName;
    final aw = (bytes ~/ 8 - 1).bitLength;
    return '''
// ---- $p: ParticleManMcbModel, ${bytes ~/ 1024 ~/ 1024} MB, a command every $latency clocks ----
logic [63:0] ${p}_mem [0:${bytes ~/ 8 - 1}];
// As DDR2 after a run before: garbage, and in each 8 MB slice an old program's
// first word ('PART') at 0x1000, which a worker must not run
initial for (int i = 0; i < ${bytes ~/ 8}; i++)
  ${p}_mem[i] = (i & 32'h000F_FFFF) == 32'h0000_0200 ? 64'hA5A5_A5A5_5452_4150 : 64'hA5A5_A5A5_A5A5_A5A5;
logic [2:0]  ${p}_cqInstr [0:3];
logic [5:0]  ${p}_cqBl [0:3];
logic [29:0] ${p}_cqAddr [0:3];
logic [1:0]  ${p}_cqH, ${p}_cqT;
logic [2:0]  ${p}_cqN;
logic [71:0] ${p}_wq [0:63];
logic [5:0]  ${p}_wqH, ${p}_wqT;
logic [6:0]  ${p}_wqN;
logic [63:0] ${p}_rq [0:63];
logic [5:0]  ${p}_rqH, ${p}_rqT;
logic [6:0]  ${p}_rqN;
logic [7:0]  ${p}_delay;
wire [2:0]  ${p}_hInstr = ${p}_cqInstr[${p}_cqH];
wire [6:0]  ${p}_hWords = {1'b0, ${p}_cqBl[${p}_cqH]} + 7'd1;
wire [${aw - 1}:0] ${p}_hWord = ${p}_cqAddr[${p}_cqH][${aw + 2}:3];
// Each written word's bytes (wr_mask 0), as a bit mask
wire [71:0] ${p}_w0 = ${p}_wq[${p}_wqH];
wire [71:0] ${p}_w1 = ${p}_wq[${p}_wqH + 6'd1];
wire [63:0] ${p}_keep0 = {${[for (var b = 7; b >= 0; b--) '{8{~${p}_w0[${64 + b}]}}'].join(', ')}};
wire [63:0] ${p}_keep1 = {${[for (var b = 7; b >= 0; b--) '{8{~${p}_w1[${64 + b}]}}'].join(', ')}};
wire ${p}_doWrite = ${p}_cqN != 3'd0 && ${p}_delay == 8'd0 && ${p}_hInstr[0] == 1'b0 && ${p}_wqN >= ${p}_hWords && ${p}_hWords <= 7'd2;
wire ${p}_doRead  = ${p}_cqN != 3'd0 && ${p}_delay == 8'd0 && ${p}_hInstr[0] == 1'b1 && ({1'b0, ${p}_rqN} + {1'b0, ${p}_hWords}) <= 8'd64 && ${p}_hWords <= 7'd2;
always_ff @(posedge ${ports['clk']}) begin
  if (${ports['reset']}) begin
    ${p}_cqH <= 2'd0; ${p}_cqT <= 2'd0; ${p}_cqN <= 3'd0;
    ${p}_wqH <= 6'd0; ${p}_wqT <= 6'd0; ${p}_wqN <= 7'd0;
    ${p}_rqH <= 6'd0; ${p}_rqT <= 6'd0; ${p}_rqN <= 7'd0;
    ${p}_delay <= 8'd0;
  end else begin
    // What MIG's port would lose: said at once (the arbiter's or the stage's
    // fault)
    if (${ports['cmd_en']} && ${p}_cqN >= 3'd4) \$display("[$p] ERROR: a command into a full command queue");
    if (${ports['wr_en']} && ${p}_wqN >= 7'd64) \$display("[$p] ERROR: a word into a full write queue");
    if (${ports['rd_en']} && ${p}_rqN == 7'd0) \$display("[$p] ERROR: a read from an empty read queue");
    if (${ports['cmd_en']}) begin
      ${p}_cqInstr[${p}_cqT] <= ${ports['cmd_instr']};
      ${p}_cqBl[${p}_cqT] <= ${ports['cmd_bl']};
      ${p}_cqAddr[${p}_cqT] <= ${ports['cmd_byte_addr']};
      ${p}_cqT <= ${p}_cqT + 2'd1;
    end
    if (${ports['wr_en']}) begin
      ${p}_wq[${p}_wqT] <= {${ports['wr_mask']}, ${ports['wr_data']}};
      ${p}_wqT <= ${p}_wqT + 6'd1;
    end
    if (${ports['rd_en']} && ${p}_rqN != 7'd0)
      ${p}_rqH <= ${p}_rqH + 6'd1;
    if (${p}_delay != 8'd0)
      ${p}_delay <= ${p}_delay - 8'd1;
    if (${p}_doWrite) begin
      ${p}_mem[${p}_hWord] <= (${p}_mem[${p}_hWord] & ~${p}_keep0) | (${p}_wq[${p}_wqH][63:0] & ${p}_keep0);
      if (${p}_hWords == 7'd2)
        ${p}_mem[${p}_hWord + ${aw}'d1] <= (${p}_mem[${p}_hWord + ${aw}'d1] & ~${p}_keep1) | (${p}_wq[${p}_wqH + 6'd1][63:0] & ${p}_keep1);
      ${p}_wqH <= ${p}_wqH + ${p}_hWords[5:0];
    end
    if (${p}_doRead) begin
      ${p}_rq[${p}_rqT] <= ${p}_mem[${p}_hWord];
      if (${p}_hWords == 7'd2)
        ${p}_rq[${p}_rqT + 6'd1] <= ${p}_mem[${p}_hWord + ${aw}'d1];
      ${p}_rqT <= ${p}_rqT + ${p}_hWords[5:0];
    end
    if (${p}_doWrite || ${p}_doRead) begin
      ${p}_cqH <= ${p}_cqH + 2'd1;
      ${p}_delay <= 8'd$latency;
    end
    ${p}_cqN <= ${p}_cqN + {2'd0, ${ports['cmd_en']}} - {2'd0, ${p}_doWrite || ${p}_doRead};
    ${p}_wqN <= ${p}_wqN + {6'd0, ${ports['wr_en']}} - (${p}_doWrite ? ${p}_hWords : 7'd0);
    ${p}_rqN <= ${p}_rqN + (${p}_doRead ? ${p}_hWords : 7'd0) - {6'd0, ${ports['rd_en']} && ${p}_rqN != 7'd0};
  end
end
assign ${ports['cmd_full']} = ${p}_cqN >= 3'd4;
assign ${ports['wr_full']} = ${p}_wqN >= 7'd64;
assign ${ports['rd_empty']} = ${p}_rqN == 7'd0;
assign ${ports['rd_data']} = ${p}_rq[${p}_rqH];
// ---- end $p ----''';
  }
}
