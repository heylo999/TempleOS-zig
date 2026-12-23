"""Optional independent verification using the unmodified Linux TOSZ source."""

import ctypes
import os
import subprocess
from pathlib import Path

from media import REF, ROOT, require, sha, walk

source = ROOT / "Downloads/Linux/TOSZ.CPP"
require(
    sha(source.read_bytes())
    == "a514f91418dfbde5bc03e66f8ad9a34af359e219c0cebb1fcab42aabae826b24",
    "TOSZ.CPP",
)
cpp = Path("build/decoder.cpp")
cpp.write_text("""#include "original/Downloads/Linux/TOSZ.CPP"
extern "C" BYTE *original(void *p) {return ExpandBuf((CArcCompress*)p);}
extern "C" void release(BYTE *p) {Free(p);}
""")
subprocess.run(
    [
        os.environ.get("CXX", "c++"),
        "-fPIC",
        "-shared",
        "-O2",
        cpp,
        "-o",
        "build/decoder.so",
    ],
    check=True,
)
lib = ctypes.CDLL("./build/decoder.so")
lib.original.restype = ctypes.c_void_p
lib.release.argtypes = [ctypes.c_void_p]
lib.release.restype = None
b = REF.read_bytes()
require(
    sha(b) == "5d0fc944e5d89c155c0fc17c148646715bc1db6fa5750c0b913772cfec19ba26",
    "reference ISO",
)
count = 0
for path, attr, c, n, date in walk(b, 98, 1536):
    raw = b[c * 512 : c * 512 + n]
    if attr & 1024:
        size = int.from_bytes(raw[8:16], "little")
        ptr = lib.original(raw)
        require(ptr, "ExpandBuf")
        try:
            require(
                ctypes.string_at(ptr, size) == (ROOT / path[:-2]).read_bytes(), path
            )
        finally:
            lib.release(ptr)
        count += 1
require(count == 645, "archive count")
print("Direct original TOSZ comparison passed for", count, "archives")
