#!/bin/bash
# Builds the TF2VR Metamod:Source + SourceMod release bundle for Linux x64 dedicated servers.
#
#   scripts/build.sh [--in-container] [--disable-autoupdate]
#                    [--server-so PATH --abi-checker PATH [--baseline PATH] [--allow-file PATH]]
#
# Outputs under ${TFVR_SM_WORK_DIR:-_build}/:
#   tfvr/{addons,cfg/sourcemod,README_TF2VR_SOURCEMOD.txt}
#   tf2vr-sourcemod-linux64-sm<SM_VER>-mms<MMS_VER>.tar.gz
#   tf2vr-sourcemod-linux64-sm<SM_VER>-mms<MMS_VER>.tar.gz.sha256
#
# Only two binaries differ from the stock AlliedModders releases pinned below:
#   addons/metamod/bin/linux64/server.so          patches/metamod-loader-tfvr.patch
#   addons/sourcemod/bin/x64/sourcemod.2.tf2.so   patches/sourcemod-core-tfvr.patch +
#                                                 patches/hl2sdk-keyvalues-sdk2013.patch
set -euo pipefail

script_dir=$(cd "$(dirname -- "$0")" && pwd)
repo=$(cd "$script_dir/.." && pwd)
work="${TFVR_SM_WORK_DIR:-$repo/_build}"
image="registry.gitlab.steamos.cloud/steamrt/sniper/sdk:latest"

# Bump these together: the patched loader and core must match the stock tarballs they replace.
MMS_VER="1.12.0-git1219"
MMS_URL="https://mms.alliedmods.net/mmsdrop/1.12/mmsource-${MMS_VER}-linux.tar.gz"
MMS_COMMIT="02ee4a312525d17b2f6d2f21a953d06a30e86a3f"
SM_VER="1.12.0-git7260"
SM_URL="https://github.com/alliedmodders/sourcemod/releases/download/1.12.0.7260/sourcemod-${SM_VER}-linux.tar.gz"
SM_COMMIT="3f7460671f7adc4a3c6791a47d21ba3e7b5fba91"
HL2SDK_COMMIT="631a7b6c0cbbb6941cf22e434620911a0bdfd478"
AMBUILD_COMMIT="5b0aa725beef33c9cf6a1b00659a010c3d9120d3"

in_container=0
if [[ "${TFVR_IN_CONTAINER:-0}" == "1" ]] || grep -qi 'steamrt' /etc/os-release 2>/dev/null; then
    in_container=1
fi
disable_autoupdate=0
server_so=""
abi_checker=""
abi_baseline=""
abi_allow_file=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --in-container)
            in_container=1
            shift
            ;;
        --disable-autoupdate)
            disable_autoupdate=1
            shift
            ;;
        --server-so)
            server_so=$(realpath "$2")
            shift 2
            ;;
        --abi-checker)
            abi_checker=$(realpath "$2")
            shift 2
            ;;
        --baseline)
            abi_baseline=$(realpath "$2")
            shift 2
            ;;
        --allow-file)
            abi_allow_file=$(realpath "$2")
            shift 2
            ;;
        -h|--help)
            sed -n '2,15p' "$0" | sed 's/^# \?//'
            exit 0
            ;;
        *)
            echo "Unknown argument: $1" >&2
            exit 2
            ;;
    esac
done

checkout() {  # url dir commit
    if [[ ! -d "$work/src/$2/.git" ]]; then
        git clone -q --filter=blob:none "$1" "$work/src/$2"
    fi
    git -C "$work/src/$2" fetch -q origin "$3" 2>/dev/null || true
    git -C "$work/src/$2" checkout -q --force "$3"
    git -C "$work/src/$2" clean -qfdx -e build
}

run_in_sniper() {  # subdir cmd_template_using_SRCROOT
    local subdir=$1
    local cmd=$2
    if (( in_container )); then
        (
            cd "$work/src/$subdir"
            SRCROOT="$work/src" PYTHONPATH="$work/src/ambuild" CC=gcc CXX=g++ bash -c "$cmd"
        )
        return
    fi

    local rt="${SOURCE_SDK_CONTAINER_RUNTIME:-}"
    if [[ -z "$rt" ]]; then
        if command -v podman >/dev/null 2>&1; then rt=podman; else rt=docker; fi
    fi
    if [[ "$rt" == "podman" ]]; then
        podman run --rm --userns=keep-id -v "$work/src:/b:Z" -w "/b/$subdir" \
            -e SRCROOT=/b -e PYTHONPATH=/b/ambuild -e CC=gcc -e CXX=g++ "$image" bash -c "$cmd"
    else
        docker run --rm --user "$(id -u):$(id -g)" -v "$work/src:/b" -w "/b/$subdir" \
            -e SRCROOT=/b -e PYTHONPATH=/b/ambuild -e CC=gcc -e CXX=g++ "$image" bash -c "$cmd"
    fi
}

