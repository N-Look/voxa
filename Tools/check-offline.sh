#!/bin/sh
# Verify a local bundle and test the checked-out source with its exact model.
# This is an opt-in developer check. It never starts the app or opens the mic.
set -eu
cd "$(dirname "$0")/.."
app=${1:-"build/Flow Local.app"}
test -x /usr/bin/sandbox-exec || { echo 'This check needs macOS sandbox-exec.' >&2; exit 1; }
codesign --verify --deep --strict "$app"
model="$app/Contents/Resources/Parakeet"
test -d "$model" || { echo 'Choose a bundle containing Parakeet.' >&2; exit 1; }
root="$PWD"
(cd "$model" && shasum -a 256 -cs "$root/Packaging/Parakeet.sha256")
voice="$app/Contents/Resources/MyVoice"
if [ -d "$voice" ]; then
    (cd "$voice" && shasum -a 256 -cs "$root/Packaging/Voice.sha256")
    export FLOW_VOICE_MODEL_DIR="$voice" FLOW_VOICE_TEST=1
fi
echo 'Verified the app signature and model manifest.'
swift build -c release --build-tests --scratch-path .build/offline-tests -Xswiftc -enable-testing
export FLOW_PARAKEET_MODEL_DIR="$model"
export FLOW_PARAKEET_TEST=1 FLOW_DICTATION_TEST=1 FLOW_LOCAL_SPEECH_TEST=1
export FLOW_LATENCY_TEST=1 FLOW_LAYOUT_TEST=1 FLOW_LONG_TEST=1
export FLOW_REALTIME_SECONDS=${FLOW_REALTIME_SECONDS:-10}
export FLOW_BENCHMARK_ENGINE=${FLOW_BENCHMARK_ENGINE:-parakeet}
host=".build/offline-tests/release/FlowLocalPackageTests.xctest"
profile='(version 1)(allow default)(deny network-outbound (remote ip "*:*"))(deny network-inbound (local ip "*:*"))'
if [ "${2:-}" = '--benchmark-only' ]; then
    : "${FLOW_BENCHMARK:?Set FLOW_BENCHMARK to the directory containing references.tsv}"
    exec /usr/bin/sandbox-exec -p "$profile" xcrun xctest -XCTest FlowLocalTests.RecognitionBenchmark/testPublicSpeech "$host"
fi
exec /usr/bin/sandbox-exec -p "$profile" xcrun xctest "$host"
