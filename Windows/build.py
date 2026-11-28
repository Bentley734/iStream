#!/usr/bin/env python3
"""Build the portable Windows application using Roslyn and .NET Framework 4.8 reference assemblies."""
import argparse
from hashlib import sha256
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tempfile
from zipfile import ZipFile, ZIP_DEFLATED

ROOT = Path(__file__).resolve().parent.parent
VLC_NAME = "VideoLAN.LibVLC.Windows.3.0.24.nupkg"
VLC_DIGEST = "3da3f37ee2b2b10e5c788d830a3b513658c36521ea1b0f966ed86eb69f41ef3c"
ARCHITECTURES = ("x86", "x64", "arm64")
PLAYBACK = {
    "audio_filter", "audio_mixer", "audio_output", "codec", "demux", "d3d11", "d3d9",
    "logger", "packetizer", "spu", "stream_filter", "text_renderer", "video_chroma",
    "video_filter", "video_output",
}
TRANSPORT = {
    "libfilesystem_plugin.dll", "libhttp_plugin.dll", "libhttps_plugin.dll",
    "libattachment_plugin.dll", "libgnutls_plugin.dll", "libxml_plugin.dll",
}


def version():
    return re.search(r"^  MARKETING_VERSION: ([0-9.]+)$",
                     (ROOT / "project.yml").read_text(), re.MULTILINE).group(1)


def dependency(path):
    if not path.is_file():
        path.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory() as temp:
            downloaded = Path(temp) / VLC_NAME
            subprocess.run(["curl", "--fail", "--location", "--retry", "2", "--output", str(downloaded),
                            "https://api.nuget.org/v3-flatcontainer/videolan.libvlc.windows/3.0.24/videolan.libvlc.windows.3.0.24.nupkg"],
                           check=True)
            verify_dependency(downloaded)
            shutil.copy2(downloaded, path)
    verify_dependency(path)
    return path


def verify_dependency(path):
    with path.open("rb") as file:
        digest = sha256()
        for block in iter(lambda: file.read(1024 * 1024), b""):
            digest.update(block)
    if digest.hexdigest() != VLC_DIGEST:
        raise SystemExit("The VLC package did not match the pinned SHA-256 digest.")


def icon(destination):
    sizes = (16, 32, 64, 128, 256)
    parts = [(ROOT / "Resources/Icons.xcassets/DesktopIcon.appiconset" / f"Icon-{size}.png").read_bytes() for size in sizes]
    offset = 6 + 16 * len(parts)
    contents = struct.pack("<HHH", 0, 1, len(parts))
    for size, part in zip(sizes, parts):
        dimension = size % 256
        contents += struct.pack("<BBBBHHII", dimension, dimension, 0, 0, 1, 32, len(part), offset)
        offset += len(part)
    destination.write_bytes(contents + b"".join(parts))


def add_vlc(bundle, package):
    with ZipFile(package) as source:
        for architecture in ARCHITECTURES:
            prefix = f"build/{architecture}/"
            for name in source.namelist():
                if not name.startswith(prefix) or not name.endswith(".dll"):
                    continue
                relative = name[len(prefix):]
                parts = relative.split("/")
                if relative in {"libvlc.dll", "libvlccore.dll"} or (
                    len(parts) == 3 and parts[0] == "plugins" and ".." not in parts and
                    (parts[1] in PLAYBACK or parts[2] in TRANSPORT)
                ):
                    bundle.writestr(f"Runtime/{architecture}/{relative}", source.read(name))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--compiler", type=Path, required=True)
    parser.add_argument("--references", type=Path, required=True)
    parser.add_argument("--vlc", type=Path, default=ROOT / "Dependencies" / VLC_NAME)
    parser.add_argument("--output", type=Path, default=ROOT / "dist")
    args = parser.parse_args()
    package = dependency(args.vlc)
    current = version()
    args.output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as temp:
        stage = Path(temp)
        app = stage / "iStream.exe"
        assembly = stage / "BuildInfo.cs"
        assembly.write_text(
            f'[assembly: System.Reflection.AssemblyVersion("{current}.0")]\n'
            f'[assembly: System.Reflection.AssemblyFileVersion("{current}.0")]\n'
            f'namespace IStream.Windows {{ internal static class BuildInfo {{ internal const string Version = "{current}"; }} }}\n'
        )
        ico = stage / "iStream.ico"
        icon(ico)
        command = [str(args.compiler)]
        if args.compiler.suffix == ".dll":
            command.insert(0, os.environ.get("DOTNET_HOST_PATH", "dotnet"))
        flags = ["/nologo", "/target:winexe", "/platform:anycpu", "/langversion:7.3", "/optimize+",
                 "/codepage:65001", "/nostdlib+", "/out:" + str(app), "/win32icon:" + str(ico)]
        flags.append("/resource:" + str(ROOT / "Resources" / "AnimeSources.json") + ",IStream.AnimeSources.json")
        for reference in ("mscorlib", "System", "System.Core", "System.Drawing", "System.Windows.Forms", "System.Web",
                          "System.Web.Extensions", "System.Net.Http", "System.Security"):
            flags.append("/reference:" + str(args.references / (reference + ".dll")))
        subprocess.run(command + flags + [str(assembly)] + [str(file) for file in sorted((ROOT / "Windows").glob("*.cs"))],
                       check=True)
        destination = args.output / f"iStream-Windows-v{current}.zip"
        with ZipFile(destination, "w", ZIP_DEFLATED) as bundle:
            bundle.write(app, "iStream.exe")
            add_vlc(bundle, package)
            for file in ("VideoLAN-LICENSE.txt", "VideoLAN-SOURCE.txt", "iPlex-PROVENANCE.txt"):
                bundle.write(ROOT / "Resources" / file, "Notices/" + file)
            bundle.write(ROOT / "Windows/README.txt", "README.txt")
        print(destination)


if __name__ == "__main__":
    main()
