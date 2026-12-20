#!/usr/bin/env python3
"""Compare local models on a synthetic call. Requires macOS, Python 3 and FFmpeg.
From the repository root, build Transcriber in release mode with Metal support
and prepare both models first. No personal recordings are read.
"""
from pathlib import Path
import re
import statistics
import subprocess
import sys
import tempfile
import time
import wave

binary = Path(__file__).resolve().parents[1] / 'Transcriber/.build/release/meeting-transcriber'
turns = [
    "Before we start the design review, can you check the release date? My notes say Wednesday, but the calendar invite still says Friday. I need to tell the support team this afternoon.",
    "Friday is correct. We found two bugs in the checkout flow. The first one only happens when someone changes the shipping address after applying a discount code.",
    "Does that affect existing orders as well? Lena sent me a screenshot from the mobile app this morning. It showed the old address on the receipt.",
    "That is the second bug. Marco is fixing the receipt now. We should have a new build ready by Thursday morning, just in time for the test session.",
    "Great. I will move the launch to Friday and send the new timeline to support. Who is going to update the instructions in the help center?",
    "I can do that after lunch. Please ask Priya to send me the new screenshots before noon. We also need a short video for the release notes.",
    "I have one more question about the budget. Does the estimate include the extra day of testing, or do we need to ask for approval again?",
    "We have enough time left in the original estimate. Let's meet again tomorrow at ten to check the fixes and make a final decision about Friday.",
]


def words(text):
    return re.findall("[a-z0-9']+", text.lower().replace("’", "'"))


def errors(ref, hyp):
    row = list(range(len(hyp) + 1))
    for i, a in enumerate(ref, 1):
        next_row = [i]
        for j, b in enumerate(hyp, 1):
            next_row.append(min(row[j] + 1, next_row[-1] + 1, row[j-1] + (a != b)))
        row = next_row
    return row[-1]


def fixture(folder):
    with wave.open(str(folder / 'recording.wav'), 'wb') as out:
        out.setparams((1, 2, 16000, 0, 'NONE', ''))
        for i, text in enumerate(turns):
            voice = ('Samantha', 'Daniel')[i % 2]
            audio = folder / f'{i}.aiff'
            subprocess.run(['say', '-v', voice, '-r', '165', '-o', audio, text], check=True)
            out.writeframes(subprocess.check_output([
                'ffmpeg', '-v', 'error', '-i', audio, '-ac', '1', '-ar', '16000', '-f', 's16le', '-']))
            out.writeframes(bytes(16000))  # half a second between turns
        return out.getnframes() / out.getframerate()


def main():
    results = {'nano': [], '2b': []}
    for model in results:
        subprocess.run([binary, '--check', '--model', model], check=True)
    ref = words(' '.join(turns))
    with tempfile.TemporaryDirectory() as work:
        length = fixture(Path(work))
        print(f'{length:.2f} seconds, {len(ref)} reference words')
        for n in range(4):  # warm up each model once, alternate the order
            for model in (reversed(results) if n % 2 else results):
                start = time.perf_counter()
                run = subprocess.run([binary, work, '--model', model, '--language', 'en',
                                      '--mode', 'verbatim', '--speaker', 'Speaker'],
                                     stdout=subprocess.PIPE, text=True, check=True)
                elapsed = time.perf_counter() - start
                if n == 0:
                    print(run.stdout)
                    continue
                plain = re.sub(r'^\*\*\[.*?\].*?\*\*\s*', '', run.stdout, flags=re.MULTILINE)
                if not plain.strip() or 'Speaker ' in plain:
                    sys.exit('Check the transcript format before scoring')
                count = errors(ref, words(plain))
                results[model].append(elapsed)
                print(f'{model} run {n}: {elapsed:.2f}s, {count} edits, WER {count / len(ref):.2%}')
        for model, times in results.items():
            print(f'{model} median: {statistics.median(times):.2f}s')


if __name__ == '__main__':
    main()
