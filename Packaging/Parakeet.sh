#!/bin/sh
# Fetch only the versioned, checksum-pinned data required by the Swift decoder.
# No package manager, installed helpers or runtime download.
set -eu
cd "$(dirname "$0")/.."
manifest="$PWD/Packaging/Parakeet.sha256"
model="$PWD/.build/Models/Parakeet"
revision=ee09c569f73759e6d44c9bd16766f477b2b36d39
base="https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml/resolve/$revision"

case "$1" in
    fetch)
        mkdir -p "$model"
        cd "$model"
        while read -r digest relative; do
            if [ -f "$relative" ] && printf '%s  %s\n' "$digest" "$relative" | shasum -a 256 -cs; then
                continue
            fi
            mkdir -p "$(dirname "$relative")"
            echo "Downloading $relative"
            curl -q --proto '=https' --fail --silent --show-error --location --retry 3 \
                --connect-timeout 20 --max-time 1800 "$base/${relative#./}" --output "$relative.part"
            printf '%s  %s\n' "$digest" "$relative.part" | shasum -a 256 -c
            mv "$relative.part" "$relative"
        done < "$manifest"
        ;;
    embed)
        out="$2"
        # Avoid leaving stale resources when switching to an Apple-only build.
        if [ ! -d "$model" ]; then
            if [ -e "$out" ]; then
                echo "Existing app contains Parakeet. Rebuild in a new app directory or restore the model." >&2
                exit 1
            fi
            echo "Building with Apple speech only."
            exit 0
        fi
        (cd "$model" && shasum -a 256 -cs "$manifest")
        while read -r digest relative; do
            mkdir -p "$out/$(dirname "$relative")"
            cp -c "$model/$relative" "$out/$relative"
        done < "$manifest"
        cp Packaging/Parakeet.txt "$out/Attribution.txt"
        ;;
    *) exit 2 ;;
esac
