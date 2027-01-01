// =============================================================================
// File: hdl/particleman/sim/tb_particleman_net.cpp
// Description: Verilator testbench for ParticleMan's system on a network: a
//              small ThinServer at the other end of its Ethernet, someone
//              typing at its console, and the board's button
//              (make test-particleman-hdl-shell).
// =============================================================================
//
// Usage: tb_particleman_net --divisor N --root DIR [--cycles N]
//            [--lose PATH:N]... STEP...
//   STEP: --after TEXT --type TEXT    once TEXT has been printed, types TEXT
//                                     (\n for Enter)
//         --after TEXT --button       ... presses the board's button (reset:
//                                     DDR2 keeps its contents)
//         --after TEXT --end          ... the test has passed
//   Before --type, --button or --end, --within N: the text has to come at
//   most N cycles after the one before it.
//
// Run it in the folder of the memories' bank files. The steps go in order,
// and each looks for its text after the one before's. It prints what the
// console sends, and exits 0 when --end is reached, 1 after --cycles.
//
// The server is 192.168.0.121:9000. It answers ARP, and the messages a boot
// and loading programs need: SERVER_HELLO, sessions, FILE_STAT, FILE_OPEN,
// FILE_READ and FILE_CLOSE of the files in DIR; anything else is "not found".
// It is the network's DHCP server too, and gives the board 192.168.0.200
// (PM-734). A second ThinServer, 192.168.0.122, answers a SERVER_HELLO that
// was broadcast after the first has: the board must not take its answer for
// the first one's (PM-733).
// --lose drops the answer to the Nth FILE_READ of PATH (from 1), once, as a
// network may, and answers a repeat of that request (the same sequence number,
// in the same session) with an ACK and no data: the reader must not take that
// for the block (step 10.4: StubOS booted a kernel with a hole in it).

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <string>
#include <utility>
#include <vector>

#include "Vparticleman_top.h"
#include "verilated.h"

typedef std::vector<uint8_t> Bytes;

static long cycle = 0;

// ---------------------------------------------------------------------------
// The server
// ---------------------------------------------------------------------------

static const uint8_t kServerIp[4] = {192, 168, 0, 121};
static const uint8_t kServerMac[6] = {0x02, 0, 0, 0, 0, 0x99};
static const uint8_t kSecondIp[4] = {192, 168, 0, 122};
static const uint8_t kBoardIp[4] = {192, 168, 0, 200};
static const long kAnswerCycles = 2000;       // From a request to its answer
static const unsigned kBlockBytes = 1008;     // The most a FILE_READ gives

struct OpenFile { std::string path; Bytes data; };
struct Loss { std::string path; unsigned nth, reads; bool lost, open; unsigned seq; };

static std::string root;
static std::vector<OpenFile> files;           // Handle h is files[h - 1]
static std::vector<Loss> losses;
static std::deque<std::pair<long, Bytes>> frames;   // To the board: when, what

static unsigned get16(const uint8_t* p) { return p[0] | p[1] << 8; }
static unsigned get32(const uint8_t* p) { return get16(p) | get16(p + 2) << 16; }
static void put16(Bytes& b, unsigned v) { b.push_back(v & 0xFF); b.push_back(v >> 8 & 0xFF); }
static void put32(Bytes& b, unsigned v) { put16(b, v & 0xFFFF); put16(b, v >> 16); }
static void append(Bytes& b, const uint8_t* p, size_t n) { b.insert(b.end(), p, p + n); }

static void sendFrame(Bytes f) {
    while (f.size() < 60) f.push_back(0);
    uint32_t c = 0xFFFFFFFF;
    for (uint8_t b : f) {
        c ^= b;
        for (int k = 0; k < 8; k++) c = c & 1 ? (c >> 1) ^ 0xEDB88320 : c >> 1;
    }
    c = ~c;
    for (int i = 0; i < 4; i++) f.push_back(c >> (8 * i) & 0xFF);
    frames.push_back({cycle + kAnswerCycles, f});
}

static bool readFile(const std::string& path, Bytes& out) {
    if (path.empty() || path[0] == '/' || path.find("..") != std::string::npos) return false;
    FILE* f = fopen((root + "/" + path).c_str(), "rb");
    if (!f) return false;
    uint8_t buf[4096];
    size_t n;
    while ((n = fread(buf, 1, sizeof buf, f)) > 0) append(out, buf, n);
    bool ok = !ferror(f);                     // A folder can't be read
    fclose(f);
    return ok;
}

