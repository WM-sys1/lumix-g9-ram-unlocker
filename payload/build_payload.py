#!/usr/bin/env python3
"""Reproducible builder for Lumix DC-G9 (v2.7) volatile ARM Thumb-2 PAYLOAD.BIN.

Requires LLVM/Clang with ARMv7-A Thumb-2 backend (`clang`).
Usage:
    python3 payload/build_payload.py
"""
import struct
import subprocess
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
SRC = HERE / "script_runner.c"
OBJ = HERE / "script_runner.o"
OUT = HERE / "PAYLOAD.BIN"
PAYLOAD_ADDR = 0x06A71000


def extract_and_link_elf(obj_path: Path, load_addr: int) -> bytes:
    """Flatten .text.entry + .rodata* from relocatable ARM Thumb-2 ELF, resolving internal relocations."""
    data = obj_path.read_bytes()
    e_shoff, = struct.unpack_from("<I", data, 32)
    e_shentsize, e_shnum, e_shstrndx = struct.unpack_from("<HHH", data, 46)
    shdrs = [struct.unpack_from("<10I", data, e_shoff + i * e_shentsize) for i in range(e_shnum)]
    shstr_off = shdrs[e_shstrndx][4]

    def sh_name(idx: int) -> str:
        s = shstr_off + idx
        return data[s : data.index(b"\0", s)].decode()

    sh_by_name = {sh_name(sh[0]): (i, sh) for i, sh in enumerate(shdrs)}
    te_idx, te_sh = sh_by_name[".text.entry"]
    sec_base = {te_idx: 0}
    code = bytearray(data[te_sh[4] : te_sh[4] + te_sh[5]])

    for name, (idx, sh) in sh_by_name.items():
        if name.startswith(".rodata") or name.startswith(".data.rel.ro"):
            while len(code) & 3:
                code.append(0)
            sec_base[idx] = len(code)
            code.extend(data[sh[4] : sh[4] + sh[5]])

    _, sym_sh = sh_by_name[".symtab"]
    syms = [struct.unpack_from("<IIIBBH", data, off) for off in range(sym_sh[4], sym_sh[4] + sym_sh[5], 16)]

    for name, (_, rel_sh) in sh_by_name.items():
        if not name.startswith(".rel.") or name.startswith(".rel.ARM.exidx"):
            continue
        target_sec = rel_sh[7]
        if target_sec not in sec_base:
            continue
        t_off_base = sec_base[target_sec]
        for off in range(rel_sh[4], rel_sh[4] + rel_sh[5], 8):
            r_off, r_info = struct.unpack_from("<II", data, off)
            r_off += t_off_base
            r_type = r_info & 0xFF
            r_sym = r_info >> 8
            sym = syms[r_sym]
            assert sym[5] in sec_base, f"External symbol relocation not allowed: sym={sym}"
            sym_val = load_addr + sec_base[sym[5]] + sym[1]
            if r_type == 2:  # R_ARM_ABS32
                addend, = struct.unpack_from("<I", code, r_off)
                struct.pack_into("<I", code, r_off, (sym_val + addend) & 0xFFFFFFFF)
            elif r_type in (47, 48):  # R_ARM_THM_MOVW_ABS_NC / R_ARM_THM_MOVT_ABS
                hw1, hw2 = struct.unpack_from("<HH", code, r_off)
                S = (hw1 >> 10) & 1
                imm4 = hw1 & 0xF
                imm3 = (hw2 >> 12) & 0x7
                imm8 = hw2 & 0xFF
                addend = (imm4 << 12) | (S << 11) | (imm3 << 8) | imm8
                if addend & 0x8000:
                    addend -= 0x10000
                val = (sym_val + addend) & 0xFFFFFFFF
                imm16 = (val & 0xFFFF) if r_type == 47 else ((val >> 16) & 0xFFFF)
                hw1 = (hw1 & 0xFBF0) | (((imm16 >> 11) & 1) << 10) | ((imm16 >> 12) & 0xF)
                hw2 = (hw2 & 0x8F00) | (((imm16 >> 8) & 0x7) << 12) | (imm16 & 0xFF)
                struct.pack_into("<HH", code, r_off, hw1, hw2)
            elif r_type == 10:  # R_ARM_THM_CALL (BL.W)
                pc = load_addr + r_off + 4
                target = sym_val & ~1
                delta = target - pc
                imm25 = delta & 0x1FFFFFF
                S = (imm25 >> 24) & 1
                I1 = (imm25 >> 23) & 1
                I2 = (imm25 >> 22) & 1
                imm10 = (imm25 >> 12) & 0x3FF
                imm11 = (imm25 >> 1) & 0x7FF
                J1 = (1 - I1) ^ S
                J2 = (1 - I2) ^ S
                hw1 = 0xF000 | (S << 10) | imm10
                hw2 = 0xD000 | (J1 << 13) | (J2 << 11) | imm11
                struct.pack_into("<HH", code, r_off, hw1, hw2)
            else:
                raise RuntimeError(f"Unsupported reloc type {r_type} at 0x{r_off:x}")

    if len(code) % 4:
        code += b"\x00" * (4 - len(code) % 4)
    return bytes(code)


