# Speech and reliability checks for Flow Local 0.2.0

These results come from an Apple M4 Mac with 16 GB of RAM and macOS 26.5.1. All audio came from public English recordings or the Mac’s built-in synthetic voices. The tests never opened the microphone. Results can differ for a live voice, a Bluetooth device or a particular chat editor.

## Public speech

[LibriSpeech](https://www.openslr.org/12/) is an English audiobook corpus prepared by Vassil Panayotov and collaborators, licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The two test sets contain 5,559 recordings from 73 speakers and about 10 hours 45 minutes of speech.

The individual-clip comparison scores each recording as one hold. The code reads a local FLAC file and uses Flow Local’s audio feed, recognition and finalization code. Apple used the installed Canadian English `SpeechTranscriber` in progressive mode. Parakeet used the bundled English v2 model. The scored text is the recognizer output before cleanup.

| Recordings | Engine | Clips | Reference words | Word errors | Word error rate | Clips matching every word | Failed takes |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| test-other | Parakeet v2 | 2,939 | 52,343 | 1,829 | 3.49% | 1,867 | 0 |
| test-other | Apple Speech | 2,939 | 52,343 | 2,792 | 5.33% | 1,578 | 0 |
| test-clean | Parakeet v2 | 2,620 | 52,576 | 975 | 1.85% | 2,003 | 0 |
| test-clean | Apple Speech | 2,620 | 52,576 | 1,327 | 2.52% | 1,860 | 0 |

Across 104,919 reference words, Parakeet made 2,804 errors (2.67%) and Apple made 4,119 (3.93%). That is 1,315 fewer errors, or 31.9% fewer relative to Apple. Both engines completed every recording in the final comparison.

The long-form comparison joined each speaker’s clips in chapter order without adding silence. It used the 16 kHz samples directly and scored the whole passage, including window boundaries. These are the same recordings grouped differently. The longest passage ran 10 minutes and 3 seconds.

| Recordings | Passages | Words | Parakeet errors | Raw word error rate | Errors after Smart cleanup |
| --- | ---: | ---: | ---: | ---: | ---: |
| test-other | 90 | 52,343 | 1,721 | 3.29% | 1,730 |
| test-clean | 87 | 52,576 | 1,010 | 1.92% | 1,012 |

During development the original fixed overlap gave 2,151 word errors (4.11%) on test-other passages. The final decoder prefers to move the overlap into a quiet gap, settles speech before a long pause and keeps a standalone space token before numbers. The test-clean set was held back until after those changes. The small increase with Smart cleanup is one reason Verbatim is available.

The scorer lowercases text, removes straight and curly apostrophes, and splits on characters other than letters or numbers. It counts insertions, deletions and substitutions using edit distance. The word error rate is total edits divided by total reference words. “Three” and “3” count as different words. A failed take counts as deletion of every reference word. These numbers do not measure punctuation quality or whether instructions were followed correctly.

## Short phrases, pauses and release

- **Immediate release.** Four system voices read 20 examples each. The test trims trailing silence, converts 48 kHz audio, applies Smart cleanup and checks words. Parakeet matched 74 of 80 phrases word for word with 8 word errors in 404 words. Apple matched 71 of 80 with 12 word errors. Neither returned an empty result. Two of the six Parakeet mismatches came from scoring “three” and “3” separately. Two voices said “at three” and were heard as “add three”. The other two substitutions were “say” for “save” and “John” for “done”.
- **Pauses.** The initial 30-minute real-time test missed 22 out of 635 selected words. Replaying the audio showed the model sometimes skipped a phrase when multiple long pauses fell inside one window. The revised test checks the whole transcript. In 30 minutes and 9 seconds with repeated three- and five-second pauses, the preview updated 2,111 times. All 2,921 words matched in order, including all 635 previously checked words. The first preview appeared in 469 ms and the final text arrived 82 ms after release. Peak test-process memory was 104 MiB.
- **Continuous speech.** An accelerated 1,803-second run without the long breaks preserved all 1,856 selected words in order. A separate simulated 30-minute input checked every generated word and the rolling buffer size.
- **Ten warm starts.** Median first preview was 435 ms (maximum 442 ms). Median release to final text was 45 ms (maximum 46 ms). The preview timer runs from the first audio packet to the first text view update. The release timer starts at the end of the fixture and stops when the final transcript returns. Both exclude physical microphone startup, the keyboard, the compositor and the receiving app’s paste delay.
- **Quiet speech.** One synthesized sentence survived a 100-fold reduction in amplitude and a separate run with additive hum and noise. The noise and short click fixtures alone produced no words. This does not guarantee silence under every real-world sound.
- **Editing.** A local speech test drove the press and release handler, updated the real preview text view, inserted into an AppKit practice editor, removed a word, dictated the replacement and undid just the second hold. It used no global key injection or system clipboard. Other tests cover target checks, uncertain writes, password fields, clipboard restoration on isolated pasteboards, cancellation, permission-independent practice and back-to-back holds.

## Offline and packaging checks

All 66 optimized tests passed with the packaged model and optional checks enabled. The app and tests share the same source and model. The test host has inbound and outbound IP networking denied. This restriction is scoped to the test process and its children. It does not switch off networking for the entire Mac. Apple speech can use separate system processes.

An Apple-only bundle also built without a model cache. The packaging check verifies the model hashes, property list, signature and signing requirement. A deliberately invalid signing identity left a disposable previous bundle unchanged. A subsequent successful update retained the previous executable and both bundles passed strict signature validation.

## Limits observed

- Cold Core ML preparation can take several seconds. On this Mac Core ML sometimes emitted an E5RT shape-inference diagnostic while loading the converted model. Predictions and the recognition tests completed despite that diagnostic.
- With several benchmarks running, Apple speech hit the previous three-second finalization deadline on one clip. Five targeted replays of that clip and its neighbors completed. The fallback now allows up to eight seconds after the microphone closes, returning as soon as Apple delivers a result. The full test-other rerun finished without failures. Its slowest clip took 1.78 seconds. The transient stall did not recur, so this run alone cannot establish its cause.
- The tests do not prove a physical microphone’s first or last captured sample, the system-wide shortcut in another app or a specific app’s acceptance of Command-V. A real Codex composer paste was confirmed on 0.1.2. Recheck after a signing, macOS or editor change.

## Reproduce

Prepare a signed app as described in the [README](README.md). Set `APP` to the intended bundle, including the versioned directory when applicable. The default suite runs without downloading any recordings and skips the public-data benchmark until a corpus path is supplied.

```sh
APP="build/Flow Local.app"
if [ -d "build/0.2.0/Flow Local.app" ]; then APP="build/0.2.0/Flow Local.app"; fi
sh Tools/check-offline.sh "$APP"
FLOW_REALTIME_SECONDS=1800 sh Tools/check-offline.sh "$APP"
```

To reproduce the public-data checks, fetch both archives once. The checksums are [published by OpenSLR](https://www.openslr.org/resources/12/md5sum.txt). The archives and extracted clips are development-only data under `.build/accuracy` and never enter the app or Git.

```sh
set -e
mkdir -p .build/accuracy
for split in test-other test-clean
do
    archive=".build/accuracy/$split.tar.gz"
    curl -q -fL --proto '=https' "https://www.openslr.org/resources/12/$split.tar.gz" -o "$archive"
    expected=fb5a50374b501bb3bac4815ee91d3135
    if [ "$split" = test-clean ]; then expected=32fa31d27d2e1cad72775fee3f4849a9; fi
    test "$(md5 -q "$archive")" = "$expected"
    python3 Tools/prepare-benchmark.py "$archive" 10000
    for engine in parakeet parakeet-long apple
    do
        FLOW_BENCHMARK=".build/accuracy/$split" FLOW_BENCHMARK_ENGINE="$engine" \
          sh Tools/check-offline.sh "$APP" --benchmark-only
    done
done
```

For a quicker comparison, replace `10000` with `5` to select up to five deterministic clips per speaker. Use all clips for a continuous-chapter comparison. The timing tests count “3” and “three” as equivalent in the repeated speech sample. The public corpus scorer always keeps the literal distinction.