// A datagram to the board: the sender of frame `f`
static void sendUdp(const Bytes& f, const uint8_t* from, const uint8_t* to, unsigned sport, unsigned dport,
                    const Bytes& u) {
    Bytes o;
    append(o, &f[6], 6);
    append(o, kServerMac, 6);
    o.push_back(0x08);
    o.push_back(0x00);
    unsigned total = 28 + u.size();
    uint8_t ip[20] = {0x45, 0, (uint8_t)(total >> 8), (uint8_t)total, 0, 0, 0x40, 0, 64, 17};
    memcpy(ip + 12, from, 4);
    memcpy(ip + 16, to, 4);
    unsigned sum = 0;
    for (int i = 0; i < 20; i += 2) sum += ip[i] << 8 | ip[i + 1];
    while (sum >> 16) sum = (sum & 0xFFFF) + (sum >> 16);
    ip[10] = ~sum >> 8 & 0xFF;
    ip[11] = ~sum & 0xFF;
    append(o, ip, 20);
    unsigned n = 8 + u.size();
    for (unsigned v : {sport, dport, n, 0u}) {    // No UDP checksum
        o.push_back(v >> 8);
        o.push_back(v & 0xFF);
    }
    append(o, u.data(), u.size());
    sendFrame(o);
}

// A DHCP message from the board: an OFFER for a DISCOVER, an ACK for a
// REQUEST
static void dhcp(const Bytes& f) {
    if (f.size() < 42 + 243) return;
    const uint8_t* m = &f[42];
    const uint8_t magic[4] = {0x63, 0x82, 0x53, 0x63};
    if (m[0] != 1 || memcmp(m + 236, magic, 4) || m[240] != 53) return;
    bool discover = m[242] == 1;
    printf("\n[tb] DHCP: %s\n", discover ? "DISCOVER, 192.168.0.200 offered" : "REQUEST, 192.168.0.200 given");
    Bytes u(240);
    u[0] = 2; u[1] = 1; u[2] = 6;
    memcpy(&u[4], m + 4, 4);
    memcpy(&u[16], kBoardIp, 4);
    memcpy(&u[28], m + 28, 16);
    memcpy(&u[236], magic, 4);
    const uint8_t options[] = {53, 1, (uint8_t)(discover ? 2 : 5), 54, 4, 192, 168, 0, 1, 51, 4, 0, 1, 0x51, 0x80,
                               1, 4, 255, 255, 255, 0, 3, 4, 192, 168, 0, 1, 255};
    append(u, options, sizeof options);
    sendUdp(f, kServerIp, kBoardIp, 67, 68, u);
}

// A ThinServer request, in the UDP datagram of Ethernet frame `f`
static void serve(const Bytes& f) {
    size_t udpBytes = f[38] << 8 | f[39];
    if (udpBytes < 8 + 12 || f.size() < 34 + udpBytes) return;
    const uint8_t* d = &f[42];
    const uint8_t* q = d + 12;
    unsigned type = d[1], session = get16(d + 4), seq = get16(d + 6), len = get16(d + 8);
    if (udpBytes < 8 + 12 + len) return;
    auto text = [&](unsigned at) {            // A length, then a path at `at` + 2
        if (at + 2 > len) return std::string();
        unsigned n = std::min(get16(q + at), len - at - 2);
        return std::string((const char*)q + at + 2, n);
    };
    unsigned answer = type + 1, status = 0, flags = 2;    // IS_REPLY
    Bytes p;
    switch (type) {
        case 0x01:                            // SERVER_HELLO: protocol version 1
            put16(p, 1);
            for (int i = 0; i < 7; i++) put16(p, 0);
            break;
        case 0x10:                            // SESSION_OPEN: no capabilities
            for (int i = 0; i < 6; i++) put16(p, 0);
            for (Loss& l : losses) l.open = false;        // Sequence numbers start again
            break;
        case 0x13: answer = 0x14; break;      // SESSION_PING
        case 0x12: case 0x42: answer = 0x15; break;     // Closes: ACK
        case 0x15: return;                    // ACK
        case 0x43: {                          // FILE_STAT
            Bytes data;
            if (!readFile(text(0), data)) { status = 11; break; }
            put16(p, 1);
            put16(p, 0);
            put32(p, data.size());
            for (int i = 0; i < 6; i++) put32(p, 0);
            break;
        }
        case 0x40: {                          // FILE_OPEN
            OpenFile o;
            o.path = text(2);
            if (!readFile(o.path, o.data)) { status = 11; break; }
            files.push_back(o);
            put16(p, files.size());
            put16(p, 0);
            put32(p, o.data.size());
            for (int i = 0; i < 4; i++) put32(p, 0);
            break;
        }
        case 0x45: {                          // FILE_READ
            if (len < 8) return;
            unsigned h = get16(q), want = get16(q + 2), at = get32(q + 4);
            if (h < 1 || h > files.size()) { status = 9; break; }
            const OpenFile& o = files[h - 1];
            bool repeated = false;
            for (Loss& l : losses) {
                if (o.path != l.path) continue;
                if (++l.reads == l.nth) {
                    l.lost = l.open = true;
                    l.seq = seq;
                    printf("\n[tb] lost: the answer to read %u of %s\n", l.nth, l.path.c_str());
                    return;
                }
                if (l.open && seq == l.seq) repeated = true;
            }
            if (repeated) { answer = 0x15; break; }
            unsigned n = at >= o.data.size() ? 0 : std::min<size_t>(std::min(want, kBlockBytes), o.data.size() - at);
            put16(p, h);
            put16(p, n);
            put32(p, at);
            if (n) append(p, &o.data[at], n);
            if (p.size() & 1) p.push_back(0);
            if (at + n >= o.data.size()) flags |= 8;      // EOF
            break;
        }
        default: status = 11;
    }

    Bytes u = {1, (uint8_t)answer};
    put16(u, flags);
    put16(u, session);
    put16(u, seq);
    put16(u, p.size());
    put16(u, status);
    append(u, p.data(), p.size());

    unsigned port = f[34] << 8 | f[35];
    sendUdp(f, kServerIp, &f[26], 9000, port, u);
    if (type == 0x01 && f[33] == 0xFF) sendUdp(f, kSecondIp, &f[26], 9000, port, u);
}

