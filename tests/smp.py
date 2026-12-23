"""Secondary boot only. Exercise the separate code and data heaps."""

import json
import struct
import time

import boot


def run():
    boot.COMMON[boot.COMMON.index("-smp") + 1] = "2"
    boot.COMMON[boot.COMMON.index("-m") + 1] = "2304"
    report = {}
    for name, image in (("reference", boot.REF), ("port", boot.PORT)):
        vm = boot.Guest(name + "-smp", image)
        try:
            deadline = time.monotonic() + 70
            while time.monotonic() < deadline:
                level = int.from_bytes(vm.mem(0x7C30, 4), "little")
                if level & 0x9FFFF == 0x9FFFF:
                    break
                time.sleep(0.25)
            time.sleep(2)
            vm.shot("desktop")
            report[name] = dict(
                level=hex(level),
                cpus=int.from_bytes(vm.mem(0x7C00 + 0x1808, 8), "little"),
                pools=[
                    hex(x) for x in struct.unpack("<QQ", vm.mem(0x7C00 + 0x16A8, 16))
                ],
            )
            print(name, report[name], flush=True)
        finally:
            vm.close()
    (boot.OUT / "smp.json").write_text(json.dumps(report, indent=2) + "\n")
    for row in report.values():
        boot.check(int(row["level"], 16) & 0x9FFFF == 0x9FFFF, "boot incomplete")
        boot.check(row["cpus"] == 2, "secondary processor not online")
        boot.check(row["pools"][1] != "0x0", "data heap not enabled")
    boot.check(
        report["port"]["pools"] == report["reference"]["pools"], "heap bases differ"
    )


if __name__ == "__main__":
    run()
