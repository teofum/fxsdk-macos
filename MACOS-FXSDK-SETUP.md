# Building the CASIO fxSDK toolchain on macOS (Apple Silicon)

This guide describes setting up the CASIO fxSDK toolchain on macOS (Apple Silicon) using GiteaPC, GitHub mirrors where available, and the original forge repos for the two unmirrored repositories. An optional `--forge` flag switches all mirrored repos to the original git forge, and an optional backup tarball can replace the two forge clones.

## 1. Prerequisites (Homebrew)

Install the build/runtime dependencies and the GNU tools that macOS either lacks or ships too old:

```fish
brew install bash cmake pkgconf libpng libusb sdl2 ncurses gnu-getopt \
    pillow texinfo make gettext
```

Notes:

- `bash` provides GNU Bash 5.x. macOS ships Bash 3.2 at `/bin/bash`, which lacks `${var^^}` uppercase expansion and causes `bad substitution` in the fxSDK shell scripts. The scripts use `#!/usr/bin/env bash`, so installing Homebrew `bash` (linked into `/opt/homebrew/bin`, which should come before `/bin` in `PATH`) is enough; no script patching is needed.
- `ncurses` is keg-only; the setup script puts its pkg-config directory on `PKG_CONFIG_PATH`.
- `gnu-getopt` is keg-only; make sure `/opt/homebrew/opt/gnu-getopt/bin` is on `PATH`.
- `pillow` supplies Python Pillow for `fxconv`; it pulls in/uses the Homebrew Python.
- `texinfo` provides `makeinfo` (binutils builds its info docs during `make all`).
- `make` provides `gmake` (GNU Make 4.x). Xcode's GNU Make 3.81 has a parallel-build race in GCC's libgcc (`libgcc_tm.h` missing); `sh-elf-gcc/build.sh` automatically prefers `gmake` when present.
- `gettext` provides `msgfmt` used by configure checks.
- Do not rely on `CPATH`; pkg-config supplies include paths.
- If you have host SDK flags exported globally (for example `CFLAGS=-isysroot ...`, `CXXFLAGS=...`, or `LDFLAGS=-L.../usr/lib` in your shell/fish startup files), clear them before the build so they do not leak into cross-compilation. The setup script does `set -e CFLAGS CXXFLAGS LDFLAGS`.

Ensure `/opt/homebrew/bin`, `/opt/homebrew/opt/gnu-getopt/bin`, and `~/.local/bin` are on `PATH`. The script adds `~/.local/bin` with `fish_add_path`.

## 2. Repository sources

