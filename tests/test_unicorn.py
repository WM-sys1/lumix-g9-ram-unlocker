#!/usr/bin/env python3
"""Offline ARM Cortex-A7 (Thumb-2) Unicorn verification suite for Lumix DC-G9 v2.7 payload.

No copyrighted Panasonic firmware binaries are shipped in this repository.
To run offline emulation tests, point G9_FIRMWARE_DIR to a directory containing your
own extracted DC-G9 v2.7 components (`program.bin`, `postboot1.bin`, `postboot2.bin`):

    G9_FIRMWARE_DIR=/path/to/g9_v27_components python3 tests/test_unicorn.py
"""
import os
import struct
import sys
import zlib
from pathlib import Path

import unicorn as uc
from unicorn import arm_const as arm

ROOT = Path(__file__).resolve().parent.parent
PAYLOAD_DIR = ROOT / "payload"
sys.path.insert(0, str(PAYLOAD_DIR))
from build_payload import extract_and_link_elf  # noqa: E402

fw_env = os.environ.get("G9_FIRMWARE_DIR")
if not fw_env:
    print("Set G9_FIRMWARE_DIR to your extracted DC-G9 v2.7 components directory (program.bin, postboot1.bin, postboot2.bin).")
    sys.exit(2)
COMP_DIR = Path(fw_env)

BASE = 0x060A0000
HOOK_ADDR = 0x0656BC12
STUB_ADDR = 0x06A70000
STATUS_ADDR = 0x06A70F00
PAYLOAD_ADDR = 0x06A71000
FSM_DISPATCH = 0x063F2482

stub_bytes = (PAYLOAD_DIR / "g9_loader_stub.bin").read_bytes()
runner_payload = (PAYLOAD_DIR / "PAYLOAD.BIN").read_bytes()
magic, ver, body_len, body_crc = struct.unpack_from("<4I", runner_payload, 0)
assert magic == 0x444C3947 and (zlib.crc32(runner_payload[16:]) & 0xFFFFFFFF) == body_crc
print(f"Loaded PAYLOAD.BIN: body={body_len} bytes, total={len(runner_payload)} bytes, CRC32=0x{body_crc:08x}")

RAW = b"".join(
    (COMP_DIR / f"{n}.bin").read_bytes()
    for n in ("program", "postboot1", "postboot2", "postboot3", "postboot4", "postboot5")
    if (COMP_DIR / f"{n}.bin").exists()
)
HOOK_BYTES = struct.pack("<HH", 0xF104, 0xB1F5)
SCRATCH, STACK, STOP = 0x20000000, 0x20010000, 0x2001F000

m = uc.Uc(uc.UC_ARCH_ARM, uc.UC_MODE_THUMB)
m.ctl_set_cpu_model(arm.UC_CPU_ARM_CORTEX_A7)
m.mem_map(BASE, len(RAW))
m.mem_write(BASE, RAW)
m.mem_map(0x081A0000, 0x40000)
m.mem_write(0x081A0000, RAW[0x06A3AA94 - BASE : 0x06A3AA94 - BASE + 0x34EE4])
m.mem_map(0x08400000, 0x10000)
m.mem_map(0x86A70000, 0x10000)
m.mem_map(SCRATCH, 0x20000)

m.mem_write(STUB_ADDR, stub_bytes)
m.mem_write(HOOK_ADDR, HOOK_BYTES)
m.mem_write(0x06140000, struct.pack("<H", 0))
m.mem_write(0x081B6254, struct.pack("<I", 1))

files = {
    r"\PRIVATE\G9_MOD\PAYLOAD.BIN": runner_payload,
    r"\PRIVATE\G9_MOD\SCRIPT.TXT": b"vlog on\nnolimit on\nbtnhook on\ntrigger_key 0x0f\nlog on\n",
}
fds = {}
next_fd = [0x100]
fsm_reached, avio_reached, auto_dispatches, wifi_reached, lut_calls, va_calls = [], [], [], [], [], []


