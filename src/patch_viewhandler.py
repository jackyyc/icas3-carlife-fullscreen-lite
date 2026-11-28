#!/usr/bin/env python3
"""Build a CarLife full-screen viewhandler.jar for ICAS3 (HMI HCN1.1.134).

The tool patches exactly two classes inside a user-supplied original
``viewhandler.jar``; it contains no vendor code and does not touch the HMI jar:

  generated/de/vw/mib/skin/internal/SkinDatapoolUpdaterImpl
      p():  rbC 666 -> 700, rbD 1354 -> 1366
  generated/de/vw/mib/appui/smartphoneintegration/internal/view/Cm_429C__0
      initNodeWidgets(): canvas 666x1354 @ (2,28) -> 700x1366 @ (-1,0)

Result on the car: the CarLife canvas and the advertised CarLife resolution
become 1366x700; the HMI clips the leftmost pixel (source x=1), so the visible
area 195..1560 is 1:1 with no scaling and no blank border.

Usage:
    python src/patch_viewhandler.py --input viewhandler.jar --output build/viewhandler.carlife1366x700.jar

Optional:
    --expect-input-sha256 SHA   refuse unexpected baselines
    --check                     only validate that the patch would apply
    --manifest PATH             manifest path (default: patch-manifest.env next to the output)

The manifest records the baseline and patched SHA-256/size; scripts/apply.sh and
scripts/rollback.sh refuse to touch a jar that does not match it.
"""
from __future__ import annotations

import argparse
import hashlib
import io
import struct
import sys
import zipfile
from pathlib import Path

SKIN = "generated/de/vw/mib/skin/internal/SkinDatapoolUpdaterImpl.class"
VIEW = "generated/de/vw/mib/appui/smartphoneintegration/internal/view/Cm_429C__0.class"
VIEW_NAME = "CARLIFE_MAIN"
SKIN_POOL = "generated/de/vw/mib/global/a/a/a"

# sipush / bipush / iconst opcodes used by the patch sites
SIPUSH_666 = b"\x11\x02\x9a"
SIPUSH_700 = b"\x11\x02\xbc"
SIPUSH_1354 = b"\x11\x05\x4a"
SIPUSH_1366 = b"\x11\x05\x56"
BIPUSH_28 = b"\x10\x1c"
BIPUSH_0 = b"\x10\x00"


