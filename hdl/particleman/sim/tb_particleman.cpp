// =============================================================================
// File: hdl/particleman/sim/tb_particleman.cpp
// Description: Verilator testbench for ParticleMan's system (particleman_top):
//              the clock, reset, and the console's serial lines.
// =============================================================================
//
// Usage: tb_particleman --divisor N [--cycles N] [--until TEXT]
//            [--input TEXT] [--input-after TEXT]
//
// Run it in the folder of the memories' bank files (the design loads them by
// name). It prints what the console sends, decoding its serial output (a bit
// every N cycles, N being the design's clock divided by its baud rate). With
// --input it types TEXT (\n for Enter) once --input-after's text has been
// printed, or at once. It ends after --cycles, or when --until's text has come;
// it exits 1 when --until's text didn't come.

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <string>

#include "Vparticleman_top.h"
#include "verilated.h"

int main(int argc, char** argv) {
    long divisor = 0;
    long maxCycles = 50000000;
    std::string until, input, inputAfter;
    bool haveInput = false;
    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        auto next = [&]() -> std::string {
            if (i + 1 >= argc) { fprintf(stderr, "tb_particleman: %s needs a value\n", a.c_str()); exit(2); }
            return argv[++i];
        };
        if (a == "--divisor") divisor = atol(next().c_str());
        else if (a == "--cycles") maxCycles = atol(next().c_str());
        else if (a == "--until") until = next();
        else if (a == "--input") { input = next(); haveInput = true; }
        else if (a == "--input-after") inputAfter = next();
        else { fprintf(stderr, "tb_particleman: unknown option %s\n", a.c_str()); exit(2); }
    }
    if (divisor <= 0) { fprintf(stderr, "tb_particleman: --divisor is required\n"); exit(2); }
    // \n in --input is Enter (CR)
    std::string typed;
    for (size_t k = 0; k < input.size(); k++) {
        if (input[k] == '\\' && k + 1 < input.size() && input[k + 1] == 'n') { typed += '\r'; k++; }
        else typed += input[k];
    }

    Verilated::commandArgs(argc, argv);
    Vparticleman_top* top = new Vparticleman_top;
    top->clk = 0;
    top->reset_n = 0;
    top->ftdi_rx_pin = 1;
    top->gpio_rx_pin = 1;

    std::string text;
    std::deque<int> rxBits;              // The serial line into the design, a cycle each
    bool inputQueued = !haveInput;
    auto queue = [&](const std::string& s) {
        for (unsigned char c : s) {
            for (long k = 0; k < divisor; k++) rxBits.push_back(0);
            for (int b = 0; b < 8; b++)
                for (long k = 0; k < divisor; k++) rxBits.push_back((c >> b) & 1);
            for (long k = 0; k < divisor * 2; k++) rxBits.push_back(1);
        }
    };
    if (haveInput && inputAfter.empty()) { queue(typed); inputQueued = true; }

    // The serial line out of the design, decoded
    long txCount = -1;                   // Cycles into the byte, or -1 idle
    int txByte = 0;
    long txIdle = 0;                     // Cycles the line has been high: none is
                                         // decoded until it has idled two bits' time
    bool found = until.empty();
    long cycle = 0;
    for (; cycle < maxCycles; cycle++) {
        if (cycle == 4) top->reset_n = 1;
        top->ftdi_rx_pin = rxBits.empty() ? 1 : rxBits.front();
        if (!rxBits.empty()) rxBits.pop_front();
        top->clk = 1;
        top->eval();
        top->clk = 0;
        top->eval();

        int tx = top->ftdi_tx_pin;
        if (txIdle < divisor * 2) {
            txIdle = (cycle > 4 && tx) ? txIdle + 1 : 0;
        } else if (txCount < 0) {
            if (tx == 0) { txCount = 0; txByte = 0; }
        } else {
            txCount++;
            // Data bit b in the middle of its bit time
            long mid = divisor + divisor / 2;
            if (txCount >= mid && (txCount - mid) % divisor == 0) {
                long b = (txCount - mid) / divisor;
                if (b < 8) txByte |= tx << b;
                else {
                    putchar(txByte);
                    fflush(stdout);
                    text += (char)txByte;
                    txCount = -1;
                    if (!inputQueued && text.find(inputAfter) != std::string::npos) {
                        queue(typed);
                        inputQueued = true;
                    }
                    if (!found && text.find(until) != std::string::npos) { found = true; cycle++; break; }
                }
            }
        }
    }
    printf("\n[tb] %ld cycles%s\n", cycle,
           until.empty() ? "" : found ? (", \"" + until + "\" came").c_str() : (", \"" + until + "\" didn't come").c_str());
    top->final();
    delete top;
    return found ? 0 : 1;
}
