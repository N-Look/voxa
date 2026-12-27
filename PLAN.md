# Voxa · Local dictation for Mac

**Hold to speak. Release to paste.** A small, read-only preview shows what the Mac hears while you dictate in English. If you spot a mistake, let go, fix it where you’re typing, then hold the key again to continue at your current cursor.

## Implementation in 0.5.0

Voxa keeps Flow Local’s storage and signing identity. You can move between apps while speaking. Releasing the key, tapping again in hands-free mode, clicking the checkmark or choosing Finish and Paste selects the focused text field and its writing style. The insertion still checks the captured destination before writing. See the [current guide](README.md).

## Implementation in 0.4.0

The same shortcut now supports holding or double-tapping. A quick tap shows the control without starting capture. Double-tap for hands-free, then tap once or click the checkmark to finish. The small idle waveform is also a hands-free start button. The transcript stays read-only and click-through. Sound effects follow microphone activity. The idle indicator and sounds each have an independent switch under Dictation. See the [current guide](README.md) for Fn setup.

## Implementation in 0.3.0

The [current guide](README.md) supersedes the historical privacy and storage assumptions below. Fn / Globe is optional. Parakeet can recheck fast speech. The local dictionary can learn a spelling corrected twice in verified fields. My Voice uses an optional eight-second enrollment. History retains only the final text and time for seven days. Both features use separate encrypted files and local Keychain items. No audio recordings are saved.

## Implementation in 0.2.0

The original plan below describes the 0.1 release. The core interaction is unchanged. Voice capture ends on release. The preview cannot be edited, clicked or used to send anything. Correct words where they were inserted, then hold again.

The newer build adds the following choices.

- The local build can fetch checksum-pinned Parakeet v2 weights once and package them inside the signed app. Parakeet is the default in that bundle. The app itself never downloads a model. An Apple-only build still works when suitable English assets are already present.
- Overlapping windows follow quiet gaps. A long pause settles the preceding phrase in memory while the current hold stays open. Only a release or an explicit finish can cause automatic insertion.
- Smart cleanup handles some English restarts and corrections after release. Light and Verbatim are available. Local dictionary, snippets and per-app styles are optional. Corrections never change a previous hold.
- Hands-free mode is optional. A practice editor supports the same release, edit and resume workflow without sending anything to another app.
- The most recent original and formatted text are recoverable in memory for one minute by default. You can turn this off. Failed or uncertain insertions remain separately available for manual copy until copied, discarded or quit.

See the [current instructions](README.md) and [measured checks](BENCHMARKS.md) for shipped behaviour and what still needs testing with a real microphone.

## Original 0.1 plan

### What using it should feel like

Imagine dictating an email. You say “Let’s move the review to Thursday” and see “Tuesday” in the preview. Release the key. The whole phrase lands in the email, including “Tuesday” if the recognizer still got it wrong. Delete that word in the email, then hold the key and say “Thursday at three.” Release again. The email now reads “Let’s move the review to Thursday at three.”

| Action | What happens |
| --- | --- |
| Hold | Press and hold a configurable key or shortcut. Remember the focused field and cursor for this hold. Show the microphone indicator at the bottom centre of the active display, above the Dock. |
| Speak | Show the most recent three lines above the input meter. Keep all words from the current hold in memory as earlier lines scroll away. A dotted underline marks words that may still change. Silence never ends a hold. |
| Release | Stop the mic immediately, finish the last words and automatically paste the entire current take once. Dismiss the preview. No review step, confirmation or extra button. Never send the message. |
| Correct | Use Backspace, selection, typing or undo in the destination app as usual. The dictation app leaves the pasted text alone. |
| Hold again | Start a fresh take at the current cursor, even mid-sentence. Paste only the new words on release. Never replay earlier dictation or undo a correction. |

The preview is entirely passive. It ignores clicks, never takes keyboard focus and has no editor or action buttons. Use readable type, a clear microphone state, VoiceOver support and reduced motion. Choose the easiest conflict-free hold key during setup and allow rebinding in the menu bar.