class ClassFile:
    """Minimal Java class parser: constant pool, methods, Code attributes."""

    def __init__(self, data: bytes):
        self.d = bytearray(data)
        self.cp = []
        self.methods = []
        self._parse()

    def u2(self, o: int) -> int:
        return struct.unpack_from(">H", self.d, o)[0]

    def u4(self, o: int) -> int:
        return struct.unpack_from(">I", self.d, o)[0]

    def _parse(self) -> None:
        d = self.d
        if d[:4] != b"\xca\xfe\xba\xbe":
            raise ValueError("not a Java class file")
        o = 8
        count = self.u2(o)
        o += 2
        cp = [None] * count
        i = 1
        while i < count:
            tag = d[o]
            o += 1
            if tag == 1:
                ln = self.u2(o)
                o += 2
                cp[i] = ("utf8", d[o:o + ln].decode("utf-8", "replace"))
                o += ln
            elif tag in (3, 4):
                cp[i] = ("int", struct.unpack_from(">i", d, o)[0])
                o += 4
            elif tag in (5, 6):
                cp[i] = ("long", struct.unpack_from(">q", d, o)[0])
                o += 8
                i += 1
            elif tag in (7, 8, 16, 19, 20):
                cp[i] = ("ref", self.u2(o))
                o += 2
            elif tag in (9, 10, 11, 12, 17, 18):
                cp[i] = ("pair", self.u2(o), self.u2(o + 2))
                o += 4
            elif tag == 15:
                cp[i] = ("mh", d[o], self.u2(o + 1))
                o += 3
            else:
                raise ValueError("unknown constant pool tag %d" % tag)
            i += 1
        self.cp = cp
        o += 6  # access_flags, this_class, super_class
        interfaces = self.u2(o)
        o += 2 + 2 * interfaces
        fields = self.u2(o)
        o += 2
        for _ in range(fields):
            o += 6
            attrs = self.u2(o)
            o += 2
            for _ in range(attrs):
                o += 2
                ln = self.u4(o)
                o += 4 + ln
        methods = self.u2(o)
        o += 2
        for _ in range(methods):
            name_i = self.u2(o + 2)
            o += 6
            attrs = self.u2(o)
            o += 2
            attr_rows = []
            for _ in range(attrs):
                attr_name = self.u2(o)
                ln = self.u4(o + 2)
                o += 6
                attr_rows.append((attr_name, o, ln))
                o += ln
            self.methods.append((name_i, attr_rows))

    def utf8(self, index: int) -> str:
        value = self.cp[index]
        return value[1] if value and value[0] == "utf8" else ""

    def code(self, method: str):
        for name_i, attrs in self.methods:
            if self.utf8(name_i) == method:
                for attr_name, offset, _ in attrs:
                    if self.utf8(attr_name) == "Code":
                        return offset
        raise KeyError("method %s has no Code attribute" % method)

    def field_before(self, code: bytes, pos: int):
        """Return (class, field) of the getstatic preceding pos, if any."""
        for j in range(pos - 1, max(-1, pos - 10), -1):
            if code[j] == 0xB2:  # getstatic
                ref = struct.unpack_from(">H", code, j + 1)[0]
                entry = self.cp[ref]
                if not entry or entry[0] != "pair":
                    return None
                cls = self.cp[entry[1]]
                nat = self.cp[entry[2]]
                if not cls or not nat or cls[0] != "ref" or nat[0] != "pair":
                    return None
                return self.utf8(cls[1]), self.utf8(nat[1])
        return None


def patch_code(cf: ClassFile, method: str, old: bytes, new: bytes, field=None) -> int:
    offset = cf.code(method)
    length = cf.u4(offset + 4)
    start = offset + 8
    code = bytes(cf.d[start:start + length])
    hits = []
    for i in range(len(code) - len(old) + 1):
        if code[i:i + len(old)] != old:
            continue
        if field is not None and cf.field_before(code, i) != field:
            continue
        hits.append(i)
    if len(hits) != 1:
        raise ValueError("%s: expected exactly one match for %s, found %d"
                         % (method, old.hex(), len(hits)))
    i = hits[0]
    cf.d[start + i:start + i + len(new)] = new
    return i


def patch_skin(data: bytes) -> bytes:
    cf = ClassFile(data)
    patch_code(cf, "p", SIPUSH_666, SIPUSH_700, (SKIN_POOL, "rbC"))
    patch_code(cf, "p", SIPUSH_1354, SIPUSH_1366, (SKIN_POOL, "rbD"))
    return bytes(cf.d)