mkdir -p "$work/src"
checkout https://github.com/alliedmodders/metamod-source metamod-source "$MMS_COMMIT"
checkout https://github.com/alliedmodders/sourcemod sourcemod "$SM_COMMIT"
git -C "$work/src/sourcemod" submodule update -q --init --recursive --depth 1
checkout https://github.com/alliedmodders/hl2sdk hl2sdk-tf2 "$HL2SDK_COMMIT"
checkout https://github.com/alliedmodders/ambuild ambuild "$AMBUILD_COMMIT"

git -C "$work/src/metamod-source" apply --ignore-whitespace "$repo/patches/metamod-loader-tfvr.patch"
git -C "$work/src/sourcemod" apply --ignore-whitespace "$repo/patches/sourcemod-core-tfvr.patch"
git -C "$work/src/hl2sdk-tf2" apply --ignore-whitespace "$repo/patches/hl2sdk-keyvalues-sdk2013.patch"
# hl2sdk headers trip gcc 10 warnings; upstream builds with -Werror on newer toolchains.
sed -i "/^      '-Werror',$/d" "$work/src/sourcemod/AMBuildScript"

echo "== building Metamod loader"
run_in_sniper metamod-source/loader 'g++ -shared -fPIC -O2 -fvisibility=hidden -fvisibility-inlines-hidden \
    -static-libgcc -static-libstdc++ -I. -I../core/sourcehook -D_LINUX -DPOSIX \
    -Dstricmp=strcasecmp -D_stricmp=strcasecmp -D_strnicmp=strncasecmp -Dstrnicmp=strncasecmp \
    -D_snprintf=snprintf -D_vsnprintf=vsnprintf -D_alloca=alloca -Dstrcmpi=strcasecmp \
    -DHAVE_STDINT_H -DLIB_PREFIX=\"lib\" -DLIB_SUFFIX=\".so\" -Wno-non-virtual-dtor \
    -fno-exceptions -fno-rtti loader.cpp utility.cpp serverplugin.cpp gamedll.cpp -ldl -o server.so'

echo "== building SourceMod core"
rm -rf "$work/src/sourcemod/build"
run_in_sniper sourcemod 'mkdir build && cd build &&
    python3 ../configure.py --sdks=tf2 --targets=x86_64 --no-mysql --enable-optimize \
        --mms-path="$SRCROOT/metamod-source" --hl2sdk-root="$SRCROOT" >/dev/null &&
    python3 -c "import sys; sys.argv=[\"ambuild\"]; from ambuild2.run import cli_run; cli_run()" > ../build.log 2>&1 ||
    { tail -40 ../build.log; exit 1; }'

echo "== assembling bundle"
rm -rf "$work/tfvr" "$work/stock"
mkdir -p "$work/tfvr" "$work/stock"
curl -fsSL "$MMS_URL" | tar -xz -C "$work/stock"
curl -fsSL "$SM_URL" | tar -xz -C "$work/stock"
cp -r --preserve=mode "$work/stock/addons" "$work/stock/cfg" "$work/tfvr/"
rm "$work/tfvr/addons/metamod.vdf"  # 32-bit loader entry; metamod_x64.vdf stays
install -m 755 "$work/src/metamod-source/loader/server.so" "$work/tfvr/addons/metamod/bin/linux64/server.so"
install -m 755 "$work/src/sourcemod/build/package/addons/sourcemod/bin/x64/sourcemod.2.tf2.so" \
    "$work/tfvr/addons/sourcemod/bin/x64/sourcemod.2.tf2.so"

if (( disable_autoupdate )); then
    sed -i 's/"DisableAutoUpdate"[[:space:]]*"no"/"DisableAutoUpdate"\t"yes"/' \
        "$work/tfvr/addons/sourcemod/configs/core.cfg"
fi

