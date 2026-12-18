"""Stage pinned media_kit release files for Gradle and CMake before building."""

import hashlib
import subprocess
import sys
import time
from pathlib import Path
from tempfile import TemporaryDirectory


def fetch(folder, repo, tag, name, asset_id, sha256):
    path = Path("build", folder, name)
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.is_file() and hashlib.sha256(path.read_bytes()).hexdigest() == sha256:
        return
    # Both URLs refer to the same official release asset. Neither endpoint
    # requires a private token, and no file is installed until verified.
    urls = [
        f"https://github.com/{repo}/releases/download/{tag}/{name}",
        f"https://api.github.com/repos/{repo}/releases/assets/{asset_id}",
    ]
    with TemporaryDirectory(dir=path.parent) as tmp:
        partial = Path(tmp, name)
        for attempt in range(4):
            if attempt:
                time.sleep(2 ** attempt)
            result = subprocess.run([
                "curl", "-fsSL", "--connect-timeout", "15", "--max-time", "180",
                "--proto", "=https", "--proto-redir", "=https",
                "-H", "Accept: application/octet-stream", "-o", str(partial),
                urls[attempt % len(urls)],
            ])
            if result.returncode == 0 and hashlib.sha256(partial.read_bytes()).hexdigest() == sha256:
                partial.replace(path)
                print(f"Verified {name} (SHA-256)")
                return
    raise SystemExit(f"Could not download and verify {name}")


if __name__ == "__main__":
    if sys.argv[1:] == ["android"]:
        for abi, asset, digest in [
            ("arm64-v8a", 300465119, "4363dfa5d3d415b91c1f16f6fb90c3fe59a77dfd3f9b824d2b24b492d6b09df9"),
            ("armeabi-v7a", 300465118, "8ead114fc5a43348d89dc0eb8f41823e549b15115c29f73ee26973f973620995"),
            ("x86", 300465120, "94c13cb6188b774710e5e487afff6e500c4af504df74b2494d7b12cf9be8a66a"),
            ("x86_64", 300465116, "90268cd15f0766e07fb8e427388c621161177c9eb343c544f327bd63232bb236"),
        ]:
            fetch("media_kit_libs_android_video/v1.1.7", "media-kit/libmpv-android-video-build",
                  "v1.1.7", f"default-{abi}.jar", asset, digest)
    elif sys.argv[1:] == ["windows"]:
        fetch("windows/x64", "media-kit/libmpv-win32-video-build", "2023-09-24",
              "mpv-dev-x86_64-20230924-git-652a1dd.7z", 127476997,
              "dce982222d7a23e4a1c6f0fb6cc39f6e899a6714624b95ea49cff6558ee97572")
        fetch("windows/x64", "alexmercerind/flutter-windows-ANGLE-OpenGL-ES", "v1.0.1",
              "ANGLE.7z", 195530655,
              "cc5911bb15d596fd5a2b362613ad35b7093b427117269a7359054a65746a5f9a")
    else:
        raise SystemExit("Expected android or windows")