def patch_view(data: bytes) -> bytes:
    cf = ClassFile(data)
    if VIEW_NAME not in {value[1] for value in cf.cp if value and value[0] == "utf8"}:
        raise ValueError("Cm_429C__0 does not declare %s" % VIEW_NAME)
    patch_code(cf, "initNodeWidgets", SIPUSH_666, SIPUSH_700)
    patch_code(cf, "initNodeWidgets", SIPUSH_1354, SIPUSH_1366)
    # The x input is iconst_2 directly before the invoke that precedes bipush 28.
    offset = cf.code("initNodeWidgets")
    length = cf.u4(offset + 4)
    start = offset + 8
    code = bytes(cf.d[start:start + length])
    hits = [i for i in range(len(code) - 1) if code[i:i + 2] == BIPUSH_28]
    if len(hits) != 1:
        raise ValueError("initNodeWidgets: expected one bipush 28, found %d" % len(hits))
    y = hits[0]
    if y < 4 or code[y - 4] != 0x05 or code[y - 3] != 0xB6:  # iconst_2; invokevirtual
        raise ValueError("initNodeWidgets: unexpected bytecode before bipush 28")
    cf.d[start + y - 4] = 0x02   # iconst_m1  (x = -1)
    cf.d[start + y + 1] = 0x00   # bipush 0  (y = 0)
    return bytes(cf.d)


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def build(src: Path, dst: Path, expect_input: str | None, check_only: bool,
          manifest: Path | None) -> int:
    raw = src.read_bytes()
    digest = sha256(raw)
    print("input : %s  %s  %d bytes" % (src, digest, len(raw)))
    if expect_input and digest != expect_input:
        print("ERROR: input sha256 does not match --expect-input-sha256", file=sys.stderr)
        return 2

    with zipfile.ZipFile(io.BytesIO(raw)) as zin:
        names = zin.namelist()
        if len(names) != len(set(names)):
            print("ERROR: input jar contains duplicate entry names", file=sys.stderr)
            return 2
        if SKIN not in names or VIEW not in names:
            print("ERROR: expected classes are missing from the input jar", file=sys.stderr)
            return 2
        if check_only:
            patch_skin(zin.read(SKIN))
            patch_view(zin.read(VIEW))
            print("CHECK_OK: both classes match the expected HCN1.1.134 patterns")
            return 0

        out = io.BytesIO()
        changed = set()
        with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as zout:
            for info in zin.infolist():
                data = zin.read(info.filename)
                if info.filename == SKIN:
                    patched = patch_skin(data)
                    if patched != data:
                        changed.add(info.filename)
                    data = patched
                elif info.filename == VIEW:
                    patched = patch_view(data)
                    if patched != data:
                        changed.add(info.filename)
                    data = patched
                zout.writestr(info, data)

    result = out.getvalue()
    with zipfile.ZipFile(io.BytesIO(result)) as verify:
        if verify.testzip() is not None:
            print("ERROR: output zip integrity check failed", file=sys.stderr)
            return 3
        if verify.namelist() != names:
            print("ERROR: output entry list differs from the input jar", file=sys.stderr)
            return 3
    # Entry order is irrelevant: require the exact set and count of changed entries.
    if changed != {SKIN, VIEW}:
        print("ERROR: expected exactly the two known classes to change, got: %s"
              % ", ".join(sorted(changed)), file=sys.stderr)
        return 3

    dst.parent.mkdir(parents=True, exist_ok=True)
    dst.write_bytes(result)
    manifest_path = manifest or (dst.parent / "patch-manifest.env")
    manifest_path.write_text(
        "# generated by src/patch_viewhandler.py\n"
        "BASELINE_SHA256=%s\n"
        "BASELINE_BYTES=%d\n"
        "PATCHED_SHA256=%s\n"
        "PATCHED_BYTES=%d\n"
        % (digest, len(raw), sha256(result), len(result)),
        encoding="utf-8",
    )
    print("output: %s  %s  %d bytes" % (dst, sha256(result), len(result)))
    print("manifest: %s" % manifest_path)
    print("changed entries:")
    for name in sorted(changed):
        print("  " + name)
    return 0


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--input", required=True, type=Path, help="original viewhandler.jar")
    parser.add_argument("--output", type=Path, help="patched jar to write")
    parser.add_argument("--manifest", type=Path,
                        help="manifest for apply/rollback (default: patch-manifest.env next to output)")
    parser.add_argument("--expect-input-sha256", help="optional baseline digest guard")
    parser.add_argument("--check", action="store_true", help="validate only, write nothing")
    args = parser.parse_args(argv)
    if not args.check and not args.output:
        parser.error("--output is required unless --check is used")
    return build(args.input, args.output or Path("unused"), args.expect_input_sha256,
                 args.check, args.manifest)



if __name__ == "__main__":
    raise SystemExit(main())
