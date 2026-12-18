#!/usr/bin/env python3
"""Erzeugt die gepinnten Modell-Manifeste für `ModelManifest.swift`.

Fragt je Repo den aktuellen Commit und die Dateiliste bei Hugging Face ab. LFS-Dateien
bringen ihren SHA-256 mit, kleine Dateien werden zum Hashen geladen (nur in den Speicher).
Ausgabe ist Swift-Code zum Einfügen. Aufruf: python3 -I Scripts/generate_voice_manifest.py
"""
import hashlib
import json
import sys
import urllib.request

REPOS = {
    "martin": "aufklarer/Kokoro-82M-German-Martin-CoreML",
    "victoria": "aufklarer/Kokoro-82M-German-Victoria-CoreML",
}
SKIPPED = {".gitattributes", "README.md"}


def fetch(url):
    with urllib.request.urlopen(url, timeout=60) as response:
        return response.read()


def manifest(name, repo):
    revision = json.loads(fetch(f"https://huggingface.co/api/models/{repo}"))["sha"]
    tree = json.loads(fetch(f"https://huggingface.co/api/models/{repo}/tree/{revision}?recursive=true&expand=true"))
    lines = []
    for entry in sorted(tree, key=lambda e: e["path"]):
        path = entry["path"]
        if entry["type"] != "file" or path in SKIPPED:
            continue
        lfs = entry.get("lfs")
        if lfs:
            digest = lfs["oid"].removeprefix("sha256:")
            size = lfs.get("size", entry["size"])
        else:
            data = fetch(f"https://huggingface.co/{repo}/resolve/{revision}/{path}")
            digest = hashlib.sha256(data).hexdigest()
            size = len(data)
        lines.append(f'            .init(path: "{path}", size: {size}, sha256: "{digest}"),')
    body = "\n".join(lines)
    return f"""    static let {name} = ModelManifest(
        repo: "{repo}",
        revision: "{revision}",
        files: [
{body}
        ]
    )
"""


if __name__ == "__main__":
    for name, repo in REPOS.items():
        sys.stdout.write(manifest(name, repo))
