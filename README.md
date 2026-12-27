# Voxa

Private English dictation for macOS 26. Hold a shortcut to talk or double-tap it for hands-free dictation. A small black pill expands into a three-line live preview at the bottom of the screen. It leaves the editor focused. Voxa never presses Return.

Voxa is the new name for Flow Local. It keeps the same app identifier, signing requirement, settings, dictionary, local history and voice profile. The old name can still appear in macOS permission lists or existing Keychain labels.

## Start dictating

1. Open **Voxa.app**. Click the waveform in the menu bar and choose **Settings**. The sidebar shows the active speech engine and the app version.
2. In **Audio & access**, allow the microphone. Enable **Voxa** in **System Settings → Privacy & Security → Accessibility** to insert text in other apps. With Accessibility off, you can still dictate into the practice field or copy from the menu.
3. In **Dictation**, click the field under **Try it here**. Hold the shortcut shown on the page, speak when the bars turn blue, then release all the keys. The default is **Control + Shift + Space**. Existing choices are preserved.
4. You can start speaking in one app and look through other windows while you talk. Click your destination before finishing. For example, double-tap Fn, browse your notes, click a spot in the Codex chat box, then tap Fn or click **✓**. Voxa uses the typing cursor or selected text in that field. Hovering alone leaves the destination unchanged.

Voxa chooses the field once when you finish. Leave the selection there until the paste appears. If Voxa detects another change of field or selection during processing, it keeps the text for manual copy. In Chrome and Electron apps it often sees only the window, so stay in the same field and tab until the text appears. If you spot a mistake, edit the pasted text in place and dictate again.

### Hands-free and sound

- **Hold** your shortcut until you hear the start sound or see the bars turn blue, then speak. Release to finish and paste. A quick single tap previews the grey bars without opening the microphone.
- **Double-tap** your shortcut or **click the blank pill** above the Dock to start hands-free. Speak after the start sound. The microphone stays on through pauses. Tap the shortcut again or click **✓** to finish and paste once. **Extra hands-free shortcut** also lets you toggle this mode with Control + Option + Shift + Space.
- In hands-free mode, **×** on the left cancels the current dictation without pasting or adding it to History. **Escape** also cancels when available. The waveform menu offers **Cancel Dictation**, **Finish and Paste** and **Stop Listening**. **Stop Listening** keeps any available words for manual copy.
- **Dictation → Sound effects** controls the start, finish and cancel sounds. The finish sound marks the end of microphone capture. Pasting can take another moment. **Idle indicator** hides or shows the blank pill between dictations. Both switches start on.

The blank pill sits two points above the bottom edge and grows slightly on hover. Holding the shortcut and starting hands-free both open the same compact waveform. Blue bars rise with your voice and settle into a low row during pauses. In hands-free mode, the waveform sits between **×** and **✓**. When you finish, the controls disappear and the last words stay in place until Voxa pastes.

VoiceOver reports the recording state. The controls rise with the Dock and return when it hides. The translucent black background becomes opaque when Reduce Transparency or Increase Contrast is enabled.

### Using Fn / Globe

