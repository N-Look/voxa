# Voxa

Dictation for your Mac that stays on your Mac. Hold a key, talk and let go. The cleaned-up text appears at your cursor.

![Voxa demo: spoken words are cleaned up and pasted into an email reply, a VS Code comment and a numbered list in a note](docs/demo.webp)

- **Private.** Speech is recognized on your Mac, with no account, server or API key. Recordings are never saved.
- **Cleans up what you say.** It drops the “um”s and follows corrections, so “Tuesday at three, actually no, Thursday” becomes “Thursday at 3”.
- **Pastes where you're typing.** It works in native apps, web pages and Electron apps such as VS Code.
- **Hands-free.** Double-tap the key to keep listening while you switch windows. The text goes wherever your cursor is when you finish.
- **Yours to adjust.** Add names to the dictionary, save snippets, set a style per app or filter out other voices. An encrypted history keeps your text for seven days.

Voxa understands English only.

## Install

You need an Apple silicon Mac with macOS 26, and [Xcode 26](https://apps.apple.com/app/xcode/id497799835), opened once so it can finish setting up. Then run:

```sh
git clone https://github.com/N-Look/voxa.git
cd voxa
make install
```

This downloads about 550 MB of speech models, builds Voxa, puts it in your Applications folder and opens it.

If the build says your Swift tools version is too old, run `sudo xcode-select -s /Applications/Xcode.app` and try again.

### First dictation

1. Voxa opens its settings on **Audio & access**. Allow the microphone, then turn on Voxa under **Accessibility** so it can paste into other apps.
2. Open **Dictation** and click the field under **Try it here**.
3. Hold **Control + Shift + Space**, speak once the bars turn blue, then let go.

Now try it in any app. Double-tap the shortcut for hands-free, tap it again to finish, or press **Escape** to cancel. After setup, Voxa lives in the menu bar as a waveform icon.

To change the shortcut, click the keys in **Dictation** and press your preferred combination. Press **Escape** to cancel. The demo uses **Fn**, and the guide covers [the macOS setting it needs](docs/guide.md#using-fn--globe).

## Update

Quit Voxa from its menu bar icon, then run this in the `voxa` folder:

```sh
git pull
make install
```

If pasting stops working after an update, remove Voxa from **System Settings → Privacy & Security → Accessibility** and add it again. macOS may also ask you to approve Keychain access again. [Signing with a free certificate](docs/development.md#signing) avoids both.

## Uninstall

Clear your history and delete any voice profile in Voxa's settings. Then quit Voxa, move it from Applications to the Trash and remove it from **Privacy & Security**. It installs nothing that runs in the background.

## Good to know

- Chrome and Electron apps often don't tell Voxa where the cursor is. Click into the field first and stay there until the text appears. Back-to-back dictations can join without a space.
- If text goes missing, choose **Copy Last Dictation** from the menu bar icon within a minute, or look in **History**.
- Voxa won't paste into password fields or remote desktop windows.
- To paste into web pages and some apps, Voxa briefly uses the clipboard and then puts back what was there. A clipboard manager may keep a copy.

## More

- [Guide](docs/guide.md): every feature, troubleshooting and what Voxa stores
- [Building and testing](docs/development.md): make commands, signing and rolling back
- [Speech and reliability checks](docs/benchmarks.md): accuracy, speed and known limits

## Credits

Speech recognition uses [NVIDIA Parakeet TDT 0.6B v2](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2), converted to Core ML by [Fluid Inference](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml). The voice filter uses [VoxLock](https://huggingface.co/AuWhale/auwhale-voxlock-coreml) and [ECAPA-TDNN](https://huggingface.co/enzolabs/ecapa-tdnn-coreml). Licenses for the models are in [`Packaging`](Packaging).
