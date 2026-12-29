# Speech and reliability checks

## Voxa 0.6.1

AirPods Pro were the Mac’s default input and output. Selecting the MacBook Pro microphone in Voxa produced 48 kHz audio. Selecting either AirPods Pro or **System default** produced 24 kHz audio. All three checks produced 16 kHz mono buffers after conversion without a false interruption. The hardware checks inspected formats and counted buffers. No live audio was saved or transcribed.

An offline test recreated the stale recording format in both directions. The practice editor test switched from 48 kHz to 24 kHz between two synthetic dictations and verified the preview and inserted text. With IP networking blocked, 138 optimized tests passed and two optional public dataset benchmarks were skipped. Core ML logged its existing shape diagnostic. Both model manifests and the app signature verified.

While a call was open, macOS presented the built-in microphone as three channels. The audio converter turned that format into silence, so the level meter moved but nothing was transcribed. Those channels are now mixed to mono first. A synthetic test covers three, four and nine channels with any one of them live. Dictation was also confirmed working during a live call.

## Voxa 0.5.4

Pasting was tested by running Voxa’s capture and insertion code against separate test windows, each brought to the front in turn. In 0.5.3, Chrome and a clean VS Code profile were refused with “No focused text field.” WebKit accepted the direct write but no text appeared. With 0.5.4, both dictations reached the page or file in all three, one at a time and with up to three queued. A native text view also took both, and the clipboard was unchanged after the runs. A Chrome password field was refused. A WebKit window with no Paste command left the text for manual copy.

An early 0.5.4 build checked an app’s cursor while that app was still waiting for the clipboard text. With a WebKit window that took 150 ms to handle Command-V, this stalled Voxa’s main thread for 3.3 seconds. Voxa now waits until the text has been read, and the longest stall in the same test stayed under 30 ms.

Chrome read the clipboard even with no field selected, so Voxa counted it as pasted and kept no manual copy. Without a readable cursor, back-to-back dictations in Chrome and VS Code joined without a space. These checks used fixed text and did not record from the microphone or test Safari, Mail, Excel, Discord or Slack directly. Joining lines for an Excel cell and refusing remote desktop apps were not tried in those apps.

## Voxa 0.5.3

Held and hands-free previews both measure 100 × 38 points. The hands-free waveform sits between two 34-point click targets. Offscreen checks verified that both targets move with the Dock, leave the editor focused and disappear on release. The final words stay in place without a finishing label. A simulated double click on × during an earlier queued paste discarded only the live take. The earlier text pasted once and the cancelled take produced no history entry or recovery copy.

With IP networking blocked, 112 optimized tests passed and nine optional tests were skipped. The existing Core ML shape diagnostic appeared. The tests used synthetic audio without opening the microphone. Both bundled model manifests verified and the signing requirement matched 0.5.2. After the switch, one copy of 0.5.3 was running with the idle control visible and Fn selected.

## Voxa 0.5.2

All six preview tests passed. In both modes, offscreen rendering showed blue bars before the first sound and the same low bars after a pause. Simulated speech raised the bars. VoiceOver retained the recording state without an on-screen label. The idle, hover and checkmark images matched 0.5.1 byte for byte.

The signing requirement matched 0.5.1 and both bundled model manifests verified. With IP networking denied, 110 optimized tests passed and nine optional tests were skipped. Core ML logged the existing E5RT shape diagnostic. The tests used synthetic audio without opening the microphone. After relaunch, a single copy of 0.5.2 was running with the idle control visible and Fn selected.

## Voxa 0.5.1

The blank pill measures 46 × 10 points at rest and 50 × 12 on hover. The checkmark circle measures 22 points across, growing to 24 on hover, inside the same 34 × 34 point click target. Offscreen rendering checks verified the blank center, hover feedback, click targets and waveform appearance and disappearance in both recording modes. The display ignores levels below −48 dBFS and clears after three quiet samples. This threshold only affects the display. Loud background sounds can still move the meter.

The signing requirement matched 0.5.0 and both model manifests verified. The optimized test host ran with IP networking denied. All six preview checks passed, along with layout, editor, shortcut and synthetic speech tests. Overall, 110 passed and nine optional tests were skipped, including speaker filtering, timing and dataset benchmarks. Core ML logged its existing E5RT shape diagnostic. The tests did not open the microphone. After relaunch, one 0.5.1 process was running with the idle control visible and Fn selected.

