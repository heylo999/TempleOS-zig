"""Verify the original 32-bit-only CPU rejection path before the kernel loads."""

import hashlib
import json
import time

import boot


def run():
    boot.COMMON[boot.COMMON.index("-cpu") + 1] = "qemu32"
    report = {}
    for name, image in (("reference", boot.REF), ("port", boot.PORT)):
        vm = boot.Guest(name + "-32", image)
        try:
            expected = b"TempleOS requires a 64-bit capable processor."
            deadline = time.monotonic() + 10
            while time.monotonic() < deadline:
                cells = vm.mem(0xB8000, 4000)
                if expected in cells[::2]:
                    break
                time.sleep(0.15)
            boot.check(expected in cells[::2], "BIOS rejection text not found")
            # Firmware may display a drive identifier on a different row.
            start = cells[::2].index(expected) * 2
            line = cells[start : start + 2 * len(expected)]
            report[name] = hashlib.sha256(line).hexdigest()
        finally:
            vm.close()
    boot.check(report["port"] == report["reference"], "rejection attributes")
    (boot.OUT / "bios.json").write_text(json.dumps(report, indent=2) + "\n")
    print("32-bit rejection text and VGA attributes match")


if __name__ == "__main__":
    run()
