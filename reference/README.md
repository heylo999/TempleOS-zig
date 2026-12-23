# Reference provenance

The reference is the full TempleOS DVD linked from [templeos.org](https://templeos.org/). The [download directory](https://templeos.org/Downloads/) lists this file as 17,350,656 bytes and dates it 15 December 2017. Its own kernel source sets `sys_os_version=5.030` at `Kernel/KGlbls.HC` line 16. The captured boot banner shows version 5.030 and the original compile timestamp 12/12/17 22:36:47.

| Item | Value |
|---|---|
| Release URL | [TempleOS.ISO](https://templeos.org/Downloads/TempleOS.ISO) |
| Upstream checksum file | [md5sums.txt](https://templeos.org/Downloads/md5sums.txt) |
| Published and verified MD5 | `2facf5d7cfa08de4c47aede4a64cfb44` |
| Locally pinned SHA-256 | `5d0fc944e5d89c155c0fc17c148646715bc1db6fa5750c0b913772cfec19ba26` |
| Independent decoder | [TOSZ.CPP](https://templeos.org/Downloads/Linux/TOSZ.CPP), identical to the expanded DVD file at `Downloads/Linux/TOSZ.CPP` |
| Decoder SHA-256 | `a514f91418dfbde5bc03e66f8ad9a34af359e219c0cebb1fcab42aabae826b24` |

The downloaded ISO matched the publisher's checksum and size. MD5 here identifies the published file. No signed release manifest was available in that directory. The SHA-256 values pin these specific bytes for reproducibility.

The initial source inspection used a separate RedSea directory walker and the original Linux `ExpandBuf` in TOSZ.CPP. The resulting 652 digests form `expanded.sha256`. There was no ASCII conversion. No guest program or downloaded executable was needed for extraction. The Zig reader cross-checks its results with these hashes. To repeat the independent byte comparison, run `python3 tests/oracle.py` from the project root after extraction.

The DVD retains the format, names, original content and attributions. See `Doc/Credits.DD`, `Doc/AboutTempleOS.DD` and the individual source files for original credits and historical information.