# Install any tracked minimal custom gamedata files (for upstream GCC / SDK-ahead deltas only)
shopt -s nullglob
custom_gd=("$repo"/gamedata/*.txt)
if (( ${#custom_gd[@]} > 0 )); then
    mkdir -p "$work/tfvr/addons/sourcemod/gamedata/custom"
    for f in "${custom_gd[@]}"; do
        cp -f "$f" "$work/tfvr/addons/sourcemod/gamedata/custom/"
        echo "== installed custom gamedata: custom/$(basename "$f")"
    done
fi
shopt -u nullglob

# Optional ABI parity verification when invoked locally with a TF2VR server_srv.so
if [[ -n "$server_so" && -n "$abi_checker" ]]; then
    echo "== verifying ABI parity against TF2VR server_srv.so"
    abi_args=()
    [[ -n "$abi_baseline" ]] && abi_args+=(--baseline "$abi_baseline")
    [[ -n "$abi_allow_file" ]] && abi_args+=(--allow-valve-added-file "$abi_allow_file")
    python3 "$abi_checker" "${abi_args[@]}" "$server_so" "$work/tfvr/addons/sourcemod/gamedata"
fi

mms_sha=$(sha256sum "$work/tfvr/addons/metamod/bin/linux64/server.so" | cut -d' ' -f1)
sm_sha=$(sha256sum "$work/tfvr/addons/sourcemod/bin/x64/sourcemod.2.tf2.so" | cut -d' ' -f1)
build_rev=$(git -C "$repo" rev-parse --short HEAD 2>/dev/null || echo "unknown")
tar_name="tf2vr-sourcemod-linux64-sm${SM_VER}-mms${MMS_VER}.tar.gz"

cat > "$work/tfvr/addons/sourcemod/TF2VR_BUILD_INFO.txt" <<EOF
TF2VR Metamod:Source + SourceMod (Linux x64)
Built: $(date -u +%Y-%m-%dT%H:%M:%SZ)
tf2vr-sourcemod commit: $build_rev

Upstream sources:
  Metamod:Source ${MMS_VER} (${MMS_COMMIT})
    $MMS_URL
  SourceMod ${SM_VER} (${SM_COMMIT})
    $SM_URL
  hl2sdk-tf2 (${HL2SDK_COMMIT})
  ambuild (${AMBUILD_COMMIT})

Patched binaries (only two files differ from stock AlliedModders tarballs):
  addons/metamod/bin/linux64/server.so          sha256=${mms_sha}
    patch: patches/metamod-loader-tfvr.patch
  addons/sourcemod/bin/x64/sourcemod.2.tf2.so   sha256=${sm_sha}
    patches: patches/sourcemod-core-tfvr.patch
             patches/hl2sdk-keyvalues-sdk2013.patch

Source & Licensing:
  Repository: https://github.com/DeliciousSalad/tf2vr-sourcemod
  Metamod:Source is licensed under the zlib/libpng license.
  SourceMod is licensed under the GNU General Public License v3 (see GPLv3.txt).
EOF

cat > "$work/tfvr/README_TF2VR_SOURCEMOD.txt" <<EOF
# Metamod:Source + SourceMod for TF2VR (Linux x64)

## Fresh Install
1. Install the TF2VR Linux dedicated server via SteamCMD and run ./install_base.sh.
2. Extract this archive into your server's tfvr/ directory:
     tar -xzf ${tar_name} -C /path/to/server/tfvr
3. Add your SteamID to tfvr/addons/sourcemod/configs/admins_simple.ini.
4. Start the server with ./run_tf2vr_server.sh and verify in console:
     meta game       -> Engine: Team Fortress 2 (Valve Orange Box)
     sm exts list    -> TF2 Tools, SDK Hooks, SDK Tools, BinTools loaded

## Upgrading an Existing Install (Preserves Configs & Plugins)
Extract without overwriting your configs/ or cfg/sourcemod/:
  tar -xzf ${tar_name} \\
      --exclude='addons/sourcemod/configs/*' \\
      --exclude='cfg/sourcemod/*' \\
      -C /path/to/server/tfvr

## Notes
- Linux x64 only (Windows x64 SourceMod is not supported).
- TF2VR preserves vanilla TF2 Linux x64 vtables, symbols, and struct layouts, so you do
  NOT need to reinstall SourceMod after regular TF2VR server updates, and standard 64-bit
  TF2 SourceMod plugins work directly.
- See addons/sourcemod/TF2VR_BUILD_INFO.txt for exact upstream commits, hashes, and
  GPLv3 source/patch references.
EOF

tarball="$work/$tar_name"
tar -czf "$tarball" -C "$work/tfvr" .
(cd "$work" && sha256sum "$tar_name" > "${tar_name}.sha256")

echo "== packaged release tarball: $tarball ($(du -h "$tarball" | cut -f1))"
cat "${tarball}.sha256"
