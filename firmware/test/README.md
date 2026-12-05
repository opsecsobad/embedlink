# firmware/test: optimized EmbedLink firmware (dev)

**Promoted to main in v0.4.0 (2026-12-05):** these changes are now in `firmware/patches/` and `test/patches/` is
empty. This page keeps the measurements and the test methods for the next round of experiments.

This was a test variant of the EmbedLink firmware, meant to replace main's firmware once it had proven itself on
hardware. Stock Bruce behaviour is unchanged. Every change is in `src/modules/iphone/` or is an `// EmbedLink:`
line in the board ini, guarded by `EMBEDLINK`.

It works with the **v0.3.0 iPhone app** as-is: the wire protocol only gains things (see the `sys` proposal in
`PROTOCOL.md`).

## What changed

| Change | Why |
|---|---|
| NimBLE host memory in **PSRAM** (`el_mem.cpp`, linker `--wrap` of `nimble_platform_mem_malloc/calloc`, `ble_buf_alloc`, `os_msys_init`) | The framework's precompiled `sdkconfig.h` forces NimBLE to internal RAM, so `-D` flags do nothing. This frees **~17 KB** of internal RAM. |
| All EmbedLink JSON documents in PSRAM (`EL::Doc`, ArduinoJson allocator) | Removes internal-heap churn for every message. |
| TX lines serialized into a PSRAM buffer and skipped when nobody is subscribed | Fewer internal allocations, no work while disconnected. |
| ANCS client: one persistent task with its stack in PSRAM (instead of a new task per session) | ~4 KB internal RAM saved, no create/delete churn. |
| `sh` output coalesced (flush at 200 B or after 120 ms) | `help` goes from 51 `sh.out` messages to 14. |
| `menuEscape` notices the menu within 30 ms and presses Back for up to ~9 s | Faster `wd.stop`/`menurun` from a feature. Wardriving now stops reliably: it only reads Back between scan passes. |
| Connection interval follows use: **15 ms** while the phone sends requests, 30–45 ms after 20 s idle; retries when iOS answers with a transaction collision | Halves every round trip; an idle background link costs the iPhone less radio time. |
| DLE requested on connect (and as default), GAP listener records PHY / data length | 244-byte notifications as one link-layer packet where the phone supports it (the iPhone does). |
| `fs.get` and device→phone uploads: lines packed back to back into full notifications (`LineBatch`), file read in 1.8 KB blocks, base64 without temporary Strings | A 180-byte chunk line no longer costs a full notification plus a 46-byte one. |
| RX bytes in a PSRAM buffer, all complete lines parsed in one pass | Uploads have no per-chunk ack: a fast phone used to pile its backlog into internal RAM (and erasing line by line was quadratic). |
| Link starts **before Bruce's boot animation** (new hook `EMBEDLINK_EARLY_BOOT()` in `main.cpp`); jobs (shell, menus, IR/RF, files) wait until `EMBEDLINK_BOOT()` says Bruce is ready | After a reboot the iPhone is back during the animation, about 5 s before the main menu. Before, advertising only started at ~8.6 s. |
| Web flasher (dev page, and main's once promoted: it lives in `tools/build.sh`): bootloader, partition table and app as three parts instead of one merged image | Updating without erase no longer wipes NVS, so the **iPhone stays paired** across updates. |
| Phone-FS listing cache: stale entries (> 8 s) evicted, at most 8 folders | Every browsed iPhone folder used to stay in internal RAM until the link dropped. |
| Link resumes after a BLE/WiFi menu at **76 KB** free internal RAM (was 90 KB) | The link now costs 43.6 KB internal at start instead of ~60 KB, so the same headroom is left for Bruce. With policy `0` (stock placement) it stays 90 KB. |
| Notification retry budget 160 ms (was 40 ms) | Three connection events at the 45 ms idle interval: a burst that fills the buffer pool before the switch to 15 ms no longer aborts a transfer. |
| Knob / shutter HID reports count as activity | The link switches to 15 ms while the Volume Knob is used, like it does for requests. |
| App (0.4.0): queued writes packed back to back (`WritePacker`); `hello` carries the real app version | ~1.2 packets per upload chunk line instead of 2. Short messages are never split, so the per-write killswitch still matches. |
| **System monitor:** `sys` message + `top` shell command (`el_sys.cpp`) | Per-core CPU load, per-task CPU %/stack, internal/PSRAM/DMA RAM, NimBLE placement, LittleFS/SD, link counters, EmbedLink services. Used by the app's System Monitor. |
| `meminfo` shows the NimBLE placement | For debugging. |

### NimBLE PSRAM policy

`/embedlink_mem.txt` on LittleFS holds one digit, a bitmask: 1 = HCI transport buffers, 2 = msys mbuf pools,
4 = everything else. The default is **7** (all of it). Write `0` to get stock behaviour back without reflashing:

```
storage write /embedlink_mem.txt      (serial CLI or the app's Terminal)
0
EOF
```

The value is read at boot, so reboot afterwards. Boot prints `[EmbedLink] NimBLE PSRAM policy N`.

## Measured on the T-Embed (2026-12-04, laptop over BLE, link encrypted)

| | v0.3.0 | dev |
|---|---|---|
| Internal RAM free, link up | 54.4–54.8 KB | **75.7–76.5 KB** |
| Largest DMA-capable block | 26.6–28.7 KB | **31.7 KB** |
| Min free ever (after benchmark) | 43.7–50.8 KB | **68.3–73.6 KB** |
| NimBLE memory in internal / PSRAM | 17.0 KB / 0 | 0 / 17.0 KB |
| **Wardriving (Wi-Fi) + phone link + phone GPS**: free / largest block / reply time | **6 KB / 260 B / ~12 s** | **13–25 KB / ~10 KB / 0.2 s** |
| `hello` | 63–122 ms | 94–123 ms |
| `cfg.get`, `sh uname` median | 60 ms | 60 ms (the connection interval is the floor) |
| `sh help` (3 KB) | 51 messages, 215–244 ms | **14 messages, 169–175 ms** |
| File upload / download, 24 KB, 20-byte writes | 5.6–5.9 / 15.3–18.1 KB/s | 5.3–6.3 / 17.1–17.3 KB/s |
| `sys` round trip | n/a | ~170 ms, 1.7 KB |
| App image | 4,678,944 B (89 %) | 4,695,904 B (89.6 %) |

### Round 2 (link speed), laptop in lab mode

The laptop's adapter negotiates neither DLE nor 2M PHY (`dl 27`, `phy 1`), so throughput here is link-bound.
The iPhone negotiates both.

| | before | after |
|---|---|---|
| `cfg.get` round trip, median | 60 ms | **30 ms** (15 ms interval) |
| Upload at link speed (BlueZ AcquireWrite, 64 / 256 KB) | not measured (D-Bus writes: 5–6 KB/s) | **13.5–14.3 KB/s**, CRC ok |
| Download 64 / 256 KB | 17.1–17.3 KB/s | **18.8 KB/s** |
| Largest RX backlog during a 256 KB upload | n/a | **732 B**: the device keeps up with the link |
| Internal RAM low point during the 256 KB upload | n/a | 66 KB (backlog in PSRAM) |

**Link cost at start (serial log):** internal RAM 131.5 KB → 87.9 KB (43.6 KB), largest block 59.4 → 31.7 KB.

**Leaving a Wi-Fi menu (driven with Bruce's serial `nav` command):** WiFi → the link pauses (phone disconnected),
Connect to Wifi scan, Back × 3 → link resumed at 97.0 KB free (→ 53.6 KB with the link), iPhone reconnected within
1 s, `hello`, 15 ms interval. Wi-Fi use keeps ~34 KB internal RAM after Wi-Fi is off (lwIP task, event loops,
network interfaces: arduino-esp32 never frees them; stock Bruce has the same cost).

**Boot (serial log, iPhone bonded):** advertising 1–2 s into the boot animation, iPhone connected + `hello` 2 s
later, Bruce's main menu at 8.8 s, so the phone is linked ~5 s before the menu shows.

**With the user's iPhone (EmbedLink app), from the serial link log:** connects within 1 s of advertising, 2M PHY,
DLE 251/251, MTU 247, **15 ms / latency 0 when active** (after one retry), 45 ms when idle. 71 KB internal free
with ANCS running, flat over hours.

Stress test: `sys` polled every 0.5 s, `sh help` running in a loop and 3 × 64 KB upload + download verified, all at the
same time. Result: 0 errors, `txFail` 0, internal free stayed at 61 KB or more.

**Soak (round 4, 45 min, laptop in lab mode):** a loop of `sh help`, 32 KB upload + download with byte compare, and
`sys` with tasks. Result: 603 rounds (~19 MB each way), 0 errors, `txFail` 0, internal free 74.8–75.0 KB with a
65.7 KB low point, PSRAM free unchanged: no leak. Six WiFi-menu pause/resume cycles: the link resumed at the same
119.6 KB every time (52 B variation).

The test scripts (bleak, Linux) are not in the repo. They used: scan with `bluetoothctl scan le`, pair once, connect,
`hello`, and then the requests above.

## Debugging aids (dev only)

- **Serial link log:** `[EmbedLink] connected/disconnected/security/hello/interval/PHY/data length` lines, plus a
  health line every minute while linked (RAM, message counts, interval, PHY, data length, RX backlog).
- **Lab mode:** put a central's address in `/embedlink_lab.txt` (`storage write /embedlink_lab.txt`, the address,
  `EOF`, then `reboot`). Only that central may connect. Use it when a bonded phone would grab the link first.
  Remove the file and reboot to get back to normal.
- **Driving the UI without touching the device:** Bruce's serial CLI has `nav sel`, `nav esc`, `nav next`, `nav prev`
  (the real input path, so EmbedLink's menu hooks fire). `loader open <menu>` calls a menu directly and skips the
  main-menu hooks.
- **ELF archive:** `test/build.sh` keeps every `firmware.elf` as `test/elf/<sha12>.elf` (gitignored). That is the hash a
  coredump records, so a crash from any tested build can be decoded.

## Build

```
firmware/test/build.sh            # fork must be on branch embedlink-dev; ~5-12 min
firmware/test/build.sh --export   # also re-export test/patches/ from embedlink..embedlink-dev
firmware/test/build.sh --no-build # only re-merge the last build
```

Output goes to `firmware/test/webflasher/`:
- `firmware/Bruce-EmbedLink-dev-lilygo-t-embed-cc1101.bin`: the merged image, flashed at **0x0**.
- `firmware/Bruce-EmbedLink-dev-app-0x10000.bin`: the app only, flashed at **0x10000**.
- `manifest.json`.

Restore the fork from scratch: apply `firmware/patches/*.patch` on 2b6ba4d4 as branch `embedlink` (see the root
`CLAUDE.md`), then `git checkout -b embedlink-dev && git am --keep-cr ../test/patches/*.patch`.

CI: pushes to `dev` build this variant. The artifact is `EmbedLink-firmware-dev`.

## Flash

```
PY=~/.platformio/penv/bin/python; ET=~/.platformio/packages/tool-esptoolpy/esptool.py
# update (keeps LittleFS and Bluetooth pairings):
$PY $ET --chip esp32s3 --port /dev/ttyACM0 --baud 921600 write-flash 0x10000 firmware/test/webflasher/firmware/Bruce-EmbedLink-dev-app-0x10000.bin
```

The merged image at 0x0 also rewrites NVS (0x9000), and that **deletes every Bluetooth bond**. After that, the
iPhone has to forget the device (Settings › Bluetooth › Keyboard_4d › Forget) and pair again. Otherwise connections
silently time out. Use the app-only image for updates.

Back to v0.3.0: flash the v0.3.0 app bin at 0x10000, or the merged release bin at 0x0 and then re-pair.
`/embedlink_mem.txt` is harmless on v0.3.0, which ignores it.

## Promote to main

1. Confirm it on the iPhone: pair, Home, Terminal (`top`), the System Monitor screen, Remotes, Wardrive (start, then
   stop from the phone), Notifications.
2. Fork: `git checkout embedlink && git merge --ff-only embedlink-dev`.
3. Re-export `firmware/patches/` (`git format-patch -q 2b6ba4d4..embedlink -o ../patches` after deleting the old
   ones), then empty `firmware/test/patches/`.
4. Merge `dev` into `main` and write release notes.
