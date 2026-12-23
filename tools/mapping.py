"""Index the link boundaries by source location and live Zig implementation."""

import csv
import re
import subprocess
from pathlib import Path

from image import OUT, TREE, symbols

log = (OUT / "verification/port/guest.trace").read_text()
trace = {int(pc, 16) for pc in re.findall(r"^0x([a-f0-9]+):", log, re.M)}
elf = subprocess.check_output(["nm", OUT / "kernel64.elf"], text=True)
functions = {
    name[4:]: int(addr, 16)
    for addr, kind, name in (r.split() for r in elf.splitlines())
    if name.startswith("zig_")
}
zig = {}
for p in Path("src").glob("*.zig"):
    for n, line in enumerate(p.read_text().splitlines(), 1):
        m = re.search(r'abi.bind\(0, k, "([^"]+)", (.*)\);', line)
        if m:
            implementation = m[2]
            if implementation.startswith("arc."):
                file, fn = "archive.zig", implementation[4:]
            elif implementation.startswith("@import"):
                file, fn = "loader.zig", "pass2"
            else:
                file, fn = p.name, implementation
            zig[m[1]] = (file, fn)
        if (
            "callconv(.c)" in line
            and p.name == "holyc.zig"
            and (m := re.search(r"pub fn (\w+)\(", line))
        ):
            zig[m[1]] = (p.name, m[1])
if set(zig) != set(functions):
    raise ValueError(set(zig) ^ set(functions))
locations = {}
for key, (file, fn) in zig.items():
    text = (Path("src") / file).read_text()
    m = re.search(r"\bfn " + fn + r"\([^\n]*callconv\(\.c\)", text)
    locations[key] = "src/" + file + "#L" + str(1 + text[: m.start()].count("\n"))
rows = []
for directory, filename in (
    ("Kernel", "0000Boot/0000Kernel.BIN.C"),
    ("Compiler", "Compiler/Compiler.BIN"),
):
    entries = symbols((TREE / filename).read_bytes())
    original = {}
    for path in sorted((TREE / directory).rglob("*.HC")):
        for no, line in enumerate(
            path.read_bytes().partition(b"\0")[0].decode("latin1").split("\n"), 1
        ):
            m = re.match(
                r"^(?:(?:public |interrupt )*[A-Za-z0-9_]+[ \t]+\**(\w+)\(|(\w+)::)",
                line,
            )
            if m:
                name = m[1] or m[2]
                original[name] = str(path.relative_to(TREE)) + "#L" + str(no)
    for name, value in sorted(entries.items(), key=lambda x: x[1]):
        addr = functions.get(name)
        rows.append(
            [
                directory,
                name,
                hex(value),
                original.get(name, ""),
                locations.get(name, ""),
                hex(addr) if addr else "",
                ("yes" if addr in trace else "unseen") if addr else "",
            ]
        )
with (OUT / "verification/exports.tsv").open("w", newline="") as f:
    w = csv.writer(f, delimiter="\t", lineterminator="\n")
    w.writerow(
        [
            "module",
            "original_export",
            "file_offset",
            "source_declaration",
            "zig_implementation",
            "zig_address",
            "single_cpu_translation",
        ]
    )
    w.writerows(rows)
for module in ("Kernel", "Compiler"):
    bound = [r for r in rows if r[0] == module and r[4]]
    print(
        module,
        len(bound),
        "Zig bindings,",
        sum(r[-1] == "yes" for r in bound),
        "seen in TCG trace",
    )
    print(
        "Missing declaration locations for bound functions:",
        [r[1] for r in bound if not r[3]],
    )