// A frame from the board, without its FCS
static void receive(const Bytes& f) {
    if (f.size() < 42) return;
    unsigned type = f[12] << 8 | f[13];
    if (type == 0x0806 && f[21] == 1 && !memcmp(&f[38], kServerIp, 4)) {       // ARP: who has us
        Bytes o;
        append(o, &f[6], 6);
        append(o, kServerMac, 6);
        const uint8_t head[10] = {0x08, 0x06, 0, 1, 0x08, 0, 6, 4, 0, 2};
        append(o, head, 10);
        append(o, kServerMac, 6);
        append(o, kServerIp, 4);
        append(o, &f[22], 10);
        sendFrame(o);
    } else if (type == 0x0800 && f[23] == 17 && (f[36] << 8 | f[37]) == 9000) {
        serve(f);
    } else if (type == 0x0800 && f[23] == 17 && (f[36] << 8 | f[37]) == 67) {
        dhcp(f);
    }
}

// ---------------------------------------------------------------------------
// The steps, and the design
// ---------------------------------------------------------------------------

enum Act { kType, kButton, kEnd };
struct Step { std::string after; Act act; std::string text; long within; };

int main(int argc, char** argv) {
    long divisor = 0, maxCycles = 60000000;
    std::vector<Step> steps;
    std::string after;
    long within = 0;                          // The next step's (0: no limit)
    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        auto next = [&]() -> std::string {
            if (i + 1 >= argc) { fprintf(stderr, "tb_particleman_net: %s needs a value\n", a.c_str()); exit(2); }
            return argv[++i];
        };
        if (a == "--divisor") divisor = atol(next().c_str());
        else if (a == "--cycles") maxCycles = atol(next().c_str());
        else if (a == "--root") root = next();
        else if (a == "--lose") {
            std::string v = next();
            size_t c = v.rfind(':');
            if (c == std::string::npos) { fprintf(stderr, "tb_particleman_net: --lose PATH:N\n"); exit(2); }
            losses.push_back({v.substr(0, c), (unsigned)atol(v.c_str() + c + 1), 0, false, false, 0});
        }
        else if (a == "--after") after = next();
        else if (a == "--within") within = atol(next().c_str());
        else if (a == "--type") {
            std::string v = next(), typed;
            for (size_t k = 0; k < v.size(); k++) {
                if (v[k] == '\\' && k + 1 < v.size() && v[k + 1] == 'n') { typed += '\r'; k++; }
                else typed += v[k];
            }
            steps.push_back({after, kType, typed, within});
            within = 0;
        }
        else if (a == "--button" || a == "--end") {
            steps.push_back({after, a == "--end" ? kEnd : kButton, "", within});
            within = 0;
        }
        else { fprintf(stderr, "tb_particleman_net: unknown option %s\n", a.c_str()); exit(2); }
    }
    if (divisor <= 0 || root.empty() || steps.empty()) {
        fprintf(stderr, "tb_particleman_net: --divisor, --root and steps are required\n");
        exit(2);
    }

    Verilated::commandArgs(argc, argv);
    Vparticleman_top* top = new Vparticleman_top;
    top->clk = 0;
    top->reset_n = 0;
    top->ftdi_rx_pin = 1;
    top->gpio_rx_pin = 1;
    top->mdio_in = 1;

    std::string text;                         // What the console has printed
    size_t step = 0, from = 0;
    long stepAt = 0;                          // When the last step's text came
    bool passed = false;
    long resetEnds = 4;
    std::deque<int> keys;                     // The serial line in, a cycle each
    std::deque<int> toBoard;                  // Nibbles
    long gap = 0;                             // Between frames
    std::vector<int> fromBoard;
    long txCount = -1, txIdle = 0;            // The serial line out, decoded
    int txByte = 0;

    for (; cycle < maxCycles && !passed; cycle++) {
        if (cycle == resetEnds) top->reset_n = 1;
        top->ftdi_rx_pin = keys.empty() ? 1 : keys.front();
        if (!keys.empty()) keys.pop_front();
        top->clk = 1;
        top->eval();
        top->mii_tx_clk = 1;
        top->mii_rx_clk = 1;
        top->eval();
        top->clk = 0;
        top->eval();

        // A frame from the board: its preamble (5s) and D dropped, then its FCS
        if (top->mii_tx_en) {
            fromBoard.push_back(top->mii_txd);
        } else if (!fromBoard.empty()) {
            size_t k = 0;
            while (k < fromBoard.size() && fromBoard[k] == 5) k++;
            Bytes f;
            for (k++; k + 1 < fromBoard.size(); k += 2) f.push_back(fromBoard[k] | fromBoard[k + 1] << 4);
            fromBoard.clear();
            if (f.size() > 4) {
                f.resize(f.size() - 4);
                receive(f);
            }
        }
        // One to it
        if (toBoard.empty()) {
            if (gap > 0) gap--;
            else if (!frames.empty() && frames.front().first <= cycle) {
                for (int i = 0; i < 15; i++) toBoard.push_back(5);
                toBoard.push_back(13);
                for (uint8_t b : frames.front().second) { toBoard.push_back(b & 15); toBoard.push_back(b >> 4); }
                frames.pop_front();
                gap = 24;
            }
        }
        top->mii_rx_dv = !toBoard.empty();
        top->mii_rxd = toBoard.empty() ? 0 : toBoard.front();
        if (!toBoard.empty()) toBoard.pop_front();
        top->mii_tx_clk = 0;
        top->mii_rx_clk = 0;
        top->eval();

        int tx = top->ftdi_tx_pin;
        if (txIdle < divisor * 2) {
            txIdle = (cycle > 4 && tx) ? txIdle + 1 : 0;
        } else if (txCount < 0) {
            if (tx == 0) { txCount = 0; txByte = 0; }
        } else {
            txCount++;
            long mid = divisor + divisor / 2;
            if (txCount >= mid && (txCount - mid) % divisor == 0) {
                long b = (txCount - mid) / divisor;
                if (b < 8) txByte |= tx << b;
                else {
                    putchar(txByte);
                    fflush(stdout);
                    text += (char)txByte;
                    txCount = -1;
                }
            }
        }

        if (step < steps.size() && keys.empty() && (cycle & 1023) == 0) {
            const Step& s = steps[step];
            size_t at = text.find(s.after, from);
            if (at == std::string::npos) continue;
            if (s.within > 0) {
                printf("\n[tb] \"%s\" after %ld cycles, at most %ld\n", s.after.c_str(), cycle - stepAt, s.within);
                if (cycle - stepAt > s.within) break;
            }
            from = at + s.after.size();
            step++;
            stepAt = cycle;
            if (s.act == kEnd) {
                passed = true;
            } else if (s.act == kButton) {
                printf("\n[tb] the button\n");
                top->reset_n = 0;
                resetEnds = cycle + 500;
                txCount = -1;
                txIdle = 0;
            } else {
                for (int k = 0; k < 3000; k++) keys.push_back(1);
                for (unsigned char c : s.text) {
                    for (long k = 0; k < divisor; k++) keys.push_back(0);
                    for (int b = 0; b < 8; b++)
                        for (long k = 0; k < divisor; k++) keys.push_back((c >> b) & 1);
                    for (long k = 0; k < divisor * 2 + 1500; k++) keys.push_back(1);
                }
            }
        }
    }
    for (const Loss& l : losses) {
        if (!l.lost) {
            printf("\n[tb] %s had only %u reads\n", l.path.c_str(), l.reads);
            passed = false;
        }
    }
    if (passed) printf("\n[tb] every step done, %ld cycles\n", cycle);
    else printf("\n[tb] stopped at %ld cycles, %ld after the step before, waiting for \"%s\"\n", cycle, cycle - stepAt,
                step < steps.size() ? steps[step].after.c_str() : "");
    top->final();
    delete top;
    return passed ? 0 : 1;
}
