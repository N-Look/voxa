# Flow Local

A Mac menu bar app for English dictation. Hold the shortcut shown in Settings to talk. The default is **Control + Shift + Space**. The floating preview shows the last three lines while you speak. Release to insert the whole take at the original cursor.

## Use it

1. Open **Flow Local.app** in the project's `build` folder. The waveform in the menu bar opens settings. **Preview** shows an example without using the microphone.
2. Allow **Microphone** for dictation. Enable **Flow Local** in **System Settings → Privacy & Security → Accessibility** for automatic insertion. Without Accessibility you can still dictate and copy the text from the waveform menu.
3. Click a text field, hold the shortcut and speak. The dotted underline marks words that may change. Release to insert. Silence alone never pastes or sends a message.
4. If you see a mistake, release, correct it in the destination app and hold again. Each hold starts at the current cursor. The preview ignores clicks.

You can select a different shortcut in Settings, including F5, F6 or F13. Depending on keyboard settings you may need to hold fn with a function key. The microphone uses the current macOS input device.

### Test insertion without speaking

Once Accessibility is enabled, click **Test Paste**. Within one minute, focus a blank field and hold your shortcut briefly, then release every key. The next hold inserts “Flow Local test” once without using the mic. The test disarms after that hold or after one minute. In a chat, delete the test phrase when done. Flow Local never presses Return.

## If text does not appear

- A changed selection, missing access, secure field or unsupported editor can prevent direct insertion. Open the waveform menu to copy the take by time, then paste it yourself. If insertion could not be confirmed, check the field first to avoid duplicating text.
- A microphone disconnection, sleep or screen lock stops the recording. If a keyboard disconnects and macOS misses the release, choose **Stop Listening** in the waveform menu. Available text from interrupted holds is kept for manual copy. Nothing is retried automatically.
- If the shortcut is already registered by another application, choose another in Settings.
- In Codex, release all modifiers too. The app waits up to two seconds for them to clear before posting Command-V. If macOS requests pasteboard access, allow it to preserve the previous clipboard. If the permission prompt interrupts the first attempt, check the field and try the sample again.
- Quit and reopen after a permission change if macOS requests it. A local rebuild can change the app's signature. If access stops working, re-enable the rebuilt copy in Privacy & Security.
- If local English recognition is unavailable, check the Mac's installed English language support and choose **Retry**. The app has no model downloader or cloud fallback.

## Privacy and scope

Flow Local uses Apple's on-device Canadian English speech model. The fallback recognizer only runs with on-device recognition required and may need a separate Speech Recognition permission. No API keys, external packages, background server, recording files or saved transcript history are used.

The app inspects the focused field and selection through Accessibility. For spacing it requests the characters immediately next to the insertion point when supported. Native direct insertion leaves the clipboard alone.

For Codex and text fields without direct replacement, Flow Local temporarily puts the text on this Mac's clipboard and posts Command-V to the selected app. It restores the prior items and formats unless someone has copied newer content. Unreadable, concealed, promised or very large clipboard data can block automatic paste. Manual copy replaces the clipboard. Other apps, including clipboard managers and the receiving app, may retain text.

The app rechecks the destination before posting. Codex may expose its web view or window without an exact selection, so keep the cursor in the intended field until the preview disappears. If the editor cannot confirm delivery, Flow Local treats a sent Command-V as complete. It does not retry or retain a second copy.

Takes saved for manual recovery remain in memory until copied, discarded or the app exits. The app saves shortcut and setup preferences. Automatic rewriting, formatting and conversational corrections are deferred. See [the plan](PLAN.md).

## Build and verify

Use macOS 26 and Xcode 26 with Swift 6.2. This repository is a Swift package with no package dependencies. Quit any running copy before replacing the bundle.

```sh
make app
open "build/Flow Local.app"
```

This checkout uses the development certificate fingerprint stored in the Git-ignored `.signing-identity` file. A fresh checkout defaults to an ad hoc signature. Pass `SIGN_IDENTITY` to make to override it. A stable signing identity helps macOS recognize later builds. Launch the app bundle so macOS can identify the app and its permission descriptions.

```sh
make test
FLOW_LOCAL_SPEECH_TEST=1 swift test
```

The second command includes the installed English speech model tests. They use temporary synthesized audio made by macOS and never open the microphone. For an end-to-end check, use a blank TextEdit document. Dictate a phrase, release, replace one word manually, then dictate the rest. Verify the edit remains, the new text appears once and the clipboard stays untouched. Repeat with networking disabled to check offline operation.

To remove Flow Local, quit from the waveform menu, remove its access in Privacy & Security and move the app bundle to the Trash. No login item or service is installed.
