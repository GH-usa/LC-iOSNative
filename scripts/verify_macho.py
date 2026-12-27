#!/usr/bin/env python3
"""校验 LC-iOSNative 产物是可被 LiveContainer 注入的 arm64 iOS dylib。

检查项：
  - Mach-O 64 位（magic 0xFEEDFACF，小端）
  - CPU 为 arm64（CPU_TYPE_ARM64 = 0x0100000C）
  - filetype 为 MH_DYLIB（6）
  - LC_BUILD_VERSION（0x32）平台为 iOS（2）且 minos <= 16.0，
    或旧式 LC_VERSION_MIN_IPHONEOS（0x25）版本 <= 16.0
  - 不含 LC_RPATH（0x8000001c）：LC 签名时自己加，预置重复会导致 dlopen 失败

用法：python3 scripts/verify_macho.py <path-to-dylib>
全部通过退出 0，任一项不满足打印原因并退出 1。
"""

import struct
import sys

MH_MAGIC_64 = 0xFEEDFACF
CPU_TYPE_ARM64 = 0x0100000C
MH_DYLIB = 6
LC_BUILD_VERSION = 0x32
LC_VERSION_MIN_IPHONEOS = 0x25
LC_RPATH = 0x8000001C
LC_ID_DYLIB = 0x0D
PLATFORM_IOS = 2
MAX_MINOS = (16, 0, 0)

LC_NAMES = {
    0x01: "LC_SEGMENT",
    0x02: "LC_SYMTAB",
    0x0B: "LC_DYSYMTAB",
    0x0C: "LC_LOAD_DYLIB",
    0x0D: "LC_ID_DYLIB",
    0x0E: "LC_LOAD_DYLINKER",
    0x18: "LC_LOAD_WEAK_DYLIB",
    0x19: "LC_SEGMENT_64",
    0x1B: "LC_UUID",
    0x1D: "LC_CODE_SIGNATURE",
    0x1E: "LC_SEGMENT_SPLIT_INFO",
    0x1F: "LC_REEXPORT_DYLIB",
    0x21: "LC_ENCRYPTION_INFO",
    0x22: "LC_DYLD_INFO",
    0x24: "LC_VERSION_MIN_MACOSX",
    0x25: "LC_VERSION_MIN_IPHONEOS",
    0x26: "LC_FUNCTION_STARTS",
    0x29: "LC_DATA_IN_CODE",
    0x2A: "LC_SOURCE_VERSION",
    0x2B: "LC_DYLIB_CODE_SIGN_DRS",
    0x2C: "LC_ENCRYPTION_INFO_64",
    0x2D: "LC_LINKER_OPTION",
    0x2E: "LC_LINKER_OPTIMIZATION_HINT",
    0x32: "LC_BUILD_VERSION",
    0x80000018: "LC_LOAD_WEAK_DYLIB",
    0x8000001C: "LC_RPATH",
    0x8000001F: "LC_REEXPORT_DYLIB",
    0x80000022: "LC_DYLD_INFO_ONLY",
    0x80000023: "LC_LOAD_UPWARD_DYLIB",
    0x80000027: "LC_DYLD_ENVIRONMENT",
    0x80000028: "LC_MAIN",
    0x80000033: "LC_DYLD_EXPORTS_TRIE",
    0x80000034: "LC_DYLD_CHAINED_FIXUPS",
}


def decode_version(value):
    """Mach-O 版本号编码：major << 16 | minor << 8 | patch。"""
    return (value >> 16) & 0xFFFF, (value >> 8) & 0xFF, value & 0xFF


def format_version(triple):
    return ".".join(str(part) for part in triple)