## Voxa 0.5.0

The signed build passed strict signature verification and both model manifest checks. Its signing requirement matched Flow Local 0.4.1. With IP networking blocked for the optimized test host, 116 tests passed and the two optional public dataset benchmarks were skipped. Core ML logged the existing E5RT shape diagnostic. Both model suites completed.

The insertion checks used two AppKit editor windows and simulated app switches. They covered changing the selection while speaking, returning to the original editor, finishing by shortcut or checkmark, choosing the final app’s writing style and retaining text if the cursor moved during processing. The suite also exercised cancellation, queued takes and history. It did not record from the microphone or paste into a live Codex conversation.

On 80 synthetic clips, Parakeet matched 74 exactly and made eight word errors across 404 reference words. The continuous test ran for 1,803 seconds with no missed anchors out of 1,856. These fixtures do not measure accuracy on an individual speaker’s accent.

After relaunch, one copy of Voxa reported version 0.5.0, Parakeet v2 ready, Fn / Globe selected, and both microphone and Accessibility access allowed.

## Flow Local 0.4.1

All 44 focused release checks passed, covering the overlay, shortcuts, sound effects, insertion and practice editor. The debug run with settings layouts passed 97 tests and skipped 16 opt-in tests. The app and both model manifests verified. Its signing requirement matched 0.4.0. The existing Core ML shape diagnostic appeared during release tests without a test failure.

On this Mac the running idle waveform rested 2 points above the bottom edge. When the auto-hidden Dock rose 65 points, the waveform moved up to 73 points, then returned to 2 as the Dock hid. The Dock draws above the overlay during movement. Off-screen tests replayed measured Dock positions and checked that the transcript and finish button stay together. They also checked hover feedback, background opacity and label-free hands-free recording. No microphone recording was needed.

## Flow Local 0.4.0

The signed 0.4.0 app passed strict signature checks and both bundled model manifest checks. Its signing requirement matched 0.3.0. With IP networking denied to the optimized test host, 107 tests passed and the two optional public dataset benchmarks were skipped. Core ML again logged an E5RT shape diagnostic. Both speech and speaker checks completed.

- The input tests use a 145 ms hold threshold and a 350 ms gap from the first release to the second press. Duplicate Fn events drove two hands-free takes through the coordinator. A click on the AppKit checkmark finished one and a subsequent Fn tap finished the other. The test editor received each result once.
- Panel tests checked focus, click-through behaviour, the unavailable state, transcript growth and stale clicks after finishing. Settings rendered in both light and dark appearances.
- The opening cue is a 36 ms sweep. Mixing it into simulated room noise at 10% of its amplitude in four timing cases produced no preview or final words. This check does not measure audibility, Bluetooth latency or the acoustic path from a real speaker to a microphone.
- Across 80 synthetic dictations, 74 matched exactly after normalization. The other six accounted for eight word errors out of 404 reference words. None returned empty text. The 1,803-second continuous synthetic check had zero anchor errors.

Run `sh Tools/check-offline.sh "build/0.4.0/Flow Local.app"` to repeat the checks. The automated suite does not press a physical Fn key, listen to the owner or paste into Codex.

## Flow Local 0.3.0

The tests on this Mac used local synthetic speech and public recordings. They did not open the microphone, enroll the owner or collect text from another app. A word error is an insertion, deletion or substitution against the reference. Capitalization, punctuation and apostrophes are ignored. Digits and spelled-out numbers are different in the corpus comparisons.

All 96 optimized tests passed with the signed 0.3.0 bundle’s models and IP networking denied to the test host. Both model manifests and the strict signature check passed. The macOS signing requirement matched the 0.2.0 bundle. Core ML emitted the same E5RT shape-inference diagnostic seen in 0.2.0 during some model loads. The predictions completed, with no failed test clips. The timers below exclude microphone startup, physical key events and the receiving editor’s paste delay.

### Fast speech

The local review pass runs on finalized audio and compares two slower replays with the original. The table counts differences before formatting. Each row uses the same audio across the columns.

| Recording | Reference words | Parakeet errors | Parakeet with review |
| --- | ---: | ---: | ---: |
| LibriSpeech development speakers, 1.5× | 2,298 | 49 | 48 |
| LibriSpeech evaluation speakers, 1.5× | 2,745 | 67 | 62 |

