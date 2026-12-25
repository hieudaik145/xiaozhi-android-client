#!/usr/bin/env python3
"""Prepare a pinned debug-only Sherpa KWS AAR; no app runtime downloads."""
from __future__ import annotations

import argparse
import hashlib
import os
from pathlib import Path
import struct
import tempfile
import urllib.request
import zipfile

VERSION = "2.0.2"
SHERPA_SOURCE = "5d2bd37de78b223a2e8e00e25483d12c5b164299"
HF_PIN = "41c194da6a291accc924ecda0118395c0565fab9"
AAR = f"sherpa-onnx-static-link-onnxruntime-{VERSION}.aar"
AAR_SHA = "cb73564809268c8b96bf98f1a32b0b3b611e01d028d22f10beb57ef55418c0cb"
APKS = {
    "arm64-v8a": "8719de880bab6ac8b74df1c7a956cfa501e56e9616e68ddef7fe14e630545117",
    "armeabi-v7a": "dbda4c94aec770e93e2f26543cf64b0e424e8d96aa26f9bfa81a68199020a3a2",
    "x86": "5c32b0aeb43d10c5aee79f76d9c075644b1912beda60ad26a607e6d5c456fce0",
    "x86_64": "792acae5d5888adad89935b314ffbf3abd7f128824818ae00673b97c26c79e13",
}
ABI_MACHINE = {"arm64-v8a": 183, "armeabi-v7a": 40, "x86": 3, "x86_64": 62}
NATIVE = ("libonnxruntime.so", "libsherpa-onnx-jni.so")
INPUT_LIMIT = 160 * 1024 * 1024


def sha(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def artifact(cache: Path, name: str, url: str, expected: str, download: bool) -> Path:
    path = cache / name
    if path.exists():
        if sha(path) != expected:
            raise RuntimeError(f"Pinned input does not match: {name}")
        return path
    if not download:
        raise RuntimeError(f"Missing offline input {name}; use --download explicitly.")
    cache.mkdir(parents=True, exist_ok=True)
    fd, work_name = tempfile.mkstemp(dir=cache, suffix=".part")
    work = Path(work_name)
    try:
        request = urllib.request.Request(url, headers={"User-Agent": "RobotAI-KWS-build"})
        with os.fdopen(fd, "wb") as output, urllib.request.urlopen(request, timeout=60) as reply:
            n = 0
            while chunk := reply.read(1024 * 1024):
                n += len(chunk)
                if n > INPUT_LIMIT:
                    raise RuntimeError(f"Unexpectedly large input: {name}")
                output.write(chunk)
        if sha(work) != expected:
            raise RuntimeError(f"Download checksum mismatch: {name}")
        os.replace(work, path)
        return path
    finally:
        work.unlink(missing_ok=True)


def check_elf(abi: str, name: str, data: bytes) -> None:
    if data[:4] != b"\x7fELF" or data[5] != 1:
        raise RuntimeError(f"Unexpected ELF: {abi}/{name}")
    if struct.unpack_from("<H", data, 18)[0] != ABI_MACHINE[abi]:
        raise RuntimeError(f"Unexpected ELF machine: {abi}/{name}")
    if data[4] == 2:
        offset = struct.unpack_from("<Q", data, 32)[0]
        entry, count = struct.unpack_from("<HH", data, 54)
        alignment, layout = 48, "<Q"
    elif data[4] == 1:
        offset = struct.unpack_from("<I", data, 28)[0]
        entry, count = struct.unpack_from("<HH", data, 42)
        alignment, layout = 28, "<I"
    else:
        raise RuntimeError(f"Unknown ELF layout: {abi}/{name}")
    loads = [
        struct.unpack_from(layout, data, p + alignment)[0]
        for p in (offset + i * entry for i in range(count))
        if struct.unpack_from("<I", data, p)[0] == 1
    ]
    if not loads or min(loads) < 0x4000:
        raise RuntimeError(f"Unaligned native fixture: {abi}/{name}")
    if name == "libsherpa-onnx-jni.so":
        if b"KeywordSpotter" not in data or any(
            marker in data for marker in (b"espeak-ng-data", b"espeak_Initialize", b"OfflineTts_")
        ):
            raise RuntimeError(f"Unexpected native capabilities: {abi}/{name}")


def deterministic_entry(target: zipfile.ZipFile, name: str, body: bytes) -> None:
    info = zipfile.ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
    info.create_system = 3
    info.external_attr = 0o100644 << 16
    info.compress_type = zipfile.ZIP_STORED
    target.writestr(info, body)


def prepare(cache: Path, output: Path, download: bool) -> None:
    common = artifact(
        cache, AAR,
        f"https://github.com/k2-fsa/sherpa-onnx/releases/download/v{VERSION}/{AAR}",
        AAR_SHA, download,
    )
    natives: dict[str, Path] = {}
    for abi, digest in APKS.items():
        apk = f"sherpa-onnx-{VERSION}-{abi}-kws-en-gigaspeech-zipformer.apk"
        natives[abi] = artifact(
            cache, apk,
            f"https://huggingface.co/csukuangfj2/sherpa-onnx-apk/resolve/{HF_PIN}/"
            f"kws/{VERSION}/{apk}",
            digest, download,
        )
    output.mkdir(parents=True, exist_ok=True)
    target = output / "sherpa-onnx-lockwake.aar"
    fd, tmp_name = tempfile.mkstemp(dir=output, suffix=".part")
    os.close(fd)
    tmp = Path(tmp_name)
    try:
        with zipfile.ZipFile(tmp, "w") as out, zipfile.ZipFile(common) as source:
            # From the matching-version wrapper, only the JVM classes and
            # minimal AAR metadata. No general/TTS JNI libraries.
            for name in ("AndroidManifest.xml", "R.txt", "classes.jar"):
                deterministic_entry(out, name, source.read(name))
            for abi, apk in natives.items():
                with zipfile.ZipFile(apk) as kw:
                    expected = {f"lib/{abi}/{name}" for name in NATIVE}
                    found = [item for item in kw.namelist() if item.startswith("lib/") and item.endswith(".so")]
                    if len(found) != len(expected) or set(found) != expected:
                        raise RuntimeError(f"Unexpected native inventory: {apk.name}")
                    for name in NATIVE:
                        data = kw.read(f"lib/{abi}/{name}")
                        check_elf(abi, name, data)
                        deterministic_entry(out, f"jni/{abi}/{name}", data)
        digest = sha(tmp)
        os.replace(tmp, target)
        (output / "sherpa-onnx-lockwake.sha256").write_text(digest + "\n", encoding="ascii")
        print(f"Sherpa KWS-only {VERSION}: {target.name}, SHA-256 {digest}")
        print("Pinned source:", SHERPA_SOURCE, "| verified four 16 KiB-aligned ABIs")
    finally:
        tmp.unlink(missing_ok=True)


def main() -> None:
    app = Path(__file__).resolve().parent / "app"
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache", type=Path, default=app / "local-deps" / "downloads")
    parser.add_argument("--download", action="store_true", help="fetch missing pinned upstream build inputs")
    args = parser.parse_args()
    prepare(args.cache, app / "local-deps", args.download)


if __name__ == "__main__":
    main()