def on_api(m, addr, size, _):
    r0, r1, r2, r3 = (m.reg_read(getattr(arm, f"UC_ARM_REG_R{i}")) for i in range(4))
    if addr == 0x063C7484:
        m.mem_write(r1, struct.pack("<I", 0x1111))
        m.reg_write(arm.UC_ARM_REG_R0, 0 if r0 == 0 else 0xA401)
    elif addr == 0x063C665A:
        p = bytes(m.mem_read(r1, 64)).split(b"\0")[0].decode("ascii")
        files[p] = b""
        m.reg_write(arm.UC_ARM_REG_R0, 0)
    elif addr == 0x063C604E:
        p = bytes(m.mem_read(r2, 64)).split(b"\0")[0].decode("ascii")
        if p in files:
            fd = next_fd[0]; next_fd[0] += 1
            fds[fd] = [p, bytearray(files[p]), 0]
            m.mem_write(r1, struct.pack("<I", fd))
            m.reg_write(arm.UC_ARM_REG_R0, 0)
        else:
            m.reg_write(arm.UC_ARM_REG_R0, 0xA405)
    elif addr == 0x063C6276:
        p, buf, pos = fds[r0]
        chunk = bytes(buf[pos : pos + r2])
        m.mem_write(r1, chunk)
        fds[r0][2] += len(chunk)
        m.mem_write(r3, struct.pack("<I", len(chunk)))
        m.reg_write(arm.UC_ARM_REG_R0, 0)
    elif addr == 0x063C6338:
        p, _, _ = fds[r0]
        chunk = bytes(m.mem_read(r1, r2))
        fds[r0][1] = bytearray(chunk)
        files[p] = chunk
        m.mem_write(r3, struct.pack("<I", len(chunk)))
        m.reg_write(arm.UC_ARM_REG_R0, 0)
    elif addr == 0x063C6184:
        del fds[r0]
        m.reg_write(arm.UC_ARM_REG_R0, 0)
    elif addr in (0x064168A4, 0x0641698E, 0x064F7942):
        pass
    elif addr == 0x063F299C:
        auto_dispatches.append((r0, r1, r2))
    elif addr == 0x063F2486:
        fsm_reached.append((r0, r1, r2))
        sp = m.reg_read(arm.UC_ARM_REG_SP)
        regs = struct.unpack("<6I", m.mem_read(sp, 24))
        m.reg_write(arm.UC_ARM_REG_SP, sp + 24)
        m.reg_write(arm.UC_ARM_REG_PC, regs[5])
        return
    elif addr == 0x06418BB4:
        r4 = m.reg_read(arm.UC_ARM_REG_R4)
        z_flag = (m.reg_read(arm.UC_ARM_REG_CPSR) >> 30) & 1
        avio_reached.append((r4, z_flag))
        sp = m.reg_read(arm.UC_ARM_REG_SP)
        regs = struct.unpack("<4I", m.mem_read(sp, 16))
        m.reg_write(arm.UC_ARM_REG_SP, sp + 16)
        m.reg_write(arm.UC_ARM_REG_PC, regs[3])
        return
    elif addr == 0x064CAEA0:
        lut_calls.append((r0, r1, r2))
        m.reg_write(arm.UC_ARM_REG_R0, 1)
    elif addr == 0x063F47A8:
        va_calls.append((r0, r1, r2))
        m.mem_write(0x081C002D, bytes([1 if r1 else 0, r0 & 0xFF]))
    elif addr == 0x064BFE20:
        pass
    elif addr == 0x077C5FC0:
        # Reached real Netmw_set_wlv_accctrl body after our trampoline + original push.w {r4-r11, lr}
        name = bytes(m.mem_read(r0 + 0x77, 32)).split(b"\0")[0].decode("ascii", errors="replace")
        wifi_reached.append((r0, name))
        sp = m.reg_read(arm.UC_ARM_REG_SP)
        regs = struct.unpack("<9I", m.mem_read(sp, 36))
        m.reg_write(arm.UC_ARM_REG_SP, sp + 36)
        m.reg_write(arm.UC_ARM_REG_PC, regs[8])
        return
    m.reg_write(arm.UC_ARM_REG_PC, m.reg_read(arm.UC_ARM_REG_LR))


for a in (0x063C7484, 0x063C665A, 0x063C604E, 0x063C6276, 0x063C6338, 0x063C6184,
          0x064168A4, 0x0641698E, 0x064F7942, 0x063F299C, 0x063F2486, 0x06418BB4,
          0x064CAEA0, 0x063F47A8, 0x064BFE20, 0x077C5FC0):
    m.hook_add(uc.UC_HOOK_CODE, on_api, begin=a, end=a)

# 1. Initial loader + SCRIPT.TXT execution
m.reg_write(arm.UC_ARM_REG_CPSR, 0x30)
m.reg_write(arm.UC_ARM_REG_R0, SCRATCH + 0x1000)
m.reg_write(arm.UC_ARM_REG_SP, STACK)
m.reg_write(arm.UC_ARM_REG_LR, STOP | 1)
m.emu_start(HOOK_ADDR | 1, STOP, timeout=3000000, count=5000000)
assert m.reg_read(arm.UC_ARM_REG_PC) == STOP and m.reg_read(arm.UC_ARM_REG_SP) == STACK
st = struct.unpack("<4I", m.mem_read(STATUS_ADDR, 16))
assert st[0] == 0x69000007 and st[1] == 0x00050000 and st[2] == 0x53435250
print("1. INITIAL SCRIPT.TXT RUN PASSED")