GiteaPC installs into `~/.local/share/giteapc/<owner>/<repo>` and `~/.local/bin`. GitHub mirrors exist for five of the repositories (use their `master` branches, not the mirrors' default `dev` branch):

| GiteaPC repo | Source used |
| --- | --- |
| `Lephenixnoir/GiteaPC` | `https://github.com/peltlasvulpine/GiteaPC-mirror.git` (`master`) |
| `Lephenixnoir/fxsdk` | `https://github.com/peltlasvulpine/fxsdk-mirror.git` (`master`) |
| `Lephenixnoir/gint` | `https://github.com/peltlasvulpine/gint-mirror.git` (`master`, full clone so tags exist for version detection) |
| `Vhex-Kernel-Core/fxlibc` | `https://github.com/peltlasvulpine/fxlibc-mirror.git` (`master`) |
| `Lephenixnoir/sh-elf-gcc` | `https://github.com/peltlasvulpine/sh-elf-gcc-mirror.git` (`master`) |
| `Lephenixnoir/OpenLibm` | original forge, unless the optional backup tarball is supplied |
| `Lephenixnoir/sh-elf-binutils` | original forge, unless the optional backup tarball is supplied |

`OpenLibm` and `sh-elf-binutils` have no peltlasvulpine mirror. The script accepts an optional backup tarball containing top-level `OpenLibm/` and `sh-elf-binutils/` GiteaPC trees. If the tarball is omitted or unavailable, the script clones both from `https://git.planet-casio.com/Lephenixnoir/...git` instead.

Passing `--forge` makes the script clone all five mirrored repositories (`GiteaPC`, `fxsdk`, `gint`, `fxlibc`, `sh-elf-gcc`) from `https://git.planet-casio.com/...` rather than the GitHub mirrors, in case the mirrors disappear or go stale. `OpenLibm` and `sh-elf-binutils` still use a supplied backup tarball if present, otherwise the forge.

## 3. Patches

Keep the `patches/` directory next to `setup-fxsdk-macos.fish`. All patches are ordinary `git apply` patches.

1. **`fxsdk-macos-build-fixes.patch`**
   - `CMakeLists.txt`: add `-D_DARWIN_C_SOURCE` alongside `-D_GNU_SOURCE`. On macOS, `_GNU_SOURCE` does not set `__DARWIN_C_LEVEL` to full; `strndup`, `asprintf`, and `vasprintf` declarations stay hidden otherwise.
   - `fxsdk/gdb-bridge.c`: add `#include <string.h>` for `strncpy`, `memcpy`, and `strcmp` (Linux libc headers pull it in transitively; macOS headers do not). This is the same fix upstream has on `dev` (`6d75c3a`).

2. **`sh-elf-gcc-host-standards.patch`**
   - `configure.sh`: pass `CC="cc -std=gnu17" CXX="c++ -std=gnu++14"` when configuring GCC 14.1. Newer host compilers default to newer C/C++ standards (GCC 16 defaults to C++20/23, where `u8"..."` is `const char8_t[]` and GCC's `libcody` fails to compile). This matches the upstream `dev` fix and is harmless with Apple Clang 17.

3. **`sh-elf-binutils-2.42-zlib-macos-fdopen.patch`**
   - `binutils-2.42/zlib/zutil.h`: disable the obsolete classic-Mac block guarded by `#if defined(MACOS) || defined(TARGET_OS_MAC)`. Modern macOS SDKs define `TARGET_OS_MAC`, and this old zlib then defines `fdopen(fd,mode) NULL`, which breaks the `<stdio.h>` declaration of `fdopen` (`_stdio.h:322: expected identifier or '('`). Modern macOS has `fdopen`, so the block is unnecessary. The source tree must have been downloaded/extracted by the binutils configure step before applying this patch.

4. **`sh-elf-gcc-14.1.0-zlib-macos-fdopen.patch`**
   - `gcc-14.1.0/zlib/zutil.h`: the exact same old-zlib `fdopen`/`TARGET_OS_MAC` fix for GCC's bundled zlib copy. GCC 14.1 vendors its own copy of the same zlib.

No file patch is needed for gint, OpenLibm, or fxlibc. However, fxlibc must be configured so its install prefix is the fxSDK sysroot, not CMake's default `/usr/local`. The script removes any stale `build-gint` and explicitly configures with `-DFXLIBC_PREFIX_IS_FXSDK=1`, which makes fxlibc use `fxsdk path include` and `fxsdk path lib` (`~/.local/share/fxsdk/sysroot/sh3eb-elf/{include,lib}`).

## 4. Build order

The script does the following:

1. Clone/install GiteaPC from its GitHub mirror (or the original forge with `--forge`) and run `make install PREFIX=$HOME/.local`.
2. Clone the four mirrored source repos into the GiteaPC tree (from the forge with `--forge`); extract the backup tarball or clone `OpenLibm` and `sh-elf-binutils` from the forge.
3. Apply `fxsdk-macos-build-fixes.patch`.
4. Build/install fxsdk with the `:noudisks2` configuration (macOS has no UDisks2).
5. Apply `sh-elf-gcc-host-standards.patch`.
6. Configure binutils (`make -f giteapc.make configure PREFIX=$HOME/.local`, which downloads/extracts binutils 2.42), apply the binutils zlib patch, then build/install with `giteapc build --skip-configure -i Lephenixnoir/sh-elf-binutils`.
7. Configure GCC (`make -f giteapc.make configure PREFIX=$HOME/.local`, which downloads/extracts GCC 14.1), apply the GCC zlib patch, then build/install stage 1 with `giteapc build --skip-configure -i Lephenixnoir/sh-elf-gcc`.
8. Build/install `OpenLibm`, then preconfigure fxlibc with the fxSDK sysroot flag and build/install it.
9. Re-run GCC to build and install libstdc++ (stage 2), then build/install gint.
10. Verify with:

```fish
fxsdk new throwaway-project
cd throwaway-project
fxsdk build-fx
fxsdk build-cg
ls MyAddin.g1a MyAddin.g3a
```

## 5. Running the script

From a clean GiteaPC directory (remove an old `~/.local/share/giteapc` first if re-running from scratch):

```fish
cd /path/to/fxsdk-macos
fish setup-fxsdk-macos.fish
# use the original git forge instead of the GitHub mirrors:
fish setup-fxsdk-macos.fish --forge
# optionally use a backup tarball instead of cloning OpenLibm/binutils from the forge:
fish setup-fxsdk-macos.fish /path/to/backup.tar.gz
fish setup-fxsdk-macos.fish --forge /path/to/backup.tar.gz
```

The script assumes the Homebrew packages and `PATH` from section 1 are already set up.