Choose **Dictation → Keyboard shortcut → Fn / Globe**. Use **Enable Fn** if macOS requires Input Monitoring. macOS can also use this key for emoji, input switching or Apple Dictation. Click **Keyboard Settings** beside the shortcut, then set **Press 🌐 key to → Do Nothing**. Check the Dictation shortcut on the same page if Apple Dictation still starts on a double press. The app itself leaves system keyboard preferences alone. See [Apple’s Keyboard settings guide](https://support.apple.com/guide/mac-help/kbdm162/mac).

The practice field supports selection, typing and Undo. It clears when you change pages or close Settings. A real dictation there follows your History preference. **Show preview** demonstrates the overlay without the mic. **Audio & access → Test Paste** uses “Voxa test” for the next dictation started within one minute. You can try holding or double-tapping without recording, playing microphone sounds or adding to History.

## Dictation history

Choose **Dictation History** in the waveform menu or **History** in Settings. New entries appear under **Today**, newest first, grouped by local date. Search, expand long entries, select text, copy an entire entry or delete it. **Clear all** includes entries outside the search results. Turn off **Save dictations** to pause new entries.

History starts in 0.3.0 and is on by default. Each entry contains only the final text after cleanup and the release time. Copy-only dictations can appear even if the paste fails. Later edits in the destination stay there. Previews, cancelled or interrupted holds, empty results, recognized secure inputs, voice setup, sample previews and Test Paste are excluded. The log contains no app names, pre-cleanup versions or audio.

Entries expire after seven rolling days, even when saving is paused. Expiry runs while the app is active and on launch and wake. If the Mac is asleep or the app is closed, pruning happens when it runs again. Clearing history has no effect on the voice profile, dictionary, destination text or temporary menu copies.

## My Voice

1. Choose your microphone in **Audio & access**. In a quiet room open **My Voice**, click **Record for 8 seconds** and read the sample naturally. This enables filtering after a successful setup.
2. Try your shortcut with some background conversation. The volume indicator responds immediately. The first words can take a second or two while Flow checks the speaker.
3. Turn **Use My Voice** off for unfiltered dictation, record a replacement if you change microphones, or choose **Delete voice profile**.

The optional filter runs before either speech recognizer. It uses VoxLock to isolate the enrolled voice and ECAPA-TDNN to check who is speaking. It can miss brief or quiet phrases. Others with a similar voice, recordings of your voice and overlapping speech may still get through. It is unsuitable for authentication.

The setup recording is discarded. The reference features can still carry sensitive information about the voice and phrase. The profile and history are encrypted separately, each with its own non-synchronizing key in the local login keychain.

## Recognition and writing style

- **Parakeet v2** is the default when bundled. It runs through Core ML. The first launch may take several seconds to prepare. Apple speech is available during warmup if installed. **Audio & access** can switch to Apple permanently. The older Apple recognizer requires on-device mode and may request Speech Recognition access.
- **System default** follows the Mac’s input device. A microphone chosen by name applies only to Voxa. If it disconnects, reconnect it or choose another input.
- **Recheck fast speech** can replay a fast or uncertain phrase at two slower speeds on the Mac. Parakeet only adopts an alternative when the replays agree, the wording stays close and numbers and common negations are preserved. The preview remains live. Finalization can take longer. It is on by default under **Audio & access**.
- **Verbatim** skips cleanup, dictionary and snippets. The recognizer itself may add punctuation or format numbers.
- **Light** removes common hesitations and some repeated starts. **Smart** also follows clear self-corrections within the current take. Try “Let’s meet Tuesday at three, actually no, Thursday” in **Writing style**. It keeps “at three”. “Scratch that” or “Never mind” after a sentence can cancel that thought. Ambiguous speech can still be misheard or edited incorrectly.
- Say “new line” or “new paragraph” between phrases. For a numbered list, pause after “first”, “second” and “third”. Spoken punctuation like “comma” and “question mark” can be switched on separately. Casual style drops the final period. Lowercase keeps dictionary capitalization.
- **Writing style → App styles** sets a style per app. For example, use Casual for Messages and Standard for Codex. Voxa applies the style of the app that has focus when you finish.

## Dictionary and snippets

**Dictionary** fixes recurring names and terms in the finished text. Add a mishearing, or leave it blank to set capitalization. **Snippets** replace spoken phrases with saved text, including multiple lines. Longer phrases win. Expansions never trigger further replacements.

**Learn from corrections** is on by default. Make the same spelling correction in two separate dictations to add an editable **Learned** rule. Only a single similar spelling, capitalization or joined name is considered. Flow skips changes to common negations and swaps between known weekdays, months or quantities. A first correction keeps a local fingerprint. The next correction discards evidence older than 30 days and keeps at most 64 pending fingerprints. Turning learning off clears pending evidence and leaves saved rules in place. Delete unwanted rules in Dictionary.

After a verified insertion, learning can check that insertion for up to 15 seconds, limited to the last 1,024 UTF-16 units. It stops on focus loss, lock or a changed field. It skips Verbatim, snippets, protected fields and editors that cannot verify the inserted range. Some Codex versions expose only the web view. Pasting can work there even when learning is unavailable. You can always add a spelling by hand.

## If a word or a paste goes missing

- For up to one minute, **Copy Last Dictation** retrieves the latest completed text. **Copy Original Before Cleanup** appears if formatting changed it. Disable **Quick copy** in **Audio & access**, or choose **Dismiss Last Copy Options**. These menu copies live in memory and clear on lock, sleep or quit. Manage the seven-day log separately in **History**.
- Check the field before copying. If a paste is blocked or uncertain, the menu keeps a separate manual copy by time until copied, discarded or quit. A changed selection, unavailable clipboard, lost focus, locked screen or protected field can block insertion. Interrupted recordings are never retried automatically.
- Chrome and Electron apps such as Codex, Discord and VS Code often don’t tell Voxa which field has the cursor. Voxa checks the app and window, then pastes at the app’s own cursor. If the app never reads the clipboard, the menu keeps the text. A browser or clipboard manager can read it even when no field is selected, and Voxa then counts it as pasted, so click into the field first. If text goes missing, use **Copy Last Dictation** or **History**. Voxa can’t read the text before the cursor there, so back-to-back dictations can join without a space.
- Voxa won’t paste into Screen Sharing, iPhone Mirroring, RustDesk or Microsoft’s remote desktop app, because the paste could arrive before the text does. The text stays in the menu for manual copy and isn’t saved to History. In a selected Excel cell, lists and line breaks become one line so they don’t overwrite the cells below.
- Release all modifiers when you finish. Voxa waits for the shortcut to clear before posting Command-V. If it cannot verify delivery, it does not repeat the paste. If macOS requests pasteboard access, allowing it lets Voxa preserve the clipboard. Try **Test Paste** again if that prompt interrupted insertion.
- If another app uses the same shortcut, choose a different one. F5 or F6 may also require Fn. After permission changes, relaunch if macOS requests it.

## What stays on this Mac

Voxa runs without a server, cloud account or API key. It stores preferences, microphone choice, the names and identifiers of apps you add for custom styles, dictionary, pending correction fingerprints and snippets locally. History and My Voice use separate authenticated, encrypted files under `~/Library/Application Support/local.flowclone.FlowLocal/`, excluded from backup. Dictation audio is buffered in memory during a take. The Parakeet encoder uses overlapping windows of up to 15 seconds. Long pauses settle the previous words while the microphone stays active. The app saves no recordings.

Only the Fn option subscribes to modifier changes and, when already permitted, the Apple keyboard’s Globe usage. It checks Fn press and release without collecting typed characters. Switching to any other shortcut closes those listeners.

While the overlay is visible, it checks pointer proximity to the bottom edge and uses existing Accessibility access to read the Dock’s position and size. It never reads the names of Dock items or records pointer positions. Without that access, the overlay uses the visible work area and stays behind the Dock.

Accessibility checks the foreground app, window and control. Where supported, Voxa checks the selection and reads up to two characters on the left and one on the right for spacing. Optional correction learning also checks the bounded range described above. Native direct insertion leaves the clipboard alone. For web pages, Electron apps such as Codex and VS Code, and fields without direct selection replacement, Voxa briefly places plain text on the current Mac’s clipboard, sends Command-V to the checked process and restores prior items unless the clipboard changed. Inaccessible, concealed, promised or very large clipboard data can prevent this. Manual copy replaces clipboard contents. Clipboard managers and destination apps may retain or sync text.

## Build and roll back

Use macOS 26 and Xcode 26 with Swift 6.2. There are no Swift package dependencies. Quit any running copy before replacing it.

```sh
make parakeet       # Optional one-time download, about 464 MB
make voice          # Optional one-time download for My Voice, about 95 MB unpacked
make app APP="build/0.5.4/Voxa.app"
open "build/0.5.4/Voxa.app" --args --settings
```

A checkout without either download builds with Apple speech alone. Build commands verify SHA-256 hashes and cache models under `.build/Models`. The app bundles the verified weights and has no downloader. Parakeet uses the [Fluid Inference Core ML conversion](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml) of [NVIDIA Parakeet TDT 0.6B v2](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2). My Voice uses [VoxLock Core ML](https://huggingface.co/AuWhale/auwhale-voxlock-coreml) and [ECAPA-TDNN Core ML](https://huggingface.co/enzolabs/ecapa-tdnn-coreml). See [speech attribution](Packaging/Parakeet.txt) and [voice attribution](Packaging/Voice.txt).

This checkout uses the certificate fingerprint in the Git-ignored `.signing-identity` file. A fresh checkout uses ad hoc signing unless you pass `SIGN_IDENTITY` to make. Use a stable signing identity and launch the app bundle to help preserve permissions and Keychain access.

Packaging verifies a separate bundle before swapping it into place. A successful replacement prints the path to the previous signed copy under `.build/Packages`. Keep the build and project on the same volume. Save any pending manual copies before quitting. Only run one version at a time.

To roll back, quit 0.5.4 and open the preserved `build/0.5.3/Voxa.app`. Both versions support the same history and voice files. Changing versions leaves the system Globe key setting in place.

For a separate rollback build from the previous source tag, use a worktree.

```sh
git worktree add --detach .build/rollback-0.5.3 v0.5.3
make -C .build/rollback-0.5.3 parakeet voice
make -C .build/rollback-0.5.3 app SIGN_IDENTITY="$(cat .signing-identity)"
open ".build/rollback-0.5.3/build/Voxa.app"
```

Use `make test` for fast checks, `make speech-test` for Apple speech or `make check-models` after fetching both sets of models. To verify a specific app and exercise both engines with IP networking blocked for the test host, use `sh Tools/check-offline.sh "build/0.5.4/Voxa.app"`. These tests use synthetic fixtures and never open the microphone. See [accuracy and reliability checks](BENCHMARKS.md) for measurements and limitations.

To remove Voxa, clear history and delete the voice profile if desired, quit from the waveform menu, remove access in Privacy & Security and move the bundle to the Trash. It installs no background service or login item.
