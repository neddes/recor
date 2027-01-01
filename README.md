# Recor

**A macOS meeting notepad that transcribes calls on the Mac itself. Written in [Blood](https://blood-lang.org/).**

Inspired by Granola, with the same interface package (`pkg/macui`) as [Lancet](https://github.com/neddes/lancet).

![Recor Workspace](docs/screenshots/01-recor-notes.png)

- **No bot in the call.** Recor records your microphone (`Me`) and the Mac's sound (`Other`) side by side.
- **Transcribed on the Mac.** [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR) by Telegram, ported to Blood in `pkg/tinyasr`, writes sentences while people talk. TinyLID detects the language: it expects your Mac's languages, and picks another installed one only when it is near certain. When your Mac lists several (English and Dutch, say), Auto listens in all of them during warm-up; once one language clearly dominates (≥ 70% of speech time after 15 s of speech), Recor decodes only that language unless TinyLID's odds signal a sustained switch, cutting decode time while still following genuine language changes. Very short remarks in another language are where it can still go wrong; explicit `--lang` (or Settings / the dock language button) locks a single language and skips language detection entirely. Settings → TinyASR → Advanced → Mixed languages turns per-sentence switching off.
- **Echoes can be hidden.** Without headphones the microphone also hears the other side, so their words can appear twice. `recor notes show <id> --deduplicate` leaves out the sentences of `Me` that repeat what `Other` says at that moment. Short replies and your own words stay, also in the same paragraph. It only changes what is shown: the saved note and audio keep everything.
- **Local vocabulary.** Add names, companies and technical terms in Settings → TinyASR → Advanced or with `recor vocab add` (nothing is built in, and the list stays on your Mac). They steer the Accurate decoding setting, and near misses are corrected afterwards: "Noordveld" becomes "Nordveld" where it's written as a name, while ordinary words that happen to look like one stay as they are. A line corrected afterwards keeps its first wording in `raw_text` (`--json` or `--raw`). It helps, but doesn't catch every misheard name.
- **A recording isn't lost.** Audio is written to disk four times a second. After a crash, a quit or a missing model, Recor finishes the transcript at the next launch. When the disk is full it keeps the audio in memory and keeps trying.
- **The audio stays.** Every recording is kept as one M4A file (a WAV if macOS can't compress it), about 32 MB an hour for a call, with you more to the left and the others more to the right. `Audio` next to the note's title shows it in Finder, and `recor notes clip` extracts a playable PCM WAV excerpt by transcript timestamp without printing audio bytes. Deleting a note deletes its audio.
- **Takes files too.** Drop audio or video files on the window, or run `recor import`: each becomes a new note with its transcript. WAV, M4A, MP3, FLAC, AIFF, CAF, Ogg and Opus (WhatsApp voice messages), and the sound of MP4 and MOV. WebM isn't supported. Nobody is named in the transcript, because one file has all voices together. The file itself stays where it is.
- **Notices calls.** When Zoom, Teams, FaceTime, Slack, Discord, Webex, WhatsApp or a browser uses the microphone, a pill below the menu-bar icon offers to record. When Screen Recording permission is already granted, Recor reads the meeting window title locally (stripping browser noise) instead of falling back to generic titles like "Call in Google Chrome", never replacing a title you wrote. Dictation tools and other recorders don't trigger it.
- **Notes stay yours to write.** Type during the call; with an AI model connected, `Enhance` combines your notes with the transcript, and `Ask Recor` (`⌘J`) answers from all meetings. Without one there are no enhanced notes, and `Ask Recor` quotes lines that match your question. Choose OpenAI, Ollama or another compatible service in Settings; your notes and transcript are then sent there, and only there. Each service keeps its own key.
- **Works from the command line**, for people and coding agents. Every command takes `--json`.

| Enhanced Notes + Ask Recor (`⌘J`) | Transcript + Quick Actions (`⌘K`) |
| --- | --- |
| ![Enhanced](docs/screenshots/02-recor-enhanced-ask.png) | ![Palette](docs/screenshots/03-recor-transcript-palette.png) |

| Speech models (`⌘,`) | Recording pill |
| --- | --- |
| ![Models](docs/screenshots/04-recor-prefs-tinyasr.png) | ![Live Pill](docs/screenshots/05-recor-live-pill.png) |

---

## Recor vs. Granola Benchmarks

Measured on a 13-inch M1 MacBook Pro (16 GB, macOS 27.2.1). Full Granola idle baseline is in [docs/granola-baseline.md](docs/granola-baseline.md).

| | Granola `7.971.6` | **Recor `0.1.0`** |
| --- | ---: | ---: |
| App bundle | 364.8 MB | **1.8 MB** |
| Disk, all included | 1,743.9 MB | **88 MB** (app, English and Dutch models, voice and language detection) |
| Processes, idle | 11 | **1** |
| Memory footprint, idle | 675.8 MB | **28 MB** |
| Memory while transcribing | not measured | 310–450 MB over 10 minutes, without steady growth |
| CPU during non-stop speech | not measured | about half of one core with both sides talking at once in two languages |
| 20 s of English, detected and transcribed | in the cloud | 3.5 s |
| 14 s of Dutch, detected and transcribed | in the cloud | 2.3 s |
| Transcript after Stop | not measured | 6 s after a 10-minute call: most of it is written during the call |
| `recor status` | none | 30–50 ms |

---

## Permissions

Recor asks for the microphone at the first recording. For the other side of the call, allow Recor under System Settings → Privacy & Security → Screen & System Audio Recording, then open it again. Without one of the two it records what it can and says so. macOS ties both to the app's signature, so `build.sh` signs with a certificate from your keychain (or `RECOR_SIGN_ID`).

## Shortcuts

`⌃⌥R` starts or stops a recording and `⌃⌥E` shows Recor, in any app. Recor is in the Dock and `⌘Tab` like any app; with its window closed it stays in the menu bar, and `⌘Tab`, Spotlight or Raycast opens it again. While Recor is in front: `⌘N` new note, `⌘R` record into the open note, `⇧⌘G` enhance, `⌘J` ask, `⌘K` quick actions, `⌘1`–`⌘3` switch views, `⇧⌘C` copy as Markdown.

## Command line

`./scripts/build.sh` builds `build/Recor.app` and links `~/bin/recor`. `record`, `open` and `prompt` open the app when it isn't running.

```sh
recor                                   # open Recor
recor status --json                     # recording, sources, live text, detected call, unfinished recordings
recor record start "Customer Sync"      # answers once it knows which sources are really recording
recor record stop                       # waits for the transcript and prints the note (--no-wait doesn't)
recor open <note-id>
recor prompt show "Google Meet"

recor import interview.m4a              # a new note with its transcript, which it prints
recor import memo.opus --title "Memo" --lang nl

recor transcribe call.mp3 --json        # only the text, no note; detects the language
recor transcribe call.wav --lang en --beam 1
recor transcribe call.wav --lang en --fast  # parallel transcription for a completed file

recor notes list [--today]              # list notes, or only today's (local date)
recor notes latest [--deduplicate]      # show the most recent note
recor notes show <id> [--deduplicate] [--raw]
recor notes search "margin floor"
recor notes search "Veldhoven" --fuzzy  # ranked fuzzy matches with snippets and timestamps
recor notes export <id> [--deduplicate]
recor notes audio <id>                  # where its audio files are
recor notes clip <id> --from 07:05 --duration 20 --output clip.wav
recor notes clip <id> --from 07:05 --to 07:25 --output clip.wav --json
recor enhance <note-id> --template customer
recor ask "What is the margin floor?"

recor models list
recor models download fr-de             # brings voice and language detection along
recor config set gpu_acceleration true  # macOS Metal, off by default
recor config set language nl            # lock default language (or auto)
recor vocab add "Nordveld Systems"      # local names/terms for beam biasing & safe correction
recor vocab list | remove "<term>" | clear
recor notes clip --help                 # --help works on any command or subcommand
```

In macOS Settings → TinyASR → Advanced, **GPU acceleration** enables Metal for supported Zipformer and Zapformer models, including English and Dutch. It applies when a recording, import or file transcription starts. The model weights use extra memory during transcription. Recor clears its Metal weight cache after the job. Linux uses CPU decoding.

For completed files, `--fast` processes up to eight pieces in parallel. It cuts near pauses and skips live turn detection. This uses more memory and can change words, punctuation and timestamps near cuts. Select one language with `--lang en` or `--lang nl`. With Auto and Mixed languages enabled, Recor uses TinyLID to check speech between pauses before decoding pieces in parallel. Each channel keeps its own language history. If the language or transcript is uncertain, Recor compares results from the active speech models. A short switch without a pause can still be missed.

On macOS, imports and recovered recordings use parallel processing automatically for each channel with at least 20 seconds of audio. Live captions continue as before. When you stop, a channel with at least 40 seconds left to read finishes the open sentence near a pause and processes the remaining audio in parallel. Recor keeps completed lines and the original speaker labels. A shorter backlog stays on the live decoder. These rules also apply when Auto loads multiple languages.

Run `python3 scripts/bench-transcribe.py call.wav --binary build/Recor.app/Contents/MacOS/recor` to compare both modes in English with beam width 4. The script times the full command, checks word times and checks that repeated runs produce the same segments.

Notes are JSON files in `~/.config/recor/notes`, their audio M4A files in `~/.config/recor/audio`, and unfinished recordings WAV files in `~/.config/recor/recordings`. `RECOR_HOME` moves all of it, which is how the tests and screenshots avoid your notes: `RECOR_HOME=$(mktemp -d) recor self-shot docs/screenshots`.

---

## Architecture

- `pkg/macui/`: AppKit wrappers, theme, controls, menu rows and the local socket, shared with Lancet.
- `pkg/tinyasr/`: the speech models. Feature extraction, weights, Zipformer2 and Zapformer encoders, transducer search, end-of-turn detection, Silero VAD, TinyLID, and `transcriber.blood`, which turns a stream of audio into sentences.
- `src/`: notes, recordings on disk, settings, AI requests, and the app in `src/mac`. `audio.blood` holds the recording pipeline: callbacks → writer → files → transcriber → note.

## Build from Source

Requires macOS 15+ (Apple Silicon) and the [Blood](https://blood-lang.org/) compiler (`v0.0.29`).

```sh
git clone https://github.com/neddes/recor.git
cd recor
./scripts/build.sh            # run tests, check, lint, and build build/Recor.app
./scripts/build.sh --run      # build and launch Recor.app
./scripts/build.sh --install  # build and move it to /Applications/Recor.app, where Spotlight and Raycast find it
```

The speech models aren't in the repository. Download the ones for your languages in Settings → TinyASR, or from the command line:

```sh
recor models list
recor models download en-es-it-pt
```

## License

Recor is free and open source under the [MIT license](LICENSE). `pkg/tinyasr` is a port of Telegram's TinyASR and stays under the [Apache License 2.0](pkg/tinyasr/LICENSE); its [NOTICE](pkg/tinyasr/NOTICE) names the sources. The models are downloaded from their publishers and have their own terms.

Recor isn't affiliated with Granola or Telegram.
