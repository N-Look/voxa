# Building and testing Voxa

Voxa is a Swift package with no third-party Swift dependencies. It needs an Apple silicon Mac, macOS 26 and Xcode 26 (Swift 6.2). The module, bundle identifier and storage folder still use the app's old name, FlowLocal, so existing settings and permissions carry over.

## Make commands

| Command | What it does |
| --- | --- |
| `make install` | Fetches both sets of models, builds, installs to `/Applications/Voxa.app` and opens it |
| `make app` | Builds `build/Voxa.app` |
| `make app APP="build/test/Voxa.app"` | Builds a separate copy somewhere else |
| `make run` | Builds `build/Voxa.app` and opens it |
| `make parakeet` | Fetches the Parakeet speech model, about 464 MB |
| `make voice` | Fetches the My Voice models, about 95 MB unpacked |
| `make test` | Runs the fast tests |
| `make speech-test` | Tests Apple's speech recognizer |
| `make check-models` | Runs the model tests, after fetching both sets of models |

Both downloads are optional for `make app`. Without them it builds a smaller app that uses Apple's speech recognizer and leaves out My Voice. Downloads are pinned to a fixed version, checked against SHA-256 hashes and kept in `.build/Models`. The app itself never downloads anything.

To test a finished app with networking blocked for the test process, run:

```sh
sh Tools/check-offline.sh "build/Voxa.app"
```

These tests use synthetic speech and never open the microphone. [Speech and reliability checks](benchmarks.md) has the measurements and their limits.

## Signing

Without a certificate, Voxa is signed for this Mac only ("ad hoc"). It runs normally, but macOS treats every new build as a different app, so Accessibility and Keychain access may need approving again after an update.

A certificate avoids that. A free Apple Development certificate from **Xcode → Settings → Accounts** works. List yours, then save the 40-character fingerprint so every build uses it. Git ignores the file.

```sh
security find-identity -v -p codesigning
echo "YOUR_FINGERPRINT" > .signing-identity
```

You can also pass it once with `make install SIGN_IDENTITY="YOUR_FINGERPRINT"`.

## Replacing and rolling back

Each build is assembled and signed separately, then swapped into place, so a failed build leaves the current app alone. After a swap, the command prints where it saved the previous copy under `.build/Packages`. Quit Voxa before replacing it, save any pending manual copies first and run only one version at a time. Keep the app on the same volume as this folder.

To go back, quit Voxa and open the saved copy. To build an older release instead, use its tag:

```sh
git worktree add --detach .build/rollback v0.5.3
make -C .build/rollback parakeet voice app
open .build/rollback/build/Voxa.app
```

If you use a certificate, add `SIGN_IDENTITY="$(cat .signing-identity)"` to the second command.

## Project layout

| Folder | Contents |
| --- | --- |
| `Sources/FlowLocal` | The app |
| `Tests/FlowLocalTests` | Tests, including the optional model and benchmark tests |
| `Packaging` | Icon, app bundle assembly, signing and model downloads |
| `Tools` | Offline check and benchmark data scripts |
| `docs` | [Guide](guide.md), [checks](benchmarks.md) and the original [design plan](plan.md) |