def main(argv):
    if len(argv) != 2:
        print("usage: verify_macho.py <path-to-dylib>", file=sys.stderr)
        return 2
    path = argv[1]
    try:
        with open(path, "rb") as fh:
            data = fh.read()
    except OSError as exc:
        print(f"FAIL: cannot read {path}: {exc}", file=sys.stderr)
        return 1

    errors = []

    if len(data) < 32:
        print(f"FAIL: {path} too small ({len(data)} bytes) for a Mach-O 64 header",
              file=sys.stderr)
        return 1

    magic, cputype, cpusubtype, filetype, ncmds, sizeofcmds, flags, _reserved = \
        struct.unpack_from("<8I", data, 0)

    print(f"file: {path} ({len(data)} bytes)")
    print(f"header: magic=0x{magic:08X} cputype=0x{cputype:08X} "
          f"cpusubtype=0x{cpusubtype:08X} filetype={filetype} "
          f"ncmds={ncmds} sizeofcmds={sizeofcmds} flags=0x{flags:X}")

    if magic != MH_MAGIC_64:
        errors.append(f"magic 0x{magic:08X} != MH_MAGIC_64 0x{MH_MAGIC_64:08X} "
                      "(not a thin 64-bit Mach-O; fat/simulator builds are rejected)")
    if cputype != CPU_TYPE_ARM64:
        errors.append(f"cputype 0x{cputype:08X} != CPU_TYPE_ARM64 0x{CPU_TYPE_ARM64:08X}")
    if filetype != MH_DYLIB:
        errors.append(f"filetype {filetype} != MH_DYLIB ({MH_DYLIB})")

    # 遍历 load commands。
    print("load commands:")
    offset = 32
    cmds_end = 32 + sizeofcmds
    build_version = None   # (platform, minos triple, sdk triple)
    version_min = None     # minos triple from LC_VERSION_MIN_IPHONEOS
    rpath_count = 0
    install_name = None
    for index in range(ncmds):
        if offset + 8 > len(data) or offset + 8 > cmds_end:
            errors.append(f"load command #{index} truncated at offset {offset}")
            break
        cmd, cmdsize = struct.unpack_from("<II", data, offset)
        if cmdsize < 8 or offset + cmdsize > cmds_end or offset + cmdsize > len(data):
            errors.append(f"load command #{index} has invalid cmdsize {cmdsize} "
                          f"at offset {offset}")
            break
        name = LC_NAMES.get(cmd, f"LC_0x{cmd:08X}")
        extra = ""
        if cmd == LC_BUILD_VERSION and cmdsize >= 24:
            platform, minos, sdk = struct.unpack_from("<III", data, offset + 8)
            build_version = (platform, decode_version(minos), decode_version(sdk))
            extra = (f" platform={platform} minos={format_version(build_version[1])} "
                     f"sdk={format_version(build_version[2])}")
        elif cmd == LC_VERSION_MIN_IPHONEOS and cmdsize >= 16:
            version = struct.unpack_from("<I", data, offset + 8)[0]
            version_min = decode_version(version)
            extra = f" version={format_version(version_min)}"
        elif cmd == LC_RPATH:
            rpath_count += 1
            if cmdsize >= 12:
                str_off = struct.unpack_from("<I", data, offset + 8)[0]
                raw = data[offset + str_off:offset + cmdsize].split(b"\0")[0]
                extra = f" path={raw.decode('utf-8', 'replace')}"
        elif cmd == LC_ID_DYLIB and cmdsize >= 12:
            str_off = struct.unpack_from("<I", data, offset + 8)[0]
            raw = data[offset + str_off:offset + cmdsize].split(b"\0")[0]
            install_name = raw.decode("utf-8", "replace")
            extra = f" install_name={install_name}"
        print(f"  [{index:2d}] {name} (0x{cmd:08X}) cmdsize={cmdsize}{extra}")
        offset += cmdsize

    # 平台 / 最低系统版本。
    if build_version is not None:
        platform, minos, _sdk = build_version
        if platform != PLATFORM_IOS:
            errors.append(f"LC_BUILD_VERSION platform {platform} != iOS ({PLATFORM_IOS})")
        if minos > MAX_MINOS:
            errors.append(f"minos {format_version(minos)} > {format_version(MAX_MINOS)}")
    elif version_min is not None:
        if version_min > MAX_MINOS:
            errors.append(f"LC_VERSION_MIN_IPHONEOS {format_version(version_min)} "
                          f"> {format_version(MAX_MINOS)}")
    else:
        errors.append("no LC_BUILD_VERSION or LC_VERSION_MIN_IPHONEOS found; "
                      "cannot confirm iOS platform / minos")

    # 预置 LC_RPATH 会与 LC 签名时添加的重复，导致 dlopen 失败。
    if rpath_count:
        errors.append(f"found {rpath_count} LC_RPATH entr"
                      f"{'y' if rpath_count == 1 else 'ies'}; "
                      "must be none (LiveContainer adds its own when signing)")

    if errors:
        for err in errors:
            print(f"FAIL: {err}", file=sys.stderr)
        print(f"RESULT: FAIL ({len(errors)} problem(s))")
        return 1

    minos = build_version[1] if build_version else version_min
    print(f"RESULT: PASS arm64 MH_DYLIB, iOS minos={format_version(minos)}, "
          f"no LC_RPATH, install_name={install_name}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
