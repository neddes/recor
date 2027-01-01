# Optional Metal acceleration for Zipformer and Zapformer

Run from the repository root on Apple Silicon with Blood 0.0.29 and Xcode command line tools.

```sh
bash scripts/metal/build.sh
build/recor-metal-stack config set gpu_acceleration true
build/recor-metal-stack transcribe sample.wav --lang en --fast --json > result.json
```

Metal is part of the regular macOS build. The shortcut above builds a separate CLI without installing the app. The setting is shared with the app and defaults to off. Set it to false to return to CPU decoding. Set `RECOR_METAL_STATS=1` to print the number of GPU encoder calls and transformer stacks on standard error.

To compare both modes without changing personal settings, run `uv run scripts/bench-fleurs.py` after building the CLI. Run `bash scripts/bench-partial.sh` for preview latency. Both use temporary configuration folders and existing local models.

The Dutch Zapformer path handles four heads with query width 48, position width 4 and value width 64. It uses Swash in the front end, gated values, running means and causal sequence normalization inside the stacks. Masked chunk encoding stays on CPU. The model and weight cache are scoped to transcription jobs. Metal pipelines are initialized on first use and retained for reuse.

Each worker submits three 3×3 convolutions, one depthwise convolution and two pointwise projections together. Metal Performance Shaders does the matrix products. Custom FP32 kernels prepare input windows, apply activation functions and compute the depthwise convolution. Two workers can submit at once. For full-context recognition, each transformer stack uses one additional command buffer. The layers share GPU buffers within a stack for relative attention, nonlinear attention, self-attention, feed-forward layers, convolution, normalization and residual connections. The CPU still handles position features, transitions between stacks, voice detection and decoding. The model loader packs extra FP32 weights, and the Metal matrix cache verifies their contents before reuse. The normal implementation handles unsupported shapes and devices.

## Earlier M1 measurements with only the front end on Metal

The Daily, Savannah Bananas encore, minutes 3–27. Mono 16 kHz PCM WAV SHA-256 `8c559ecf32bc323c7c7dab557850b19192a6b05f87ebb252b74effecf7bbadd4`. Timings include process startup and JSON output. Both modes use English and beam width 4.

| Mode | Wall time in seconds |
| --- | --- |
| Original sequential | 163.596 |
| Parallel CPU, earlier runs | 20.506, 20.767, 20.687 |
| Parallel CPU, fresh check | 20.639 |
| Parallel CPU with Metal front end | 16.001, 16.104, 15.854 |

All 123 GPU jobs completed in each full run. The complete segment arrays including words and timestamps matched the fast CPU result. This checks consistency only. The fast CPU result differs from the original sequential transcript.

On the first 45 seconds the first Metal invocation took 1.594 s. Three subsequent fresh processes took 0.869, 0.938 and 0.858 s, compared with 1.101, 1.043 and 1.126 s for CPU. Shader caching may affect first use.

## Full transformer benchmark on the same M1 and WAV

The previous front-end build took 16.741 s on a fresh check. The first transformer prototype took 10.323, 10.121 and 10.337 s. One run changed three words. The revised build caches matrix weights and uses MPS for the nonlinear attention value product.

| Final run | Whole process (s) | Peak RSS (MiB) |
| --- | ---: | ---: |
| 1 | 10.087 | 862 |
| 2 | 9.331 | 847 |
| 3 | 9.265 | 870 |
| 4 | 9.267 | 843 |
| 5 | 10.051 | 869 |

All five runs returned the same text and all 103 segments with identical word times as the fresh front-end baseline. Each ran 123 front-end calls and 738 GPU stacks. Median throughput was 154 times real time. Process RSS excludes some GPU allocations. The earlier instability has no confirmed cause. This is a single English recording, with no ground-truth accuracy measurement.

## Idle memory on M1

The menu bar app disables the macOS large allocation cache at launch. The login agent copies the bundle's launch environment. After each recording, Recor asks the allocator to return unused pages once the decoder and model are out of scope. A direct CLI invocation keeps the system allocator defaults and exits after the job.

For a headless check, run the sequential Metal decoder three times in one process on the same 45-second FLEURS clip. After each call returns, call `std.mem.trim_heap()`, wait three seconds and sample `TASK_VM_INFO.phys_footprint`. Repeat in a fresh process with `MallocLargeCache=0`. These measurements include the test process and exclude the app interface.

| Language | Default footprint (MiB) | Cache disabled (MiB) |
| --- | --- | --- |
| Dutch | 406.5, 390.2, 441.9 | 10.6, 11.0, 11.0 |
| English | 357.0, 492.0, 440.7 | 13.7, 14.2, 14.2 |

A separate Dutch launch through Launch Services measured 11.5, 11.7 and 11.8 MiB. Metal buffers accounted for about 0.4 MiB after each job in both modes. Physical footprint differs from resident size, which remained around 73 MiB with the cache disabled.

In a separate timing check with three fresh processes per setting, median Dutch time increased from 1.84 to 2.70 seconds. English times varied and the medians were 2.25 and 2.03 seconds. Both clips produced identical text across allocator settings. Recheck on longer recordings before extrapolating these timings.

## Dutch decoder and beam widths on M1

