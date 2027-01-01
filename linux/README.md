# Recor on headless Linux

Run `./linux/build.sh` from the repository on Linux with Blood 0.0.29, Clang 16+ and OpenBLAS development libraries. It compiles `build/recor-linux` with the project's Blood TinyASR engine, notes, models and AI modules. The temporary Linux workspace replaces the Mac hotkey data type and links OpenBLAS for the same matrix operations. The Mac build is unchanged.

Install FFmpeg, curl, gzip and bash. Set `RECOR_FFMPEG` if FFmpeg is outside /usr/bin. Two OpenBLAS threads are a good starting point. Put the executable on PATH as recor.

```sh
recor models list
recor models download en-es-it-pt
recor models download nl-sv-no-da-is-af
recor transcribe example.m4a --lang en --json
recor import example.m4a --title Example
recor notes search Example
recor notes search "Veldhoven" --fuzzy --json
recor notes list --today
recor notes latest --deduplicate
recor notes show NOTE_ID --deduplicate --json
recor notes export NOTE_ID
recor notes clip NOTE_ID --from 00:10 --duration 15 --output clip.wav --json
recor vocab add "Nordveld Systems"
recor config set language nl
recor ask "What was decided?" --note NOTE_ID
```

Transcribe returns text without saving a note. Import saves a transcript and leaves the source in place. Imports and stopped recordings use parallel decoding. When multiple languages are active, Recor checks speech between pauses and compares uncertain readings across models. The archive is local to `~/.config/recor`. Set `RECOR_HOME` to an alternate home for isolated tests. Auto mode prefers English and Dutch unless auto_languages is set. Ask and enhance use the existing provider settings. With a configured API key they can send note content to the selected provider. Transcription itself stays local.

## Recording

An active systemd user manager and an explicit Linux audio input are required. For a test with no microphone, use a local speech recording longer than ten seconds.

```sh
RECOR_SOURCE="file:$PWD/example.wav" recor record start "Playback test" --lang en
recor status
sleep 6
recor record stop --json
recor notes audio NOTE_ID
```

The status must show an active recording. Stop must return a note with transcript segments. The audio path should refer to a retained WAV. For a real Linux source set RECOR_SOURCE to pulse:SOURCE or alsa:DEVICE. Capture uses one mono stream. Stop waits for transcription. If transcription fails, the WAV and pending record remain for another stop attempt.

No Mac audio, Mac archive sync, live captions, automatic meeting detection, GUI, speaker split or asynchronous import. `open`, `prompt` and `self-shot` exit with an explicit "not supported on headless Linux" error. `notes clip` uses FFmpeg for non-WAV files and reads WAV files directly. Choose the machine that owns the input. Avoid simultaneous recording commands across alternate homes because the service is per user.

Run `./linux/test.sh` after building for isolated note and argument checks. Supply an English audio file and an expected phrase to also test transcription and import, for example `./linux/test.sh example.m4a "hello world"`. This copies installed speech models into a temporary archive and uses no microphone.
