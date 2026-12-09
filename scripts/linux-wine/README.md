# The reference Wine: WineHQ's own release, built here

vodka runs on Linux on a Wine built here: an official WineHQ release (`wine-11.23` by default, `TAG`
another), 64-bit only, with the patches of `wine-11.23/series`, VKD3D-Proton built from source, and of DXVK only
`dxgi.dll`. `build-wine.sh` installs it in the layout of a Proton build (`files/bin/wine`, `files/lib/wine/...`), so
`scripts/play-linux.sh` takes it as it would take a Proton. It is `play-linux.sh`'s default Wine
(`~/.local/share/vodka/wine-builds/wine-11.23-vodka`, with the VKD3D-Proton built into it); `--wine`, or `LARP_PROTON`
and `LARP_VKD3D` in the environment or the profile, name others:

```sh
scripts/linux-wine/build-wine.sh vodka          # the reference: the release with wine-11.23/series applied
scripts/linux-wine/build-wine.sh vanilla        # the release as tagged: the control of every measurement
scripts/linux-wine/build-vkd3d-proton.sh ~/.local/share/vodka/wine-builds/wine-11.23-vodka
python -I scripts/linux-wine/fetch_dxgi_nvapi.py ~/.local/share/vodka/wine-builds/wine-11.23-vodka

scripts/play-linux.sh        # takes ~/.local/share/vodka/wine-builds/wine-11.23-vodka by default
```

- **Both variants come from one source tree and one build tree** (`~/.cache/vodka-wine/wine-11.23`). Each run puts
  the source back to the tag and applies its variant's patches, so going from one to the other recompiles only what
  the patches touch (`ntdll.so` for the first, `wineboot` and `winedbg`'s modules for the second): the two
  installations differ in the patches and in nothing else.
- **Direct3D 12 only.** VKD3D-Proton is built from source at a pinned commit, 55efc53 (its 3.1 release crashes
  NVIDIA's driver on some of the title's compute programs, and 55efc53 is the first with
  `PIPELINE_LIBRARY_APP_CACHE_ONLY`, which vodka's pipeline blobs need). Of DXVK only `dxgi.dll` is taken, because dxvk-nvapi, which DLSS
  goes through, does not start under Wine's own dxgi; DXVK's Direct3D 9/10/11 are not installed. Without the fetch the
  launcher uses Wine's dxgi and says that DLSS cannot start.
- **The patches** (`wine-11.23/series`): `ntdll-virtual-locks.patch`, the address space's lock shared by the queries,
  the write watch calls and protection changes within one 64 KiB block, and no lock for the faults of guarded pages
  (its header says what changes, why, and what it measured). The server needs none: 11.23's keeps the views of a
  process in a tree, where older Wines searched a list of them on every map and unmap (37 to 43% of a core in `perf`
  with the title's 90,000 to 136,000 live views, 2026-11-30).
- **No windows** (`wineboot-winedbg-quiet.patch`): a prefix is made with no window — `wineboot` still installs
  `wine.inf` and waits for it, but no longer raises its "The Wine configuration … is being updated" dialog — and a
  crash prints its backtrace and exits instead of raising the "Program Error" dialog. `ShowCrashDialog`'s default is
  FALSE, and a value in `HKCU\Software\Wine\WineDbg` still overrides it: `reg add 'HKCU\Software\Wine\WineDbg' /v
  ShowCrashDialog /t REG_DWORD /d 1 /f` gives one prefix its dialog back. What a display holds is what
  `scripts/linux-wine/x_windows.py` prints, one line per window with its class and its name; run it under
  `xvfb-run` while a prefix is made, or beside a crasher, and the window is there or is not.
- **A bare `Sleep(0)`** (`ntdll-cheaper-yield.patch`): a non-alertable `NtDelayExecution` with a zero timeout, which
  is `Sleep(0)`, calls `sched_yield()` and returns `STATUS_SUCCESS` instead of going through `NtYieldExecution`,
  whose two `getrusage(RUSAGE_THREAD)` calls only say whether another thread ran, an answer `SleepEx` throws away.
  The title spins on `Sleep(0)`: 210 ns a call instead of 500 alone, 373 instead of 1,150 with 16 threads yielding at
  once (i7-10700KF, 2026-12-05; the header has the rest). `SwitchToThread` is unchanged and still returns FALSE when
  nothing else ran.
- **Another installation beside the player's**: `LARP_WINE_BUILDS=<folder> build-wine.sh vodka` builds from the
  same trees and installs elsewhere; copy `files/lib/wine/{vkd3d-proton,dxvk,nvapi}` from the installation it is
  compared with (or run the two scripts above on it) so that the two differ in the Wine patches only.
- **What it needs**: what Fedora's wine package is built with, plus Meson, glslang and MinGW's C++ for VKD3D-Proton.
  To keep those off the system, build in a toolbox and run the result on the system (Wine loads its libraries at
  run time, and the system has them when it can run the distribution's own Wine):

  ```sh
  toolbox create --container vodka-wine-build --release 45
  podman start vodka-wine-build
  podman exec -u root vodka-wine-build sh -c 'dnf -y builddep wine &&
      dnf -y install meson ninja-build glslang mingw64-gcc-c++ mingw64-winpthreads-static'
  toolbox run --container vodka-wine-build scripts/linux-wine/build-wine.sh vodka
  ```

  `root` in a rootless container is the user on the system, so no password is asked.
- **Room**: about 8 GB in `~/.cache/vodka-wine` and `~/.local/share/vodka/wine-builds` (the source, one build
  tree, two installations and VKD3D-Proton). The build trees can be removed once installed; a run clones and
  configures again.

The launcher side (its options and its profile, `~/.config/vodka/play-linux.env`) is in the header of
[`scripts/play-linux.sh`](../play-linux.sh).