Run `uv run scripts/bench-fleurs.py --beams` for the fast Metal sweep. Each language uses 50 read sentences from FLEURS, about eight minutes of audio. The report in `build/fleurs/beams.json` includes wall times for three fresh processes per setting and word error rates (WER). The table shows medians for the optimized CLI, including model load and JSON output. These timings apply to completed files with a fixed language.

| Beam | Dutch time | Dutch WER | English time | English WER |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 3.994 s | 14.67% | 2.708 s | 10.47% |
| 2 | 4.444 s | 14.22% | 3.264 s | 10.84% |
| 3 | 4.829 s | 13.78% | 3.451 s | 10.56% |
| 4 | 5.220 s | 13.60% | 3.353 s | 10.47% |

The TDT decoder shares states for identical token sequences. It keeps frame alignments separately. The biggest speed gain came from transposing the vocabulary projection once at model load. A separate prototype used a cached Metal matrix for the same projection. It needed 14,478 synchronous submissions for Dutch beam 4. The production path uses Accelerate on the CPU for this step and Metal for the encoder when enabled.

All 24 optimized runs matched the original text at the same beam width. Beam 4 matched the original word times in both languages. In one Dutch beam 2 run, three words had timing differences of up to 200 ms. In one English beam 3 run, nine words differed by up to 40 ms. Equal WER across two settings does not imply identical text.

For comparison, the original fast Metal beam 4 medians were 10.427 s for Dutch and 3.195 s for English. The Dutch Metal decoder prototype took 13.122 s (median of three). A single optimized CPU-only beam 4 run took 7.660 s for Dutch and 6.933 s for English. No live recording or app startup is included.

## Automatic imports and meeting completion on M1

Run `uv run scripts/bench-fleurs.py --imports` after building the CLI. This uses a temporary Recor home and existing models, disables AI enhancement and checks the saved sample count and audio file. The report goes to `build/fleurs/imports.json`.

Each import below used the same 50-sentence FLEURS file as the beam sweep, a fixed language, Metal and beam 4. Wall times include copying the input, transcription, saving the note and compressing the audio. The comparison uses the median of three CLI imports per version with no app connected to the temporary home.

| Language | Sequential | Automatic | WER before | WER after |
| --- | ---: | ---: | ---: | ---: |
| Dutch | 11.703 s | 5.746 s | 13.16% | 13.60% |
| English | 14.972 s | 3.928 s | 10.75% | 10.47% |

A separate simulation used 180 seconds of microphone audio and the first 90 seconds of the same speech on the system channel. After 25 seconds per channel went through the live decoder, the test marked both files complete. The remaining transcription took 4.93 s sequentially and 2.91 s with batching in Dutch, and 6.63 s and 2.90 s in English. Starting with both files complete to simulate recovery took 6.11 s and 3.01 s in Dutch, and 8.19 s and 2.09 s in English. These are single runs of the transcription loop, excluding note storage and enhancement. Both speaker labels and the original channel timelines were checked. This simulation measures a large backlog. A meeting already caught up at stop continues with the existing live decoder.

## Dutch and English in the same recording

Run these commands from the repository root on macOS with both model packs installed. The benchmark reuses the [Google FLEURS](https://huggingface.co/datasets/google/fleurs/tree/70bb2e84b976b7e960aa89f1c648e09c59f894dd) samples (CC BY 4.0) from the single-language benchmark. It joins complete clips without adding silence, saves each WAV and reference timeline in `build/mixed`, and uses a temporary Recor home for imports.

```sh
bash scripts/metal/build.sh
uv run scripts/bench-mixed.py --label current
uv run scripts/bench-mixed.py --label current --holdout
```

Use `--binary /path/to/recor --label baseline` with both commands to compare another build. The test uses Auto, Mixed languages, Dutch and English, Metal, beam 4 and no AI enhancement. It times the whole import including note and audio storage. Each row uses separate clips. The uneven turns contain one to four sentences each.

| Switching pattern | Audio | Sequential median | Parallel median | Sequential WER | Parallel WER |
| --- | ---: | ---: | ---: | ---: | ---: |
| Every sentence | 219.26 s | 12.101 s | 4.082 s | 9.20% | 10.18% |
| Every four sentences | 230.32 s | 12.444 s | 5.114 s | 10.60% | 12.14% |
| Uneven turns | 161.98 s | 10.575 s | 3.725 s | 10.74% | 9.46% |

On the M1, both builds assigned the correct majority language to all 64 clips in each of three runs. This score uses overlap with the saved transcript lines. It can miss a wrong word or a late switch within a clip. WER uses the entire transcript and the same normalization as the single-language benchmark. Spliced read speech does not test simultaneous speakers, background noise or switches within a sentence.

Across the three recordings, sequential decoding made 144 word edits in 1,421 reference words (10.13% WER). Parallel decoding made 152 (10.70%). A low-confidence or empty GPU result in a mixed batch gets a CPU retry before language comparison. Earlier tests without the retry occasionally selected the wrong language for a whole phrase.

A two-channel simulation used the 219-second alternating recording on the microphone channel and its first 90 seconds on the system channel. After processing 25 seconds per channel live, remaining transcription took 13.42 s sequentially and 5.97 s in parallel. Starting with both files complete took 15.56 s and 5.09 s respectively. These are single runs excluding note and audio storage. Both languages appeared on both channels and the transcript was in time order.