# 2. OSD Guides + 2-Page Magic Menu + Tier 3 Automation (T-LAPSE, BULB, F-STACK, F-PULL, AUTO-STK)
AVIO_FB_PUBLISH = 0x06418BB0
REQ_ADDR = SCRATCH + 0x2000
CLOCK_1HZ = 0x081CE308
AUTO_STATE = 0x06A70EA0
m.mem_write(0x081B6218, struct.pack("<H", 0x1001))
m.mem_write(AVIO_FB_PUBLISH, struct.pack("<HH", 0xB570, 0x0004))
m.mem_map(0x8C9D9000, 0x00A00000)

files[r"\PRIVATE\G9_MOD\SCRIPT.TXT"] = b"vlog on\nguide 239\nhide_in_menu on\nmagicmenu on\n"
m.reg_write(arm.UC_ARM_REG_SP, STACK)
m.reg_write(arm.UC_ARM_REG_LR, STOP | 1)
m.reg_write(arm.UC_ARM_REG_R0, 0x06A70F40)
m.emu_start(PAYLOAD_ADDR | 1, STOP, count=500000)


def flip_osd(t_sec: int) -> None:
    m.mem_write(CLOCK_1HZ, struct.pack("<I", t_sec))
    m.mem_write(REQ_ADDR, struct.pack("<4I", 0, 6, 0x0C9D9800, 0x0C9D9800))
    m.reg_write(arm.UC_ARM_REG_SP, STACK)
    m.reg_write(arm.UC_ARM_REG_LR, STOP | 1)
    m.reg_write(arm.UC_ARM_REG_R0, REQ_ADDR)
    m.emu_start(AVIO_FB_PUBLISH | 1, STOP, count=500000)
    assert m.reg_read(arm.UC_ARM_REG_PC) == STOP and m.reg_read(arm.UC_ARM_REG_SP) == STACK


flip_osd(100)
assert struct.unpack("<I", m.mem_read(0x8C9D9800 + (89 * 1280 + 360) * 4, 4))[0] != 0
print("2. LIVE-VIEW OSD FRAME GUIDES PASSED")

# Verify Tier 3 Automations are gated OFF by default, and run cleanly when opted in (enabled=1)
m.mem_write(AUTO_STATE, struct.pack("<10I", 5, 1, 0, 0, 0, 0, 7, 1, 0, 0))
auto_dispatches.clear()
for t in range(1, 30):
    flip_osd(t)
assert len(auto_dispatches) == 0, f"Automations should be gated OFF by default: {auto_dispatches}"
m.mem_write(AUTO_STATE, struct.pack("<10I", 5, 1, 0, 0, 0, 0, 7, 1, 0, 1))
auto_dispatches.clear()
for t in range(1, 420):
    flip_osd(t)
assert [k for (_, k, _) in auto_dispatches] == [0x60, 0x08, 0x05, 0x15, 0x07, 0x03, 0x07]
print("3. TIER 3 OPT-IN AUTOMATION GATE + AUTO-STK PASSED")

