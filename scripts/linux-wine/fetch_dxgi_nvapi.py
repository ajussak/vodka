#!/usr/bin/env python3
"""Put DXVK's dxgi.dll and dxvk-nvapi into a Wine build made by build-wine.sh, for DLSS under Wine.

The D3D12 runtime needs neither DXVK's Direct3D 9/10/11 nor its dxgi to draw: VKD3D-Proton does Direct3D 12 and
Wine's own dxgi presents. DLSS is the exception: NVIDIA's NGX reaches the card through dxvk-nvapi (MIT,
https://github.com/jp7677/dxvk-nvapi), which asks DXVK's dxgi (zlib, https://github.com/doitsujin/dxvk) for the
adapter's Vulkan handles and does not start under Wine's dxgi (dxvk-nvapi's README, "Wine / Wine-Staging"). So of
DXVK only dxgi.dll is taken, and of dxvk-nvapi the 64-bit nvapi64.dll and nvofapi64.dll, from the pinned releases
below, each archive checked against its SHA-256 before anything is written.

They go where a Proton build keeps them, which is where scripts/play-linux.sh copies them from into its
prefix: <build>/files/lib/wine/dxvk/x86_64-windows and <build>/files/lib/wine/nvapi/x86_64-windows, with each
project's license and a note of the source beside the folder.

Standard library only.

    python -I scripts/linux-wine/fetch_dxgi_nvapi.py ~/.local/share/vodka/wine-builds/wine-11.23-vanilla
"""
import argparse
import hashlib
import io
import os
import sys
import tarfile
import urllib.request

# name: version, archive (URL, SHA-256), {member: file name}, folder under files/lib/wine, license (URL, SHA-256),
# license name, source URL
PACKAGES = {
    "DXVK": {
        "version": "3.2",
        "archive": ("https://github.com/doitsujin/dxvk/releases/download/v3.2/dxvk-3.2.tar.gz",
                    "17449ed21602377971289eb2984750699825ac1bac3bbfa2426b2bba0f355692"),
        "members": {"dxvk-3.2/x64/dxgi.dll": "dxgi.dll"},
        "folder": "dxvk",
        "license": ("https://raw.githubusercontent.com/doitsujin/dxvk/v3.2/LICENSE",
                    "a5cb1a6ded7d2d7e92d550ba28edd21be2d1d4044662b399887351023e30ce64"),
        "license_name": "the zlib/libpng license",
        "source": "https://github.com/doitsujin/dxvk/tree/v3.2",
    },
    "dxvk-nvapi": {
        "version": "0.9.3",
        "archive": ("https://github.com/jp7677/dxvk-nvapi/releases/download/v0.9.3/dxvk-nvapi-v0.9.3.tar.gz",
                    "284033c38e463ba31d40466d650d0c411df6f64bbf8ed3d19c9ca0cadf31dfd3"),
        "members": {"./x64/nvapi64.dll": "nvapi64.dll", "./x64/nvofapi64.dll": "nvofapi64.dll"},
        "folder": "nvapi",
        "license": ("https://raw.githubusercontent.com/jp7677/dxvk-nvapi/v0.9.3/LICENSE",
                    "0f2092e013b5d234835ad2ac04e382fe67eca8810424ba157d527280e062f02c"),
        "license_name": "the MIT license",
        "source": "https://github.com/jp7677/dxvk-nvapi/tree/v0.9.3",
    },
}


def checked(data, sha256, url):
    """The bytes, if their SHA-256 is the pinned one; else the run stops and nothing of them is used."""
    got = hashlib.sha256(data).hexdigest()
    if got != sha256:
        raise SystemExit(f"{url}: SHA-256 {got}, expected {sha256}; not used")
    return data


def fetch(url, sha256):
    with urllib.request.urlopen(url, timeout=120) as response:
        return checked(response.read(), sha256, url)


def write(path, data):
    """Written beside and renamed, so a stopped run never leaves half a DLL where the launcher copies from."""
    part = path + ".part"
    with open(part, "wb") as dst:
        dst.write(data)
    os.replace(part, path)


def install(build, packages=PACKAGES, get=fetch):
    """Every package's files into <build>/files/lib/wine/<folder>; returns the paths written."""
    wine_lib = os.path.join(build, "files", "lib", "wine")
    if not os.path.isdir(wine_lib):
        raise SystemExit(f"{build} has no files/lib/wine: give the folder build-wine.sh installed Wine into")
    written = []
    for name, package in packages.items():
        archive = get(*package["archive"])
        license_text = get(*package["license"])
        folder = os.path.join(wine_lib, package["folder"])
        dlls = os.path.join(folder, "x86_64-windows")
        os.makedirs(dlls, exist_ok=True)
        with tarfile.open(fileobj=io.BytesIO(archive), mode="r:gz") as tar:
            for member, file_name in package["members"].items():
                with tar.extractfile(tar.getmember(member)) as src:
                    path = os.path.join(dlls, file_name)
                    write(path, src.read())
                    written.append(path)
        write(os.path.join(folder, "LICENSE"), license_text)
        files = ", ".join(package["members"].values())
        write(os.path.join(folder, "SOURCE.txt"),
              (f"{name} {package['version']}: {files}, unmodified, from\n{package['archive'][0]}\n"
               f"(SHA-256 {package['archive'][1]}).\nLicensed under {package['license_name']} (LICENSE).\n"
               f"Source: {package['source']}\n").encode())
    return written


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("build", help="the folder build-wine.sh installed Wine into (the one holding files/)")
    args = parser.parse_args()
    for path in install(os.path.expanduser(args.build)):
        print(path)
    return 0


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    sys.exit(main())
