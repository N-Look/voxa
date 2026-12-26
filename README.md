# Flow Local

Private English dictation for macOS 26. Hold a shortcut to talk, watch three lines of live text at the bottom of the screen, and release to paste once. The preview never takes focus. Flow Local never presses Return.

## Start dictating

1. Open **Flow Local.app**. Click the waveform in the menu bar and choose **Settings**. The sidebar shows the active speech engine and the app version.
2. In **Audio & access**, allow the microphone. Enable **Flow Local** in **System Settings → Privacy & Security → Accessibility** to insert text in other apps. If you leave that off, the practice field still works and the menu offers manual copy.
3. In **Dictation**, click the field under **Try it here**. Hold the shortcut shown on the page, wait for **Listening**, speak, then release all the keys. The original default is **Control + Shift + Space**. Existing choices are preserved, including **Control + Option + Space**.
4. Try the same in a blank chat composer. If you spot an error, release, fix it in the destination and hold again. A fresh hold uses the new selection or caret.

**Escape** cancels the active take if macOS makes the shortcut available. You can also use **Cancel Dictation** in the menu. **Finish and Paste** ends the hold normally. **Stop Listening** stops automatic insertion and keeps any available words for manual copy. The optional **Hands-free** switch registers Control + Option + Shift + Space to start or finish a longer take with a tap. It is off by default.

The practice field is temporary. It supports selection, typing and Undo. It clears when you change pages or close Settings. **Show preview** demonstrates the overlay without the mic. **Audio & access → Test Paste** makes the next shortcut within one minute insert “Flow Local test” once without recording.

## Recognition and writing style

- **Parakeet v2** is the default when bundled. It runs locally through Core ML. The first launch may take several seconds to prepare. Apple speech is available during warmup if installed. **Audio & access** can switch to Apple permanently. The older Apple recognizer requires on-device mode and may request Speech Recognition access.
- **System default** follows the Mac’s input device. A microphone chosen by name applies only to Flow Local. If it disconnects, reconnect it or choose another input.
- **Verbatim** passes the recognizer’s words through without cleanup, dictionary rules or snippets. The recognizer itself may add punctuation or format numbers.
- **Light** removes common hesitations and some repeated starts. **Smart** also applies clear self-corrections within the current take. Try “Let’s meet Tuesday at three, actually no, Thursday” in **Writing style**. It keeps “at three”. “Scratch that” or “Never mind” after a sentence can cancel that thought. These are local English rules. Ambiguous speech can still be misheard or edited incorrectly.
- Say “new line” or “new paragraph” between phrases. For a numbered list, pause after “first”, “second” and “third”. Spoken punctuation like “comma” and “question mark” can be switched on separately. Standard, casual and lowercase styles are available. Casual drops the final period. Lowercase also keeps dictionary capitalization.
- **Writing style → App styles** lets you choose a different style for a specific app. For example, use Casual for Messages and Standard for Codex. The choice applies when the hold starts. It uses the application identifier and requires no document contents.
- **Dictionary** fixes the spelling of recurring names and technical terms in the finished text. Add an optional mishearing, or leave it blank to set capitalization. **Snippets** replace a spoken phrase with saved text, including multiple lines. Longer phrases win. Expansions do not trigger further replacements.

## If a word or a paste goes missing

- For up to one minute, **Copy Last Dictation** retrieves the latest completed text. **Copy Original Before Cleanup** appears if formatting changed it. Disable this in **Audio & access**, or choose **Forget Last Dictation**. This recovery copy lives only in memory and clears on lock, sleep or quit.
- Check the field before copying. If the app blocks a paste or reports an uncertain write, the menu keeps a separate manual copy by time until copied, discarded or quit. A changed selection, unavailable clipboard, lost focus, locked screen or protected field can block insertion. Interrupted recordings are never retried automatically.
- In Codex, leave the composer focused and release all modifiers. The app waits for the shortcut to clear before posting Command-V. If it cannot verify delivery, it does not repeat the paste. If macOS requests pasteboard access, allowing access lets Flow Local preserve the clipboard. Try **Test Paste** again if that prompt interrupted insertion.
- If the shortcut is reserved by another app, choose a different one. For F5 or F6, you may also need fn. After permission changes, relaunch if macOS requests it.

## What stays on this Mac

Flow Local runs without a server, cloud account or API key. It does not save recordings or a transcript history. It stores preferences, microphone choice, the names and identifiers of apps you add for custom styles, dictionary and snippets locally. Dictation audio is buffered in memory during a take. The Parakeet encoder uses overlapping windows of up to 15 seconds. Long pauses settle the previous words while the microphone stays active. The app does not keep the whole recording.

Accessibility checks the foreground app, window and control. When supported, the app checks the selection and reads up to two characters on the left and one on the right for spacing. Native direct insertion leaves the clipboard alone. Codex can expose a web view without an exact caret. For Codex and other fields without direct selection replacement, Flow Local briefly places plain text on the current Mac’s clipboard, sends Command-V to the checked process and restores prior items unless the clipboard changed. Inaccessible, concealed, promised or very large clipboard data can prevent this. Manual copy replaces clipboard contents. Clipboard managers and destination apps may retain or sync text.

## Build and roll back

Use macOS 26 and Xcode 26 with Swift 6.2. There are no Swift package dependencies. Quit any running copy before replacing it.

```sh
make parakeet       # Optional one-time download, about 464 MB
make app
open "build/Flow Local.app" --args --settings
```

A fresh checkout without the download builds with Apple speech alone. The download command fetches the pinned [Fluid Inference Core ML conversion](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml) of [NVIDIA Parakeet TDT 0.6B v2](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2), checks SHA-256 hashes and caches files under `.build/Models`. The weights are embedded in the signed bundle. The app has no downloader. See [model attribution](Packaging/Parakeet.txt).

This checkout uses the certificate fingerprint in the Git-ignored `.signing-identity` file. A fresh checkout uses ad hoc signing unless you pass `SIGN_IDENTITY` to make. Use a stable signing identity and launch the app bundle to help preserve permissions.

The packaging step verifies a separate bundle before swapping it into place. A successful update prints the path to its previous signed copy under `.build/Packages`. Keep the build and project on the same volume. Use a separate path such as `make app APP="build/0.2.0/Flow Local.app"` to prepare an update while another copy is running. Save any pending manual copies before quitting. Only run one version at a time.

For a non-destructive rollback from source, build the previous version in a separate worktree. Quit the new copy first so both versions never compete for the shortcut.

```sh
git worktree add --detach .build/rollback-0.1.2 7190e36
make -C .build/rollback-0.1.2 app SIGN_IDENTITY="$(cat .signing-identity)"
open ".build/rollback-0.1.2/build/Flow Local.app"
```

Run `make test` for the fast checks, `make speech-test` for Apple speech or `make check-models` after fetching Parakeet. To verify the model in a specific app and exercise both engines with IP networking blocked for the test host, use `sh Tools/check-offline.sh "build/Flow Local.app"`. These tests use temporary synthetic fixtures and never open the microphone. See [accuracy and reliability checks](BENCHMARKS.md) for reproducible measurements and limitations.

To remove Flow Local, quit from the waveform menu, remove its access in Privacy & Security and move the bundle to the Trash. It installs no background service or login item.
