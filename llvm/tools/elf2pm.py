#!/usr/bin/env python3
"""Convert a linked Particle ELF32 (or flat binary) into a ParticleMan PART image.

Reuses constants and checksum helpers from firmware/particleman/image/pm_image.py.
"""

import argparse
import pathlib
import struct
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "firmware" / "particleman" / "image"))
import pm_image  # noqa: E402

C = pm_image.C
HEADER_BYTES = C["PmImageHeaderBytes"]


def read_elf32_image(data: bytes) -> tuple[bytes, int, int, int]:
    """Extract loadable segments from a little-endian ELF32 file.

    Returns (image_bytes, load_addr, entry_addr, bss_bytes).
    """
    if len(data) < 52 or data[:4] != b"\x7fELF":
        raise SystemExit("elf2pm: input is not an ELF file")
    ei_class, ei_data = data[4], data[5]
    if ei_class != 1 or ei_data != 1:
        raise SystemExit("elf2pm: expected 32-bit little-endian ELF")

    e_entry, e_phoff = struct.unpack_from("<II", data, 24)
    e_phentsize, e_phnum = struct.unpack_from("<HH", data, 42)

    segs = []
    min_addr = None
    max_file_end = 0
    max_mem_end = 0

    for i in range(e_phnum):
        off = e_phoff + i * e_phentsize
        p_type, p_offset, p_vaddr, _p_paddr, p_filesz, p_memsz = struct.unpack_from(
            "<IIIIII", data, off
        )
        if p_type != 1 or p_memsz == 0:  # PT_LOAD
            continue
        if min_addr is None or p_vaddr < min_addr:
            min_addr = p_vaddr
        max_file_end = max(max_file_end, p_vaddr + p_filesz)
        max_mem_end = max(max_mem_end, p_vaddr + p_memsz)
        segs.append((p_vaddr, data[p_offset : p_offset + p_filesz]))

    if min_addr is None:
        raise SystemExit("elf2pm: ELF has no PT_LOAD segments")

    img_size = (max_file_end - min_addr + 3) & ~3
    buf = bytearray(img_size)
    for vaddr, payload in segs:
        rel = vaddr - min_addr
        buf[rel : rel + len(payload)] = payload

    bss_bytes = max(0, (max_mem_end - max_file_end + 3) & ~3)
    return bytes(buf), min_addr, e_entry, bss_bytes


def seal_header(buf: bytearray, load_addr: int, entry_addr: int, bss_bytes: int, stack_bytes: int) -> None:
    """Populate PmImageHeader fields and compute both Sum32 checksums."""
    size = len(buf)
    entry_off = entry_addr - load_addr
    disp = (entry_off - 4) // 2

    struct.pack_into("<I", buf, C["PmImageMagicOffset"], C["PmImageMagic"])
    # EntryBranch at +4: 2-word BRA disp16 (opcode 0xCC, little-endian).
    struct.pack_into("<HH", buf, C["PmImageEntryBranchOffset"], 0xCC00, disp & 0xFFFF)
    struct.pack_into("<H", buf, C["PmImageFormatVersionOffset"], C["PmImageFormatVersion"])
    struct.pack_into("<H", buf, C["PmImageKindOffset"], C["PmKindProgram"])
    struct.pack_into("<I", buf, C["PmImageCapsRequiredOffset"], 0)
    struct.pack_into("<H", buf, C["PmImageAbiVersionOffset"], C["PmAbiVersion"])
    struct.pack_into("<H", buf, C["PmImageFlagsOffset"], 0)
    struct.pack_into("<I", buf, C["PmImageSizeOffset"], size)
    struct.pack_into("<I", buf, C["PmImageBssBytesOffset"], bss_bytes)
    struct.pack_into("<I", buf, C["PmImageStackBytesOffset"], stack_bytes)
    struct.pack_into("<I", buf, C["PmImageLoadAddressOffset"], load_addr)
    struct.pack_into("<I", buf, C["PmImageEntryOffset"], entry_off)

    hdr_ck_off = C["PmImageHeaderChecksumOffset"]
    file_ck_off = C["PmImageFileChecksumOffset"]
    struct.pack_into("<II", buf, hdr_ck_off, 0, 0)

    hdr_ck = pm_image.sum32(buf, 0, HEADER_BYTES, {hdr_ck_off, file_ck_off})
    file_ck = pm_image.sum32(buf, 0, size, {hdr_ck_off, file_ck_off})
    struct.pack_into("<II", buf, hdr_ck_off, hdr_ck, file_ck)


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description="Convert Particle ELF32 to ParticleMan PART image.")
    ap.add_argument("input", help="Input ELF32 file")
    ap.add_argument("-o", "--output", required=True, help="Output .prg image path")
    ap.add_argument("--stack-bytes", type=int, default=4096, help="Stack bytes recorded in header")
    ap.add_argument("--symbols", help="Optional symbol file (reserved for PmSectionKindNames)")
    args = ap.parse_args(argv)

    raw = pathlib.Path(args.input).read_bytes()
    img, load_addr, entry_addr, bss_bytes = read_elf32_image(raw)
    if len(img) < HEADER_BYTES:
        raise SystemExit(f"elf2pm: image smaller than PmImageHeader ({HEADER_BYTES} bytes)")

    buf = bytearray(img)
    seal_header(buf, load_addr, entry_addr, bss_bytes, args.stack_bytes)
    pathlib.Path(args.output).write_bytes(buf)
    print(f"elf2pm: wrote {args.output} ({len(buf)} bytes, bss={bss_bytes}, load=0x{load_addr:08x}, entry=0x{entry_addr:08x})")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