def main() -> None:
    cmd = [
        "clang", "-target", "armv7a-none-eabi", "-mthumb", "-mcpu=cortex-a7",
        "-mfloat-abi=soft", "-Os", "-fno-builtin", "-fno-stack-protector",
        "-fno-unwind-tables", "-fno-asynchronous-unwind-tables", "-ffreestanding",
        "-c", str(SRC), "-o", str(OBJ),
    ]
    subprocess.run(cmd, check=True)
    body = extract_and_link_elf(OBJ, PAYLOAD_ADDR)
    crc = zlib.crc32(body) & 0xFFFFFFFF
    payload = struct.pack("<4I", 0x444C3947, 1, len(body), crc) + body
    OUT.write_bytes(payload)
    print(f"Built {OUT.name}: body={len(body)} bytes, total={len(payload)} bytes, CRC32=0x{crc:08x}")

    ram_src = HERE / "ram_exec_stub.c"
    if ram_src.exists():
        ram_obj = HERE / "ram_exec_stub.o"
        ram_out = HERE / "g9_ram_exec_stub.bin"
        subprocess.run([
            "clang", "-target", "armv7a-none-eabi", "-mthumb", "-mcpu=cortex-a7",
            "-mfloat-abi=soft", "-Os", "-fno-builtin", "-fno-stack-protector",
            "-fno-unwind-tables", "-fno-asynchronous-unwind-tables", "-ffreestanding",
            "-c", str(ram_src), "-o", str(ram_obj),
        ], check=True)
        stub_c = extract_and_link_elf(ram_obj, 0x06A70020)
        # Capstone-verified 32-byte 1-shot AVIO_FB_PUBLISH trampoline @ 0x06A70000
        tramp = struct.pack(
            "<HHHHHHHHHHHHII",
            0xE92D, 0x500F,  # push.w {r0-r3, ip, lr}
            0xF8DF, 0xC010,  # ldr.w ip, [pc, #16] -> 0x06A70018
            0x47E0,          # blx ip
            0xE8BD, 0x500F,  # pop.w {r0-r3, ip, lr}
            0xB570,          # push {r4, r5, r6, lr} (orig @ 0x06418BB0)
            0x0004,          # movs r4, r0           (orig @ 0x06418BB2)
            0xF5A8, 0xB5CF,  # b.w #0x06418BB4
            0xBF00,          # nop (align 0x06A70018)
            0x06A70021,      # ram_auto_exec_c | 1 (Thumb)
            0x00000000,      # pad to 0x06A70020
        )
        assert len(tramp) == 0x20
        stub_body = tramp + stub_c
        ram_out.write_bytes(stub_body)
        print(f"Built {ram_out.name}: {len(stub_body)} bytes (32B trampoline + {len(stub_c)}B C)")


if __name__ == "__main__":
    main()
