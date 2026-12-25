"""Extract a deterministic per-speaker sample of LibriSpeech into an ignored test directory."""
import pathlib
import random
import re
import sys
import tarfile

root = pathlib.Path(".build/accuracy")
archive = pathlib.Path(sys.argv[1])
limit = int(sys.argv[2]) if len(sys.argv) > 2 else 5
destination = root / archive.name.split(".")[0]
destination.mkdir(parents=True, exist_ok=True)
utterances = {}
with tarfile.open(archive, "r:gz") as data:
    for member in data:
        if member.isfile() and member.name.endswith(".trans.txt"):
            for line in data.extractfile(member).read().decode("utf-8").splitlines():
                key, reference = line.split(" ", 1)
                if not re.fullmatch(r"[0-9]+-[0-9]+-[0-9]+", key):
                    raise ValueError(key)
                utterances.setdefault(key.split("-")[0], {})[key] = reference

    samples = {}
    for speaker, records in sorted(utterances.items()):
        for key in random.Random(int(speaker)).sample(sorted(records), min(len(records), limit)):
            samples[key] = records[key]
    if not samples:
        raise ValueError("No LibriSpeech references")
    for member in data:
        if member.isfile() and member.name.endswith(".flac"):
            key = pathlib.Path(member.name).stem
            if key in samples:
                (destination / (key + ".flac")).write_bytes(data.extractfile(member).read())
    with (destination / "references.tsv").open("w") as output:
        for key, text in sorted(samples.items()):
            if not (destination / (key + ".flac")).exists():
                raise ValueError(key)
            print(key + "\t" + text, file=output)
    print(f"{destination} has {len(samples)} clips from {len(utterances)} speakers")