# 4. Wi-Fi Live View HD Boost + iPhone Magic Menu Bridge (Netmw_set_wlv_accctrl @ 0x077C5FBC)
if (COMP_DIR / "postboot5.bin").exists():
    WIFI_ACCCTRL = 0x077C5FBC
    WIFI_REQ = SCRATCH + 0x3000

    def call_wifi_accctrl(name_str: str) -> str:
        wifi_reached.clear()
        m.mem_write(WIFI_REQ, b"\x00" * 0x100)
        m.mem_write(WIFI_REQ + 0x77, name_str.encode("ascii") + b"\x00")
        m.reg_write(arm.UC_ARM_REG_SP, STACK)
        m.reg_write(arm.UC_ARM_REG_LR, STOP | 1)
        m.reg_write(arm.UC_ARM_REG_R0, WIFI_REQ)
        m.emu_start(WIFI_ACCCTRL | 1, STOP, count=500000)
        assert m.reg_read(arm.UC_ARM_REG_PC) == STOP and m.reg_read(arm.UC_ARM_REG_SP) == STACK
        assert len(wifi_reached) == 1
        return wifi_reached[0][1]

    # Normal passthrough leaves client name untouched
    assert call_wifi_accctrl("LumixG9Monitor") == "LumixG9Monitor"

    # Toggle V-Log L (was 1 from test 2 -> becomes 0 -> becomes 1)
    assert call_wifi_accctrl("G9M:VLOG") == "G9Monitor"
    assert struct.unpack("<H", m.mem_read(0x06140000, 2))[0] == 0
    assert call_wifi_accctrl("G9M:VLOG") == "G9Monitor"
    assert struct.unpack("<H", m.mem_read(0x06140000, 2))[0] == 1

    # 4K60 Bitrate -> 220 Mbps
    assert call_wifi_accctrl("G9M:BR60:220") == "G9Monitor"
    assert struct.unpack("<I", m.mem_read(0x0674DC78, 4))[0] == 220_000_000
    assert struct.unpack("<I", m.mem_read(0x0674D87C, 4))[0] == 220_000_000

    # Wi-Fi Live View HD Boost: 540p -> 720p -> VGA
    assert call_wifi_accctrl("G9M:WHD:1") == "G9Monitor"
    assert struct.unpack("<2I", m.mem_read(0x073FA074, 8)) == (960, 540)
    assert struct.unpack("<2I", m.mem_read(0x073FA04C, 8)) == (800, 600)
    assert call_wifi_accctrl("G9M:WHD:2") == "G9Monitor"
    assert struct.unpack("<2I", m.mem_read(0x073FA074, 8)) == (1280, 720)
    assert struct.unpack("<2I", m.mem_read(0x073FA04C, 8)) == (960, 720)
    assert call_wifi_accctrl("G9M:WHD:0") == "G9Monitor"
    assert struct.unpack("<2I", m.mem_read(0x073FA074, 8)) == (640, 360)

    # Frame Guide + Tier 3 Automation START / STOP
    assert call_wifi_accctrl("G9M:GUIDE:3") == "G9Monitor"
    assert struct.unpack("<I", m.mem_read(0x06A70E40 + 8, 4))[0] == 3
    assert call_wifi_accctrl("G9M:AUTO:3:2:1") == "G9Monitor"
    au_vals = struct.unpack("<9I", m.mem_read(AUTO_STATE, 36))
    assert au_vals[0] == 3 and au_vals[1] == 1 and au_vals[2] == 2 and au_vals[3] == 1 and au_vals[6] == 10
    assert call_wifi_accctrl("G9M:STOP") == "G9Monitor"
    assert struct.unpack("<I", m.mem_read(AUTO_STATE + 4, 4))[0] == 0
    print("4. WIFI HD BOOST & IPHONE MAGIC MENU BRIDGE PASSED")

# 5. All-Mode Hardware 3D LUT View Assist Unlock (0x063F47F6: 0xE013 -> 0xE02F)
LUT_ALLMODE = 0x063F47F6
assert struct.unpack("<H", m.mem_read(LUT_ALLMODE, 2))[0] == 0xE013
files[r"\PRIVATE\G9_MOD\SCRIPT.TXT"] = b"lut_all on\n"
m.reg_write(arm.UC_ARM_REG_SP, STACK)
m.reg_write(arm.UC_ARM_REG_LR, STOP | 1)
m.reg_write(arm.UC_ARM_REG_R0, 0x06A70F40)
m.emu_start(PAYLOAD_ADDR | 1, STOP, count=500000)
assert m.reg_read(arm.UC_ARM_REG_R0) == 0x00010000
assert struct.unpack("<H", m.mem_read(LUT_ALLMODE, 2))[0] == 0xE02F
files[r"\PRIVATE\G9_MOD\SCRIPT.TXT"] = b"lut_all off\n"
m.reg_write(arm.UC_ARM_REG_SP, STACK)
m.reg_write(arm.UC_ARM_REG_LR, STOP | 1)
m.reg_write(arm.UC_ARM_REG_R0, 0x06A70F40)
m.emu_start(PAYLOAD_ADDR | 1, STOP, count=500000)
assert m.reg_read(arm.UC_ARM_REG_R0) == 0x00010000
assert struct.unpack("<H", m.mem_read(LUT_ALLMODE, 2))[0] == 0xE013
print("5. ALL-MODE HARDWARE 3D LUT VIEW ASSIST UNLOCK PASSED")

