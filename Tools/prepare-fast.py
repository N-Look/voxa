"""Make the optional 1.5x speech benchmark from the local test-clean sample."""
import argparse
from collections import defaultdict
from pathlib import Path
import re
import shutil
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--source", type=Path, default=Path(".build/accuracy/test-clean"))
parser.add_argument("--output", type=Path, default=Path(".build/accuracy"))
args = parser.parse_args()
ffmpeg = shutil.which("ffmpeg")
if not ffmpeg:
    parser.error("This optional benchmark needs ffmpeg on PATH.")

clips = defaultdict(list)
for line in (args.source / "references.tsv").read_text(encoding="utf-8").splitlines():
    key, text = line.split("\t", 1)
    if not re.fullmatch(r"[0-9]+-[0-9]+-[0-9]+", key):
        parser.error("Invalid clip identifier")
    clips[key.split("-")[0]].append((key, text))
if len(clips) != 40 or any(len(rows) != 16 for rows in clips.values()):
    parser.error("Prepare test-clean with Tools/prepare-benchmark.py and 16 clips per speaker first.")

for parity, name in enumerate(["fast-dev", "fast-eval"]):
    directory = args.output / name
    directory.mkdir(parents=True, exist_ok=True)
    references = []
    for speaker in sorted(clips)[parity::2]:
        for key, text in sorted(clips[speaker])[6:12]:
            source = args.source / (key + ".flac")
            target = directory / source.name
            if source.resolve() == target.resolve() or target.is_symlink():
                parser.error("Choose a separate output directory.")
            subprocess.run([ffmpeg, "-nostdin", "-loglevel", "error", "-y", "-i", str(source),
                            "-af", "atempo=1.5", "-ar", "16000", "-ac", "1", str(target)], check=True)
            references.append(key + "\t" + text + "\n")
    (directory / "references.tsv").write_text("".join(references), encoding="utf-8")
    print(f"{directory} has {len(references)} accelerated clips.")
