# Granola Resource Usage Baseline (for Recor Benchmark)

Captured **2026-12-30 05:07 UTC** on the target machine before building **Recor**.

## Environment

| Field | Value |
|---|---|
| Machine | Apple M1, 16 GB RAM |
| OS | macOS 27.2.1 (Build 26B131) |
| App | Granola `7.971.6` (Electron + Squirrel/Mantle/ReactiveObjC) |
| State | Idle / background (not actively recording a meeting), uptime `15h 25m` |

## Headline Summary

| Metric | Granola `7.971.6` (idle) | Lancet (Blood reference, idle) | Recor (TBD) |
|---|---:|---:|---:|
| **Processes** | **11** | 1 | — |
| **Threads** | **205** | — | — |
| **Physical memory footprint** (`footprint`) | **675.8 MB** | 33.0 MB | — |
| **Resident memory (RSS)** | **444.7 MB** | 15.1 MB | — |
| **Compressed memory** | **~408 MB** | — | — |
| **Cumulative CPU time** | **24m 49s** (over 15h 25m, avg ~2.7%) | 1.26s (over 6h 40m) | — |
| **Instant idle CPU (2s sample)** | **8.7%** | ~0.0% | — |
| **Energy Impact (2s idle sample)** | **8.9** | — | — |
| **Cumulative idle wakeups** | **148,009** (~2.7/s avg) | — | — |
| **Open file descriptors** | **567** | — | — |
| **Mach ports** | **2,424** | — | — |
| **App bundle size** | **364.8 MB** | 3.3 MB (`3.0 MB` binary) | — |
| **Total disk usage (app + data + caches)** | **1,743.9 MB (1.74 GB)** | — | — |

## Per-Process Breakdown (Granola `7.971.6`, idle)

| PID | Role | Phys Footprint | RSS | Compressed | Threads | Ports | Cumulative CPU |
|---:|---|---:|---:|---:|---:|---:|---:|
| 35918 | Renderer | 204.0 MB | 162.8 MB | 88 MB | 17 | 207 | `11:43.18` |
| 35756 | Main (Electron) | 138.0 MB | 90.5 MB | 98 MB | 50 | 516 | `9:27.32` |
| 35914 | Renderer | 113.0 MB | 42.3 MB | 98 MB | 17 | 154 | `0:47.53` |
| 35909 | GPU | 79.0 MB | 21.5 MB | 17 MB | 19 | 200 | `0:13.52` |
| 35966 | Utility: NodeService | 73.0 MB | 33.7 MB | 60 MB | 23 | 107 | `0:22.68` |
| 35986 | Utility: NodeService | 20.0 MB | 14.6 MB | 16 MB | 19 | 213 | `0:05.85` |
| 35913 | Utility: NodeService | 18.0 MB | 17.6 MB | 13 MB | 18 | 260 | `1:26.88` |
| 35979 | Utility: VideoCaptureService | 11.0 MB | 13.4 MB | 7.6 MB | 11 | 380 | `0:03.88` |
| 35910 | Utility: NetworkService | 10.0 MB | 32.4 MB | 4.0 MB | 17 | 119 | `0:34.38` |
| 35978 | Utility: AudioService | 7.0 MB | 11.7 MB | 4.3 MB | 10 | 234 | `0:03.62` |
| 35908 | `chrome_crashpad_handler` | 2.8 MB | 4.3 MB | 2.3 MB | 4 | 34 | `0:00.14` |
| **Total** | **11 processes** | **675.8 MB** | **444.7 MB** | **~408 MB** | **205** | **2,424** | **24m 49s** |

## Disk Footprint Breakdown

| Size | Path |
|---:|---|
| 364.8 MB | `/Applications/Granola.app` |
| 340.5 MB | `~/Library/Application Support/Granola` |
| 429.5 MB | `~/Library/Caches/granola-updater` |
| 357.9 MB | `~/Library/Caches/@granoladesktop-updater` |
| 250.3 MB | `~/Library/Caches/@granolaelectron-updater` |
| 0.9 MB | Other (`com.granola.app` caches, ShipIt, HTTPStorages, plist) |
| **1,743.9 MB** | **Total (1.74 GB)** — over 1.03 GB is leftover updater caches alone |

## Benchmark Methodology Notes (for Recor comparison)

To keep the eventual **Recor vs Granola** comparison apples-to-apples on this same M1 Mac:
1. Measure **idle footprint** using `footprint -p <pid>` (`phys_footprint`, which matches Activity Monitor's Memory column) and `ps -o rss` after sitting open in the menu bar.
2. Measure **active recording + live transcription** separately (Granola cloud transcription + local audio capture vs Recor local TinyASR inference on M1).
3. Include **cold launch to menu-bar ready**, **binary/bundle size** (`.app` and total disk including TinyASR `.tzf` model weights), **idle CPU & wakeups**, and **recording CPU/memory**.