# 6. Zero-SD-Card + Zero-Tap Auto-Run Mode (1-shot AVIO_FB_PUBLISH @ 0x06418BB0 -> 0x06A70000!)
ram_stub = (PAYLOAD_DIR / "g9_ram_exec_stub.bin").read_bytes()
files.clear()  # Completely empty SD card!
m.mem_write(STUB_ADDR, ram_stub)
m.ctl_remove_cache(STUB_ADDR, STUB_ADDR + 0x400)
m.mem_write(PAYLOAD_ADDR, runner_payload[16:])
m.ctl_remove_cache(PAYLOAD_ADDR, PAYLOAD_ADDR + len(runner_payload))
ram_script = b"vlog on\nlut_all on\nmagicmenu on\n"
m.mem_write(0x06A80000, ram_script + b"\x00")
m.mem_write(0x06A7FFE0, struct.pack("<2I", 0x52414D53, len(ram_script)))
m.mem_write(0x06140000, struct.pack("<H", 0))
m.mem_write(STATUS_ADDR, struct.pack("<4I", 0, 0, 0, 0))
# Atomic 32-bit write of 1-shot B.W #0x06A70000 at AVIO_FB_PUBLISH (0x06418BB0)
m.mem_write(AVIO_FB_PUBLISH, struct.pack("<I", 0xB226F257))
m.ctl_remove_cache(AVIO_FB_PUBLISH, AVIO_FB_PUBLISH + 8)
avio_reached.clear()
flip_osd(600)  # Simulates the very next LCD refresh (~16ms after USB write)!
assert len(avio_reached) == 1 and avio_reached[0] == (REQ_ADDR, 0)
st6 = struct.unpack("<4I", m.mem_read(STATUS_ADDR, 16))
assert st6[0] == 0x69000007 and st6[1] == 0x00030000 and st6[2] == 0x53435250, f"st6={[hex(x) for x in st6]}"
assert struct.unpack("<H", m.mem_read(0x06140000, 2))[0] == 1
assert struct.unpack("<H", m.mem_read(LUT_ALLMODE, 2))[0] == 0xE02F
# Verify AVIO_FB_PUBLISH was restored and then seamlessly hooked by magicmenu's permanent OSD hook!
assert struct.unpack("<I", m.mem_read(AVIO_FB_PUBLISH, 4))[0] == 0xB646F257
m.ctl_remove_cache(AVIO_FB_PUBLISH, AVIO_FB_PUBLISH + 8)
# Next LCD refresh runs permanent OSD hook without re-running 1-shot!
m.mem_write(STATUS_ADDR, struct.pack("<I", 0xDEADBEEF))
flip_osd(601)
assert struct.unpack("<I", m.mem_read(STATUS_ADDR, 4))[0] == 0xDEADBEEF
print(f"6. ZERO-SD-CARD + ZERO-TAP AUTO-RUN PASSED (stub={len(ram_stub)} bytes)")

# 7. Direct-to-RAM Custom LUT Injection (RLUT @ 0x06A88000 -> AVIO_ReadLUTFile + set_vlog_view_assist)
lut_calls.clear()
va_calls.clear()
vlt_sample = b"#Panasonic VLT File\r\nLUT_3D_SIZE 9\r\n" + (b"0 0 0\r\n" * 10)
m.mem_write(0x06A88010, vlt_sample + b"\x00")
m.mem_write(0x06A88000, struct.pack("<3I", 0x524C5554, 1, len(vlt_sample)))
m.mem_write(LUT_ALLMODE, struct.pack("<H", 0xE013))
m.mem_write(AVIO_FB_PUBLISH, struct.pack("<I", 0xB226F257))
m.ctl_remove_cache(AVIO_FB_PUBLISH, AVIO_FB_PUBLISH + 8)
flip_osd(610)
assert lut_calls == [(1, 0x06A88010, len(vlt_sample))], f"lut_calls={lut_calls}"
assert va_calls == [(1, 1, 1)], f"va_calls={va_calls}"
assert struct.unpack("<H", m.mem_read(LUT_ALLMODE, 2))[0] == 0xE02F
assert struct.unpack("<I", m.mem_read(0x06A88000, 4))[0] == 0  # consumed once!
assert bytes(m.mem_read(0x084034E4, 3)) == b"\x01\x01\x01"     # menu lut_id=1, lcd_en=1, hdmi_en=1
# Simulate Photo Style switch clearing live ViewAssist -> next OSD frame self-heals immediately!
va_calls.clear()
m.mem_write(0x081C002D, b"\x00\x00")
m.ctl_remove_cache(AVIO_FB_PUBLISH, AVIO_FB_PUBLISH + 8)
flip_osd(611)
assert va_calls == [(1, 1, 1)], f"self-heal va_calls={va_calls}"
print("7. DIRECT-TO-RAM CUSTOM LUT INJECTION + PHOTO-STYLE PERSISTENCE PASSED")

print("ALL OFFLINE CORTEX-A7 VERIFICATION TESTS PASSED!")