Accelerating existing audio tests rate sensitivity and cannot simulate all the ways a speaker changes pronunciation at speed.

### Voice filtering

[LibriSpeech test-clean](https://www.openslr.org/12/) supplied 16 deterministic clips per speaker for 40 speakers. For each speaker the test used the first eight seconds of the first clips for enrollment. It then used a separate clip, a different speaker and a mixture with that second voice at 60% amplitude following RMS normalization. The score uses the target speaker’s reference. These are controlled digital mixtures. A live room, echoes and varying microphone distance can behave differently.

With rechecking enabled, 38 of 40 target-only clips and 38 of 40 mixtures gave a match. None of the 40 other-speaker clips matched. The table counts word errors on the same 972 target words.

| Condition | My Voice off | My Voice on |
| --- | ---: | ---: |
| Overlapping speech, review on | 360 | 92 |
| Quiet, review on | 16 | 56 |
| Overlapping speech, review off | 369 | 93 |
| Quiet, review off | 17 | 57 |

Two rejected target clips accounted for 33 missed words in quiet audio. In the short-reply test, 222 of 320 target clips and 0 of 320 other-speaker clips matched. Each contained only the first 0.94 seconds, including any silence. A match means that some speech was accepted, without guaranteeing every word was preserved. Very short holds and quiet rooms can favor turning My Voice off. This filter is an aid for dictation and is unsuitable for authentication.

### Local workflow

- A 99.8-second real-time fixture with 3- and 5-second pauses and review on produced 113 preview updates and matched all 161 reference words. The first preview appeared after 463 ms. Finalization took 84 ms after release. The repeated-phrase test treats “three” and “3” as equivalent.
- A real-time 48 kHz mixture of two system voices, with verification and review on, matched all 17 target words. The first preview appeared after 935 ms and finalization took 221 ms in the release run. The tests also switched speakers after pauses of 520 ms and about one second. No second-speaker speech passed in that fixture.
- The AppKit editor test drives press, preview, release, manual correction, a second hold and Undo. It verifies exactly one final history entry per hold, separate from subsequent edits in the editor. Another test teaches a spelling from two separate edits. Timing tests cover immediate corrections and undo before the next press. Regression cases prevent “can” → “can’t”, “Tuesday” → “Thursday” and “thirteen” → “thirty” from becoming automatic substitutions.
- History checks use disposable storage and keys. They verify the two-field schema, file encryption, backup exclusion, the seven-day boundary on disk and in a running app, paused expiry, deletion, focus changes, lock, a wrong key and explicit recovery. A separate local smoke check created and removed a unique temporary Keychain item with synthetic data.
- Fn tests exercise the in-process event handlers, including duplicate input and a lost key-up. No test injects a physical key or a global paste into the owner’s apps.

### Repeat the 0.3.0 checks

The default suite needs both optional model bundles for speaker testing. Run `sh Tools/check-offline.sh "build/0.3.0/Flow Local.app"` after building. The optional public benchmarks below require the verified `test-clean.tar.gz` from the download instructions near the end of this page. The accelerated sample generator needs FFmpeg on PATH only for development.

```sh
APP="build/0.3.0/Flow Local.app"
python3 Tools/prepare-benchmark.py .build/accuracy/test-clean.tar.gz 16
python3 Tools/prepare-fast.py
for review in 0 1
do
    FLOW_BENCHMARK=.build/accuracy/fast-eval FLOW_REVIEW_TEST="$review" \
        sh Tools/check-offline.sh "$APP" --benchmark-only
done
FLOW_REALTIME_SECONDS=90 FLOW_BENCHMARK=.build/accuracy/fast-eval FLOW_REVIEW_TEST=1 \
    FLOW_SPEAKER_BENCHMARK=.build/accuracy/test-clean FLOW_SHORT_RUNS=8 \
    sh Tools/check-offline.sh "$APP"
```

Run the speaker test with `FLOW_REVIEW_TEST=0` for the unreviewed numbers. The rate test sorts speaker identifiers lexically, uses alternating speakers for development and evaluation and takes clips 7–12 per speaker. Both sets contain 120 clips.

# Historical baseline for Flow Local 0.2.0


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

Prepare a signed app as described in the [developer notes](development.md). Set `APP` to the intended bundle, including the versioned directory when applicable. The default suite runs without downloading any recordings and skips the public-data benchmark until a corpus path is supplied.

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
