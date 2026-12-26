#!/bin/sh
# Optional, build-time Core ML resources. No installers or runtime downloads.
set -eu
cd "$(dirname "$0")/.."
manifest="$PWD/Packaging/Voice.sha256"
model="$PWD/.build/Models/MyVoice"

download() {
    file="$tmp/$1"
    if [ -n "$archives" ]; then
        cp -c "$archives/$1" "$file"
    else
        curl -q --proto '=https' --fail --silent --show-error --location --retry 3 \
            --connect-timeout 20 --max-time 900 "$3" --output "$file"
    fi
    printf '%s  %s\n' "$2" "$file" | shasum -a 256 -c
}

case "$1" in
    fetch)
        archives="$(printenv VOICE_ARCHIVES || true)"
        if [ -d "$model" ] && (cd "$model" && shasum -a 256 -cs "$manifest"); then
            echo "Verified both voice models."
            exit 0
        fi
        mkdir -p .build/Models
        tmp="$(mktemp -d "$PWD/.build/Models/voice.XXXXXXXX")"
        trap 'rm -rf "$tmp"' EXIT
        download voxlock.zip d0ae295b167e88194bef9bd982264b2fcbc099d731422b15141af64b36d5584d \
          'https://huggingface.co/AuWhale/auwhale-voxlock-coreml/resolve/e569052490b06ac64926d4bb866080f7e5f41bf8/voxlock_coreml.zip'
        download speaker.zip a511d5d3152db180a8831eb7b384151db0b80b162c2ab4487982f6c65246136f \
          'https://huggingface.co/enzolabs/ecapa-tdnn-coreml/resolve/63b5971457021835bf1703dddf9ab34148646b4f/ecapa-tdnn-coreml.zip'
        while read -r digest relative; do
            case "$relative" in
                VoxLock*) input="$tmp/voxlock.zip" ;;
                chirp-speaker-v2/*) input="$tmp/speaker.zip" ;;
                *) exit 1 ;;
            esac
            mkdir -p "$tmp/files/$(dirname "$relative")"
            unzip -p "$input" "$relative" > "$tmp/files/$relative"
        done < "$manifest"
        (cd "$tmp/files" && shasum -a 256 -cs "$manifest")
        mkdir -p "$model"
        cp -R "$tmp/files/" "$model/"
        (cd "$model" && shasum -a 256 -cs "$manifest")
        ;;
    embed)
        out="$2"
        if [ ! -d "$model" ]; then
            echo "Building without My Voice. Run make voice to include it."
            exit 0
        fi
        (cd "$model" && shasum -a 256 -cs "$manifest")
        while read -r digest relative; do
            mkdir -p "$out/$(dirname "$relative")"
            cp -c "$model/$relative" "$out/$relative"
        done < "$manifest"
        cp Packaging/Voice.txt "$out/Attribution.txt"
        cp Packaging/Apache-2.0.txt "$out/LICENSE.txt"
        ;;
    *) exit 2 ;;
esac
