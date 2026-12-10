#!/usr/bin/env python3
# Copyright (C) 2026 VesperTV contributors
# SPDX-License-Identifier: GPL-3.0-only
"""Lets AetherEngine build with Xcode 26 (GitHub's macOS runners have no
Xcode 27, which upstream builds with).

Xcode 26.6 refuses two spots in AetherEngine 7.78.0's
Sources/AetherEngine/Diagnostics/PerFrameBenchmark.swift (2026-12-03): its
type checker gives up on the test packet's expression ("unable to type-check
this expression in reasonable time", tvos run 47185181258) and its data-race
check on a key path sent into a closure (engine check 47189406109). Both
written as plain loops, same results. Benchmark code only; nothing that
plays.

Usage: aether_xcode26_fixes.py <AetherEngine checkout>
A fix whose text isn't there (another engine version) is skipped with a
warning; the build then shows whether it still needs one.
"""
import os
import sys

FIXES = [
    (
        'Sources/AetherEngine/Diagnostics/PerFrameBenchmark.swift',
        '''        let nals: [[UInt8]] = [[35 << 1, 1, 0x50], sei]
            + (0 ..< 4).map { i in [19 << 1, 1] + (0 ..< sliceBytes / 4).map { UInt8(0x11 &+ UInt8(truncatingIfNeeded: $0 &* 7 &+ i)) | 1 } }
        return nals.flatMap { nal in
            [UInt8(nal.count >> 24 & 0xFF), UInt8(nal.count >> 16 & 0xFF), UInt8(nal.count >> 8 & 0xFF),
             UInt8(nal.count & 0xFF)] + nal
        }
''',
        '''        var nals: [[UInt8]] = [[35 << 1, 1, 0x50], sei]
        for i in 0 ..< 4 {
            var slice: [UInt8] = [19 << 1, 1]
            for j in 0 ..< sliceBytes / 4 {
                let step: Int = j &* 7 &+ i
                let byte: UInt8 = (0x11 &+ UInt8(truncatingIfNeeded: step)) | 1
                slice.append(byte)
            }
            nals.append(slice)
        }
        var packet: [UInt8] = []
        for nal in nals {
            let count: Int = nal.count
            packet.append(UInt8(truncatingIfNeeded: count >> 24))
            packet.append(UInt8(truncatingIfNeeded: count >> 16))
            packet.append(UInt8(truncatingIfNeeded: count >> 8))
            packet.append(UInt8(truncatingIfNeeded: count))
            packet.append(contentsOf: nal)
        }
        return packet
''',
    ),
    # Then (run 47189406109): "sending 'key' risks causing data races", the
    # key path passed into map's closure. A loop, no closure.
    (
        'Sources/AetherEngine/Diagnostics/PerFrameBenchmark.swift',
        '''            let sorted = steps.map { $0[keyPath: key] }.sorted()
''',
        '''            var values: [Double] = []
            for step in steps { values.append(step[keyPath: key]) }
            let sorted = values.sorted()
''',
    ),
]


def main(root):
    for rel, old, new in FIXES:
        path = os.path.join(root, rel)
        try:
            with open(path, encoding='utf-8') as f:
                text = f.read()
        except OSError as e:
            print('aether fix: %s not read (%s)' % (rel, e))
            continue
        if new in text:
            print('aether fix: %s already fixed' % rel)
            continue
        if text.count(old) != 1:
            print('::warning::aether fix: %s changed upstream, not patched' % rel)
            continue
        os.chmod(path, 0o644)
        with open(path, 'w', encoding='utf-8') as f:
            f.write(text.replace(old, new))
        print('aether fix: %s patched for Xcode 26' % rel)
    return 0


if __name__ == '__main__':
    if len(sys.argv) != 2:
        print(__doc__)
        sys.exit(2)
    sys.exit(main(sys.argv[1]))
