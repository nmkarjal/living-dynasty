"""Parse a UE4.27 GVAS .sav into JSON. READ-ONLY: opens the input for reading and writes only the output file.

Usage: python -I gvas.py <file.sav | archive.zip!member> <out.json>
Blueprint struct members lose their _12_<GUID> suffix so names are readable.
"""
import json
import re
import struct
import sys
import zipfile

SUFFIX = re.compile(r"_\d+_[0-9A-F]{32}$")
NATIVE = {  # structs stored as raw values instead of tagged properties
    "Vector": "<3f", "Rotator": "<3f", "Quat": "<4f", "LinearColor": "<4f", "Vector2D": "<2f",
    "IntPoint": "<2i", "IntVector": "<3i", "Color": "<4B", "DateTime": "<q", "Timespan": "<q",
}
SCALAR = {
    "IntProperty": "<i", "UInt32Property": "<I", "Int64Property": "<q", "UInt64Property": "<Q",
    "FloatProperty": "<f", "DoubleProperty": "<d", "Int16Property": "<h", "UInt16Property": "<H", "Int8Property": "<b",
}
TEXTUAL = {"StrProperty", "NameProperty", "ObjectProperty", "ClassProperty"}


class Reader:
    def __init__(self, data):
        self.d, self.p = data, 0

    def get(self, fmt):
        values = struct.unpack_from(fmt, self.d, self.p)
        self.p += struct.calcsize(fmt)
        return values[0] if len(values) == 1 else list(values)

    def string(self):
        n = self.get("<i")
        if n == 0:
            return ""
        if abs(n) > 1 << 20:
            raise ValueError(f"implausible string length {n} at {self.p}")
        size, codec = (n, "utf-8") if n > 0 else (-n * 2, "utf-16-le")
        raw = self.d[self.p:self.p + size]
        self.p += size
        return raw.decode(codec, "replace").rstrip("\0")

    def properties(self):
        out = {}
        while True:
            name = self.string()
            if name == "None":
                return out
            kind = self.string()
            size, index = self.get("<i"), self.get("<i")
            value = self.tagged(kind, size)
            key = SUFFIX.sub("", name)
            out[f"{key}[{index}]" if index else key] = value

    def guid_flag(self):
        if self.get("<B"):
            self.p += 16

    def tagged(self, kind, size):
        if kind == "BoolProperty":
            value = bool(self.get("<B"))
            self.guid_flag()
            return value
        detail = None
        if kind == "StructProperty":
            detail = self.string()
            self.p += 16
        elif kind in ("ByteProperty", "EnumProperty", "ArrayProperty", "SetProperty"):
            detail = self.string()
        elif kind == "MapProperty":
            detail = (self.string(), self.string())
        self.guid_flag()
        end = self.p + size
        try:
            value = self.value(kind, detail, size)
            if self.p != end:
                raise ValueError("size mismatch")
        except Exception as error:  # unknown layout: skip it by its declared size and say so
            value = f"<unparsed {kind} {detail} {size} bytes: {error}>"
        self.p = end
        return value

    def struct_value(self, name):
        if name in NATIVE:
            return self.get(NATIVE[name])
        if name == "Guid":
            self.p += 16
            return self.d[self.p - 16:self.p].hex()
        return self.properties()

    def value(self, kind, detail, size):
        if kind in SCALAR:
            return self.get(SCALAR[kind])
        if kind in TEXTUAL:
            return self.string()
        if kind == "EnumProperty":
            return self.string()
        if kind == "ByteProperty":
            return self.get("<B") if detail == "None" and size == 1 else self.string()
        if kind == "SoftObjectProperty":
            return [self.string(), self.string()]
        if kind == "StructProperty":
            return self.struct_value(detail)
        if kind == "ArrayProperty":
            return self.array(detail)
        if kind == "SetProperty":
            self.get("<i")
            return [self.element(detail) for _ in range(self.get("<i"))]
        if kind == "MapProperty":
            self.get("<i")
            return [[self.element(detail[0]), self.element(detail[1])] for _ in range(self.get("<i"))]
        raise ValueError("unsupported type")

    def array(self, inner):
        count = self.get("<i")
        if inner == "StructProperty":
            self.string(), self.string(), self.get("<q")
            name = self.string()
            self.p += 16
            self.guid_flag()
            return [self.struct_value(name) for _ in range(count)]
        return [self.element(inner) for _ in range(count)]

    def element(self, kind):
        if kind == "BoolProperty":
            return bool(self.get("<B"))
        if kind == "ByteProperty":  # enum bytes are stored as names inside containers
            mark = self.p
            try:
                text = self.string()
                if "::" in text:
                    return text
            except Exception:
                pass
            self.p = mark
            return self.get("<B")
        if kind == "StructProperty":
            return self.properties()
        return self.value(kind, None, 0)


def load(src):
    if "!" in src:
        path, member = src.split("!", 1)
        return zipfile.ZipFile(path).read(member)
    with open(src, "rb") as f:
        return f.read()


def parse(data):
    r = Reader(data)
    if r.d[:4] != b"GVAS":
        raise SystemExit("not a GVAS file")
    r.p = 4
    r.get("<i"), r.get("<i"), r.get("<3H"), r.get("<I")
    r.string()
    r.get("<i")
    custom_versions = r.get("<i")  # read first: "r.p += r.get()" would use the stale position
    r.p += custom_versions * 20
    return {"class": r.string(), "properties": r.properties()}


if __name__ == "__main__":
    result = parse(load(sys.argv[1]))
    with open(sys.argv[2], "w", encoding="utf-8") as out:
        json.dump(result, out, indent=1, ensure_ascii=False)
    print(result["class"], "top-level properties:", len(result["properties"]))
