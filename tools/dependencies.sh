#!/bin/bash
# Build the pinned runtime dependencies into a local prefix.
set -euo pipefail
jobs=${SOURCE_METAL_JOBS:-4}
third="$1/thirdparty"
work="$2"
prefix="$work/prefix"
mkdir -p "$work/src" "$prefix/lib/pkgconfig"
export PKG_CONFIG_PATH="$prefix/lib/pkgconfig"
checkout() {
    local url=$1 dir=$2 tag=$3 rev=$4
    if [[ ! -d "$dir/.git" ]]; then git clone --quiet --depth 1 --branch "$tag" "$url" "$dir"; fi
    [[ $(git -C "$dir" rev-parse HEAD) == "$rev" ]] || { echo "Wrong source revision for $tag" >&2; exit 1; }
}
build_cmake() {
    local source=$1 out=$2
    shift 2
    cmake -S "$source" -B "$work/$out" -DCMAKE_INSTALL_PREFIX="$prefix" \
        -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DCMAKE_BUILD_TYPE=Release "$@"
    cmake --build "$work/$out" -j"$jobs"
    cmake --install "$work/$out"
}
archive="$work/src/SDL3-3.4.22.tar.gz"
if [[ ! -f "$archive" ]]; then
    curl -fLSs --retry 3 https://github.com/libsdl-org/SDL/releases/download/release-3.4.22/SDL3-3.4.22.tar.gz -o "$archive.partial"
    mv "$archive.partial" "$archive"
fi
printf '%s  %s\n' 60311d7eb782ba4db8dcf29c01c25e04071973a464a31dd96016dcdbe3ec9427 "$archive" | shasum -a 256 -c -
if [[ ! -d "$work/src/SDL3-3.4.22" ]]; then tar -xzf "$archive" -C "$work/src"; fi
build_cmake "$work/src/SDL3-3.4.22" sdl3 -DSDL_STATIC=OFF -DSDL_SHARED=ON -DSDL_TEST_LIBRARY=OFF
checkout https://github.com/pnggroup/libpng.git "$work/src/libpng" v1.6.55 c3e304954a9cfd154bc0dfbfea2b01cd61d6546d
build_cmake "$third/freetype" ft -DBUILD_SHARED_LIBS=ON -DFT_DISABLE_BZIP2=ON \
    -DFT_DISABLE_HARFBUZZ=ON -DFT_DISABLE_BROTLI=ON -DFT_DISABLE_PNG=ON
build_cmake "$work/src/libpng" png-modern -DPNG_STATIC=OFF -DPNG_TESTS=OFF -DPNG_TOOLS=OFF
build_cmake "$third/libjpeg" jpeg -DBUILD_SHARED_LIBS=ON -DBUILD_EXECUTABLES=OFF -DBUILD_TESTS=OFF
printf 'Name: libjpeg\nDescription: JPEG library\nVersion: 9\nLibs: -L%s/lib -ljpeg\nCflags: -I%s/include\n' "$prefix" "$prefix" >"$prefix/lib/pkgconfig/libjpeg.pc"
archive="$work/src/fontconfig-2.15.0.tar.xz"
if [[ ! -f "$archive" ]]; then
    curl -fLSs https://www.freedesktop.org/software/fontconfig/release/fontconfig-2.15.0.tar.xz -o "$archive.partial"
    mv "$archive.partial" "$archive"
fi
printf '%s  %s\n' 63a0658d0e06e0fa886106452b58ef04f21f58202ea02a94c39de0d3335d7c0e "$archive" | shasum -a 256 -c -
if [[ ! -f "$work/src/fontconfig-2.15.0/configure" ]]; then tar -xJf "$archive" -C "$work/src"; fi
mkdir -p "$work/fc"
cd "$work/fc"
EXPAT_LIBS=-lexpat EXPAT_CFLAGS="-I$(xcrun --show-sdk-path)/usr/include" \
    "$work/src/fontconfig-2.15.0/configure" --prefix="$prefix" --disable-docs \
    --disable-static --disable-cache-build --with-default-fonts=/System/Library/Fonts --with-add-fonts=/Library/Fonts
make -j"$jobs"
make install
