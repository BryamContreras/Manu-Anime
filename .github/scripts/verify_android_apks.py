"""Verify Android artifacts contain native binaries for the intended CPUs."""

import sys
from pathlib import Path
from zipfile import ZipFile


ELF_ARCHITECTURES = {
    "armeabi-v7a": (1, 40),  # ELF32, EM_ARM
    "arm64-v8a": (2, 183),  # ELF64, EM_AARCH64
    "x86_64": (2, 62),  # ELF64, EM_X86_64
}
REQUIRED_LIBRARIES = {
    "libapp.so",
    "libflutter.so",
    "libdartjni.so",
    "libdatastore_shared_counter.so",
    "libmediakitandroidhelper.so",
    "libmpv.so",
}
APK_ARCHITECTURES = {
    "armeabi-v7a": {"armeabi-v7a"},
    "arm64-v8a": {"arm64-v8a"},
    "x86_64": {"x86_64"},
    "arm-universal": {"armeabi-v7a", "arm64-v8a"},
}


def verify_apk(path, expected_abis):
    with ZipFile(path) as apk:
        libraries = {}
        for member in apk.infolist():
            parts = member.filename.split("/")
            if len(parts) == 3 and parts[0] == "lib" and parts[2].endswith(".so"):
                libraries.setdefault(parts[1], set()).add(parts[2])
        if set(libraries) != expected_abis:
            raise ValueError(
                f"{path.name} has {sorted(libraries)}, expected {sorted(expected_abis)}"
            )

        for abi, files in libraries.items():
            missing = REQUIRED_LIBRARIES - files
            if missing:
                raise ValueError(f"{path.name} is missing {abi} libraries {sorted(missing)}")
            elf_class, elf_machine = ELF_ARCHITECTURES[abi]
            for filename in files:
                with apk.open(f"lib/{abi}/{filename}") as library:
                    header = library.read(20)
                if (
                    len(header) != 20
                    or header[:4] != b"\x7fELF"
                    or header[4] != elf_class
                    or header[5] != 1
                    or int.from_bytes(header[18:20], "little") != elf_machine
                ):
                    raise ValueError(f"{path.name} has an invalid {abi}/{filename} ELF header")

    print(f"{path.name}: {', '.join(sorted(expected_abis))}")


if __name__ == "__main__":
    directory = Path(sys.argv[1])
    app_version = sys.argv[2]
    for variant, expected in APK_ARCHITECTURES.items():
        verify_apk(directory / f"Manu-Anime-{app_version}-{variant}.apk", expected)
