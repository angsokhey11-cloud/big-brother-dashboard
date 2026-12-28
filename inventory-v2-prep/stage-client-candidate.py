#!/usr/bin/env python3
"""Build only the exact candidate client-file overlay, never touch input repos.

INPUT must contain the source repository directories from the manifest.
OUTPUT must not exist; it is a review/build overlay, not a release or deploy.
"""
import hashlib
import json
import pathlib
import shutil
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent / "frontend"
LAYERS = (
    "stock-loan-patches", "stock-flow-patches", "quantity-picker-patches",
    "remaining-stock-patches", "batch-editor-patches", "purchase-variance-patches", "held-damage-patches", "expiry-adjustment-patches", "prefill-patches", "reversal-patches", "invoice-quantity-patches", "count-adjustment-patches",
)

def sha(path):
    if not path.is_file():
        return None
    data = path.read_bytes()
    return hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data).hexdigest()

def entries(layer):
    raw = json.loads((ROOT / layer / "manifest.json").read_text())
    if not isinstance(raw, list):
        raw = [raw]
    return {(e.get("repository", e.get("repo")).split("/")[-1], e["path"]): e for e in raw}

def require(path, expected):
    actual = sha(path)
    if actual != expected:
        raise RuntimeError(f"Pinned source drift: {path}; expected {expected}, got {actual}")

def stage(src, out):
    first, last = {}, {}
    for layer in LAYERS:
        for key, e in entries(layer).items():
            if key in last and last[key] != e["beforeBlob"]:
                raise RuntimeError(f"Broken patch chain: {layer} {key}")
            first.setdefault(key, e["beforeBlob"])
            last[key] = e["afterBlob"]
    for (repo, path), expected in first.items():
        require(src / repo / path, expected)
    out.mkdir(parents=True, exist_ok=False)
    for (repo, path), expected in first.items():
        dest = out / repo / path
        dest.parent.mkdir(parents=True, exist_ok=True)
        if expected:
            shutil.copyfile(src / repo / path, dest)
    for layer in LAYERS:
        bundle = ROOT / layer
        manifest = entries(layer)
        for (repo, path), item in manifest.items():
            require(out / repo / path, item["beforeBlob"])
        for repo in sorted({repo for repo, _ in manifest}):
            patch = bundle / (repo + ".patch")
            if patch.is_file():
                subprocess.run(["git", "apply", "--check", str(patch)], cwd=out / repo, check=True)
                subprocess.run(["git", "apply", str(patch)], cwd=out / repo, check=True)
            for (r, path), item in manifest.items():
                if repo == r and item["beforeBlob"] is None:
                    shutil.copyfile(bundle / path, out / repo / path)
        for (repo, path), item in manifest.items():
            require(out / repo / path, item["afterBlob"])
        print("PASS", layer, len(manifest), "pinned files")
    for (repo, path), expected in last.items():
        require(out / repo / path, expected)
    (out / "candidate-overlay-manifest.json").write_text(json.dumps([
        {"repository": repo, "path": path, "sourceBlob": first[repo, path], "candidateBlob": expected}
        for (repo, path), expected in sorted(last.items())
    ], indent=2) + "\n", encoding="utf-8", newline="\n")
    print("PASS integrated overlay:", len(last), "files across", len({r for r, _ in last}), "repositories.")

if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("Usage: stage-client-candidate.py <input-repo-directory> <new-output-directory>")
    source, output = (pathlib.Path(s).resolve() for s in sys.argv[1:])
    if output == source or source in output.parents or output in source.parents:
        raise SystemExit("Source and output must be separate directories.")
    stage(source, output)
