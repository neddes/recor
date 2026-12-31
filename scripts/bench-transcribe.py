"""Compare complete Recor CLI runs without storing transcript content."""

import argparse
import json
import statistics
import subprocess
import time


def measure(binary, path, fast):
    command = [binary, "transcribe", path, "--lang", "en", "--beam", "4", "--json"]
    if fast:
        command.append("--fast")
    start = time.perf_counter()
    data = subprocess.check_output(command)
    seconds = time.perf_counter() - start
    result = json.loads(data)
    end = 0
    count = 0
    for segment in result["segments"]:
        for word in segment["words"]:
            if word["start"] < end - 0.001 or word["end"] <= word["start"]:
                raise ValueError(f"Invalid timestamps at word {count + 1}")
            end = word["end"]
            count += 1
    print(f"{'fast' if fast else 'default'}  {seconds:.3f} s  {count} words", flush=True)
    return seconds, result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("audio")
    parser.add_argument("--binary", default="build/recor")
    parser.add_argument("--baseline", help="Optional original binary")
    parser.add_argument("--runs", default=3, type=int)
    args = parser.parse_args()
    if args.runs < 1:
        parser.error("--runs must be positive")
    times = [[], []]
    outputs = [None, None]
    duration = None
    for i in range(args.runs):
        for fast in (i % 2, 1 - i % 2):
            binary = args.binary if fast else (args.baseline or args.binary)
            seconds, result = measure(binary, args.audio, fast)
            if duration is not None and duration != result["audio_seconds"]:
                raise ValueError("Audio duration changed")
            duration = result["audio_seconds"]
            if outputs[fast] is not None and outputs[fast] != result["segments"]:
                raise ValueError("Repeated runs produced different segments")
            outputs[fast] = result["segments"]
            times[fast].append(seconds)
    normal, quick = map(statistics.median, times)
    print(f"{duration:.2f} s audio, median {normal:.3f} s vs {quick:.3f} s, {normal/quick:.2f}x")


if __name__ == "__main__":
    main()
