#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Rebuild the offline Rust notices with Python 3.11+. Run after updating Cargo.lock.

Uses verified registry archives, preferring ~/.cargo/registry/cache. A directory
passed as an argument may contain <package>-<version>.crate and <commit>.LICENSE*
for offline generation. Never unpacks or executes the downloaded source.
"""

import hashlib
import io
import json
import re
import sys
import tarfile
import tomllib
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEST = ROOT / "android/terminal-view/licenses/Ferrux-Rust.txt"
CACHE = Path(sys.argv[1]) if len(sys.argv) > 1 else None
REGISTRIES = sorted((Path.home() / ".cargo/registry/cache").glob("index.crates.io-*"))
# A few publishers only include the license at the repository root. Use the
# exact source revisions recorded inside those archives, with reviewed paths.
EXTRA = {
    "33045a124105c939d1e2cbdcb5a39e5d868ffa03": (
        "jni-rs/jni-rs", "LICENSE-MIT",
        "fea1d5bf3dd71605ce5d7d2ff695c1837e914c77195e523a86b5391716477960",
    ),
    "5ae9458a4ec44c5318f37ddc7569c1d4ae8a69e7": (
        "jni-rs/jni-rs", "LICENSE-MIT",
        "fea1d5bf3dd71605ce5d7d2ff695c1837e914c77195e523a86b5391716477960",
    ),
    "64d77b7a5f119d7b55b4e2c169a4668067ff59e6": (
        "jni-rs/jni-sys", "LICENSE-MIT",
        "1d85bd754b04ceec93e98e890edd1fa3c6a22e81bcb32135806beeccefa51cd1",
    ),
}
NOTICE = re.compile(
    r"^(?:licen[sc]e|copyright|authors|notice|copying|unlicense|ofl|patents|legal|third.party)(?:[.\-_]|$)", re.I
)


def read(name, url, digest, normalize=False):
    paths = ([CACHE] if CACHE else []) + REGISTRIES
    path = next((folder / name for folder in paths if (folder / name).is_file()), None)
    if path:
        raw = path.read_bytes()
    else:
        with urllib.request.urlopen(url, timeout=60) as source:
            raw = source.read(128 * 1024 * 1024)
    if normalize:
        raw = raw.rstrip() + b"\n"
    if hashlib.sha256(raw).hexdigest() != digest:
        raise ValueError(f"Unexpected contents of {name}")
    return raw


def gather():
    packages = tomllib.loads((ROOT / "Cargo.lock").read_text())["package"]
    for package in packages:
        if not package.get("source", "").startswith("registry+"):
            continue
        name, version = package["name"], package["version"]
        base = f"{name}-{version}"
        url = f"https://static.crates.io/crates/{name}/{base}.crate"
        raw = read(base + ".crate", url, package["checksum"])
        texts = []
        with tarfile.open(fileobj=io.BytesIO(raw), mode="r:gz") as archive:
            def content(filename):
                return archive.extractfile(f"{base}/{filename}").read()

            spec = tomllib.loads(content("Cargo.toml").decode())["package"]
            for entry in archive:
                if entry.isfile() and NOTICE.match(Path(entry.name).name):
                    texts.append(archive.extractfile(entry).read().decode())
            if not texts and name in ("winapi-i686-pc-windows-gnu", "winapi-x86_64-pc-windows-gnu"):
                # Import libraries for Windows only. Use the Apache option.
                assert "Apache-2.0" in spec["license"]
                texts.append((ROOT / "LICENSE").read_text())
            if not texts:
                rev = json.loads(content(".cargo_vcs_info.json"))["git"]["sha1"]
                repo, filename, expected = EXTRA[rev]
                assert spec["repository"].removesuffix(".git") == "https://github.com/" + repo
                link = f"https://raw.githubusercontent.com/{repo}/{rev}/{filename}"
                texts.append(read(f"{rev}.{filename}", link, expected, normalize=True).decode())
        yield base, spec["license"], url, texts


def generate():
    parts = [
        "Rust components",
        "This inventory covers the registry packages in Cargo.lock, including build",
        "tools, tests and other platforms. A given device uses only a subset.",
        "Source archives are linked by version. Identical texts are printed once.",
    ]
    numbered = {}
    for base, term, url, texts in gather():
        refs = []
        for value in texts:
            clean = "\n".join(line.rstrip() for line in value.strip().splitlines())
            if not clean:
                raise ValueError(f"Empty notice in {base}")
            refs.append(str(numbered.setdefault(clean, len(numbered) + 1)))
        parts.extend(("", f"{base}  ·  {term}", url, "Texts  " + ", ".join(refs)))
    for value, index in numbered.items():
        parts.extend(("", f"—— Text {index} ——", "", value))
    DEST.write_text("\n".join(parts) + "\n", encoding="utf-8")


if __name__ == "__main__":
    generate()
