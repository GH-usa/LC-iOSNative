#!/usr/bin/env python3
"""构建后校验：dylib 里所有未定义符号都必须绑定到某个 LC_LOAD_DYLIB。

为什么需要：只带 -undefined dynamic_lookup 而不链接框架时，ObjC 类引用会退化为
flat 查找。宿主进程（LiveContainer）没预加载 PhotosUI 之类的框架时，dlopen 直接失败：
    symbol not found in flat namespace '_OBJC_CLASS_$_PHPickerConfiguration'
"""
import struct
import sys


def main(path):
    d = open(path, 'rb').read()
    if struct.unpack_from('<I', d, 0)[0] != 0xfeedfacf:
        print('not a 64-bit Mach-O:', path)
        return 2
    ncmds = struct.unpack_from('<I', d, 16)[0]
    off, st, deps = 32, None, []
    for _ in range(ncmds):
        cmd, sz = struct.unpack_from('<II', d, off)
        if cmd == 0x2:  # LC_SYMTAB
            st = struct.unpack_from('<IIII', d, off + 8)
        if cmd in (0xC, 0x8000001F):  # LC_LOAD_DYLIB / LC_LOAD_WEAK_DYLIB
            deps.append(d[off + 24:off + sz].split(b'\0', 1)[0].decode())
        off += sz
    if st is None:
        print('no symtab')
        return 2
    symoff, nsyms, stroff, _ = st
    flat, bound = [], 0
    for i in range(nsyms):
        strx, typ, _sect, desc, _val = struct.unpack_from('<IBBHQ', d, symoff + i * 16)
        if (typ & 0x0E) != 0:  # 只看 N_UNDF（未定义）
            continue
        if (desc >> 8) == 0:
            flat.append(d[stroff + strx:].split(b'\0', 1)[0].decode())
        else:
            bound += 1
    print('LC_LOAD_DYLIB (%d):' % len(deps))
    for x in deps:
        print('  ' + x)
    print('undefined: bound=%d flat=%d' % (bound, len(flat)))
    if flat:
        print('FLAT UNDEFINED -> dlopen 会失败:')
        for x in flat:
            print('  ' + x)
        return 1
    print('OK: 所有未定义符号都绑定到了 LC_LOAD_DYLIB')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1]))