### Can it run without downloads?

The Mac in this workspace has Apple silicon, macOS 26.5.1, Xcode 26.0.1 and Swift 6.2. Use those tools and Apple frameworks only. Start with Canadian English because it matches this Mac’s language setting.

| Read-only check on this Mac | What it means for the build |
| --- | --- |
| Apple’s `SpeechTranscriber` is available. Both it and `DictationTranscriber` list Canadian English as installed. | Test the newer long-form recognizer first. Its [progressive mode](https://developer.apple.com/documentation/speech/speechtranscriber/preset/progressivetranscription) can show changing words as you speak. |
| The exact live configurations returned `supported` from `AssetInventory`. | Apple says [this status means assets still need downloading](https://developer.apple.com/documentation/speech/assetinventory/status). With those conflicting readings, recheck in the app and prove offline transcription before relying on either configuration. |
| The older `SFSpeechRecognizer` reported on-device support for Canadian English. | If needed, test it with [on-device recognition required](https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition) on every request. It must pass the same long-session and privacy tests. |

**Default to zero downloads.** Test with networking off and no model installation calls. If no installed engine passes, leave recording disabled and explain what is missing. Only offer an [Apple-managed language download](https://developer.apple.com/documentation/speech/assetinventory) as a separate, explicit choice. Never silently switch to an online recognizer. No third-party packages, account, API keys, local server or subscription.

### How each hold works

- **One press, one take.** Give each hold a unique identifier. Ignore key repeat and duplicate releases. Releasing before the microphone is ready cancels startup. An empty take leaves the field and clipboard untouched.
- **Stream the words.** Use [Apple’s ordered results, audio ranges and finality flags](https://developer.apple.com/documentation/speech/speechtranscriber/result) to replace tentative text in place. Append settled phrases once. Keep the newest words visible and retain the full take for release.
- **Paste on release.** Stop capture first. [Finish processing buffered audio](https://developer.apple.com/documentation/speech/speechanalyzer/finalizeandfinishthroughendofinput%28%29) and insert once as soon as the final words arrive. Show a brief finishing state if needed. Skip rewriting and grammar passes. Ignore every late result after insertion.
- **Start fresh.** Each press reads the destination again. Preserve spacing across consecutive holds and avoid forcing a period at every release. A rapid second press can start listening while the first finishes. Keep results in order and account for cursor movement caused by the app’s own previous paste only.
- **Handle interruptions.** Stop capture on microphone loss, sleep and screen lock. Use registered shortcut events for press and release. If the keyboard disconnects before a release arrives, offer **Stop Listening** in the menu bar. Suppress automatic insertion on interruption. If recognition stalls or insertion fails, preserve the available text in memory for manual copy. Hide it while locked and never restart the mic automatically.

### Local design and permissions

Build a Swift menu bar app with SwiftUI and a [nonactivating AppKit panel](https://developer.apple.com/documentation/appkit/nspanel/becomeskeyonlyifneeded) that ignores mouse events. Register both press and release for the chosen shortcut with macOS. Avoid monitoring general keystrokes.

| Component | Responsibility |
| --- | --- |
| Capture | Request [microphone access](https://developer.apple.com/documentation/avfoundation/requesting-authorization-to-capture-and-save-media) at first use. Capture only the selected mic with AVAudioEngine. Convert to the transcriber’s format off the audio thread and discard consumed buffers. |
| Speech | Feed a bounded stream to [SpeechAnalyzer](https://developer.apple.com/videos/play/wwdc2025/277/). Compare speed and accuracy with and without fast results. Use [Apple’s separate Speech Recognition authorization](https://developer.apple.com/documentation/speech/asking-permission-to-use-speech-recognition) only for the older recognizer if needed. |
| Session | Track each take from key down through capture, release, finalization and insertion. Allow one active microphone and serialize pending insertions. Keep UI work independent of recognition. |
| Destination | Ask for [Accessibility access](https://developer.apple.com/documentation/applicationservices/1459186-axisprocesstrustedwithoptions) for automatic insertion. Retain the target app, window, focused control and any available selection range in memory. Avoid reading the document body. |

**Safe insertion.** Before inserting, recheck the target and any available cursor information captured for this hold. For native fields with a verified, nonsecure, [writable selection](https://developer.apple.com/documentation/applicationservices/1459972-axuielementisattributesettable), replace the selection directly. Never replace the entire field as a workaround. If the target changed unexpectedly or insertion is blocked, show a brief notice and offer **Copy** from the menu bar. Never retry automatically.

**Privacy boundary.** Cross-app Accessibility can [conflict with App Sandbox](https://developer.apple.com/documentation/security/protecting-user-data-with-app-sandbox). Keep a copy-only path for users who decline that access. Only replace the clipboard permanently when the user chooses **Copy**. Use the [current Mac only](https://developer.apple.com/documentation/appkit/nspasteboard/contentsoptions/currenthostonly) pasteboard option for both manual copy and temporary paste. Local clipboard managers and the receiving app can still retain or sync text.

**Paste in web and Electron apps.** Some editors support ordinary Paste without exposing a writable selection. For web content, apps that expose only a window, and fields without direct replacement, verify the target, wait for all shortcut keys to be released, temporarily put the text on this Mac’s clipboard and send one Command-V to the target app. Restore the previous clipboard unless it has changed. Never follow a direct write with an automatic paste. Some web editors expose a window and a focused container without the exact caret. Keep focus in the intended field until the preview disappears.

Save only preferences. No app-managed recordings, transcript history, analytics or text in logs. Clear each take after successful insertion or discard. Failed takes held in memory are lost on quit.

### Build order and acceptance checks

Complete each step before depending on it. All timing figures below are proposed targets to measure on this Mac.

| Step | Work | Ready to move on when… |
| --- | --- | --- |
| 1. Prove offline speech | Start with a minimal local test window. Try installed English options in order. Test names, numbers, dates and a long pause. Check early for session time limits. | With networking off, a cold launch produces changing and settled words. Across ten warm starts, the median time from speech onset to visible text is under one second. Measure cold start separately. |
| 2. Prove hold-to-talk in TextEdit | Connect key down and key up to capture and automatic insertion. Measure release-to-paste latency. | Nothing appears in TextEdit while held. Release pastes the whole take once, targeting under half a second for short phrases. Delete “Tuesday” in TextEdit and dictate “Thursday at three.” The earlier text stays intact. |
| 3. Add the read-only preview | Connect the floating transcript and microphone meter. Test multiple displays and full-screen apps. | During a 30-minute offline hold, silence never triggers a paste, the preview stays current, focus stays in the destination and audio memory stays bounded. Release includes the opening and closing words. |
| 4. Test repeated holds and other apps | Test ten corrections, quick re-presses, key repeat, empty holds, lost releases, delayed results, changed targets and secure fields. Try Notes, a browser text area and a chat composer with disposable text. | Verify in-order insertion at the current cursor and spacing after manual edits. No duplicate text, unintended sends or overwrites. Record whether each app supports direct insertion, automatic paste or manual copy only. |
| 5. Package locally | Produce one locally built Mac app with a stable identity and a short setup and removal guide. Repeat offline tests after relaunch. | Denying access, unplugging the mic and locking the Mac all stop capture safely. Check for network activity, unintended clipboard changes and saved speech. Verify the app works with no developer tools running. |

**First release boundary** — One Mac, English, hold-to-talk, a read-only preview and automatic paste on release. Corrections happen in the destination app. Manual copy is a fallback for failed or unsupported insertions.

**Follow-up delivered in 0.2.0** — With Smart cleanup, “Meet Tuesday, actually no, Thursday” can become “Meet Thursday.” Verbatim keeps the original words.
