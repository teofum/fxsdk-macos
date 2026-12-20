#!/usr/bin/env fish
# Usage: fish setup-fxsdk-macos.fish [--forge] [path/to/backup.tar.gz]
# Run from a clean ~/.local/share/giteapc; Homebrew deps + PATH already set up.
# --forge clones all mirrored repos from git.planet-casio.com instead of GitHub.

set -l backup ""
set -l forge_mode 0
for arg in $argv
    switch $arg
        case --forge --original-forge
            set forge_mode 1
        case -h --help
            echo "Usage: fish setup-fxsdk-macos.fish [--forge] [path/to/backup.tar.gz]"
            echo "  --forge  clone repositories from git.planet-casio.com instead of GitHub mirrors"
            exit 0
        case '*'
            if test -z "$backup"
                set backup $arg
            else
                echo "Unexpected argument: $arg" >&2
                exit 1
            end
    end
end

set -l script_dir (cd (dirname (status -f)); and pwd)
set -l patches $script_dir/patches

# Host SDK flags exported by fish config must not leak into cross builds.
set -e CFLAGS CXXFLAGS LDFLAGS
set -gx PKG_CONFIG_PATH (brew --prefix)/lib/pkgconfig \
    (brew --prefix ncurses)/lib/pkgconfig \
    (brew --prefix libpng)/lib/pkgconfig \
    (brew --prefix libusb)/lib/pkgconfig \
    (brew --prefix sdl2)/lib/pkgconfig $PKG_CONFIG_PATH
fish_add_path $HOME/.local/bin

set -g root $HOME/.local/share/giteapc
mkdir -p $root/Lephenixnoir $root/Vhex-Kernel-Core

function clone_repo
    set -l owner $argv[1]
    set -l name $argv[2]
    set -l url $argv[3]
    set -l dest $root/$owner/$name
    mkdir -p (dirname $dest)
    if not test -d $dest
        git clone -b master $url $dest
    end
end

set -l github https://github.com/peltlasvulpine
set -l forge https://git.planet-casio.com

# 1. GiteaPC
if test $forge_mode -eq 1
    clone_repo Lephenixnoir GiteaPC $forge/Lephenixnoir/GiteaPC.git
else
    clone_repo Lephenixnoir GiteaPC $github/GiteaPC-mirror.git
end
make -C $root/Lephenixnoir/GiteaPC install PREFIX=$HOME/.local

# 2. Mirrored repos (or original forge with --forge)
if test $forge_mode -eq 1
    clone_repo Lephenixnoir fxsdk $forge/Lephenixnoir/fxsdk.git
    clone_repo Lephenixnoir gint $forge/Lephenixnoir/gint.git
    clone_repo Lephenixnoir sh-elf-gcc $forge/Lephenixnoir/sh-elf-gcc.git
    clone_repo Vhex-Kernel-Core fxlibc $forge/Vhex-Kernel-Core/fxlibc.git
else
    clone_repo Lephenixnoir fxsdk $github/fxsdk-mirror.git
    clone_repo Lephenixnoir gint $github/gint-mirror.git
    clone_repo Lephenixnoir sh-elf-gcc $github/sh-elf-gcc-mirror.git
    clone_repo Vhex-Kernel-Core fxlibc $github/fxlibc-mirror.git
end

# 3. Repos without a GitHub mirror: backup tarball if given, else original forge
if test -n "$backup"; and test -f "$backup"
    tar -xzf $backup -C $root/Lephenixnoir
    for r in OpenLibm sh-elf-binutils
        if not test -d $root/Lephenixnoir/$r/.git
            git -C $root/Lephenixnoir/$r init -q
        end
    end
else
    if not test -d $root/Lephenixnoir/OpenLibm
        git clone -b master https://git.planet-casio.com/Lephenixnoir/OpenLibm.git $root/Lephenixnoir/OpenLibm
    end
    if not test -d $root/Lephenixnoir/sh-elf-binutils
        git clone -b master https://git.planet-casio.com/Lephenixnoir/sh-elf-binutils.git $root/Lephenixnoir/sh-elf-binutils
    end
end

# 4. Patch fxsdk and build it
git -C $root/Lephenixnoir/fxsdk apply $patches/fxsdk-macos-build-fixes.patch
giteapc build -i Lephenixnoir/fxsdk:noudisks2

# 5. Patch sh-elf-gcc's configure.sh (host compiler C/C++ standards)
git -C $root/Lephenixnoir/sh-elf-gcc apply $patches/sh-elf-gcc-host-standards.patch

# 6. Configure, patch bundled zlib, build/install binutils
cd $root/Lephenixnoir/sh-elf-binutils
make -f giteapc.make configure PREFIX=$HOME/.local
git -C $root/Lephenixnoir/sh-elf-binutils apply $patches/sh-elf-binutils-2.42-zlib-macos-fdopen.patch
giteapc build --skip-configure -i Lephenixnoir/sh-elf-binutils

# 7. Configure, patch bundled zlib, build/install GCC stage 1
cd $root/Lephenixnoir/sh-elf-gcc
make -f giteapc.make configure PREFIX=$HOME/.local
git -C $root/Lephenixnoir/sh-elf-gcc apply $patches/sh-elf-gcc-14.1.0-zlib-macos-fdopen.patch
giteapc build --skip-configure -i Lephenixnoir/sh-elf-gcc

# 8. OpenLibm and fxlibc
giteapc build -i Lephenixnoir/OpenLibm
set -l fx $root/Vhex-Kernel-Core/fxlibc
rm -rf $fx/build-gint
cmake -S $fx -B $fx/build-gint -DFXLIBC_TARGET=gint \
    -DCMAKE_TOOLCHAIN_FILE=$fx/cmake/toolchain-sh.cmake -DFXLIBC_PREFIX_IS_FXSDK=1
giteapc build -i Vhex-Kernel-Core/fxlibc

# 9. GCC stage 2 (libstdc++) and gint
giteapc build -i Lephenixnoir/sh-elf-gcc
giteapc build -i Lephenixnoir/gint

echo "Done. Try: fxsdk new throwaway-project"
