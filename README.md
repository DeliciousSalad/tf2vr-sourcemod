# Metamod:Source + SourceMod for TF2VR (Linux x64)

Builds and packages **Metamod:Source** and **SourceMod** for the **TF2VR Linux x64 dedicated server** (`srcds_linux64`, `-game tfvr`).

TF2VR preserves vanilla TF2 Linux x64 vtables, symbols, and struct prefixes in `server_srv.so`, so stock SourceMod `"tf"` gamedata and third-party 64-bit TF2 plugins work directly without per-build gamedata overrides or binary hash locks. Only **two** binaries differ from the upstream AlliedModders releases:

| Patched binary | Patches applied | Purpose |
|---|---|---|
| `addons/metamod/bin/linux64/server.so` | `patches/metamod-loader-tfvr.patch` | Detects `tfvr` as the TF2 backend instead of HL2:DM |
| `addons/sourcemod/bin/x64/sourcemod.2.tf2.so` | `patches/sourcemod-core-tfvr.patch`<br>`patches/hl2sdk-keyvalues-sdk2013.patch` | Reports game dir as `tf` for gamedata/extensions/plugins while keeping file paths in `tfvr/`, and aligns `KeyValues` to the SDK 2013 (`244310`) engine |

> **Platform scope:** Linux x64 dedicated servers only. Windows x64 SourceMod is not supported.

---

## Installing on a TF2VR Linux x64 Server

1. Install the TF2VR Linux dedicated server via SteamCMD and run `./install_base.sh` (`232250` + `244310`).
2. Download the latest `tf2vr-sourcemod-linux64-*.tar.gz` from [Releases](https://github.com/DeliciousSalad/tf2vr-sourcemod/releases) and extract it into your server's `tfvr/` directory:
   ```bash
   tar -xzf tf2vr-sourcemod-linux64-*.tar.gz -C /path/to/server/tfvr
   ```
3. Add your SteamID to `tfvr/addons/sourcemod/configs/admins_simple.ini`.
4. Start the server (`./run_tf2vr_server.sh`) and verify in the server console:
   ```text
   meta game       # -> Engine: Team Fortress 2 (Valve Orange Box)
   sm exts list    # -> TF2 Tools, SDK Hooks, SDK Tools, BinTools loaded (no <FAILED>)
   ```

### Upgrading an Existing Install

You do **not** need to reinstall SourceMod after regular TF2VR server updates. When upgrading to a newer Metamod:Source or SourceMod release here, preserve your configs and plugins:

```bash
tar -xzf tf2vr-sourcemod-linux64-*.tar.gz \
    --exclude='addons/sourcemod/configs/*' \
    --exclude='cfg/sourcemod/*' \
    -C /path/to/server/tfvr
```

---

## Building Locally

Requires Docker or Podman (pulls `registry.gitlab.steamos.cloud/steamrt/sniper/sdk:latest`), `git`, `curl`, `tar`, and `python3`:

```bash
# On WSL, set TFVR_SM_WORK_DIR to a native Linux ext4 path (e.g. /tmp/tfvr_sm_work) for speed.
./scripts/build.sh
```

Output tarball and checksum are written to `_build/tf2vr-sourcemod-linux64-sm<SM_VER>-mms<MMS_VER>.tar.gz{,.sha256}`.

Optional flags:
- `--in-container` — compile directly when already running inside `steamrt/sniper/sdk:latest` (used by GitHub Actions).
- `--disable-autoupdate` — set `"DisableAutoUpdate" "yes"` in `addons/sourcemod/configs/core.cfg`.
- `--server-so PATH --abi-checker PATH [--baseline PATH] [--allow-file PATH]` — verify the assembled gamedata against a local TF2VR `server_srv.so` using `TF2VR`'s `check_tfvr_abi_parity.py`.

## Smoke Testing

Against a staged TF2VR Linux x64 dedicated server:

```bash
./scripts/smoke_test.sh /path/to/staged_server _build/tf2vr-sourcemod-linux64-*.tar.gz
```

## Cutting a New Release

1. Update `MMS_VER`/`MMS_URL`/`MMS_COMMIT` and/or `SM_VER`/`SM_URL`/`SM_COMMIT` in `scripts/build.sh` (keep commits matched to the stock tarballs they replace).
2. Remove `gamedata/sm-tf2.games.txt` once upstream stock SM includes both the unsplit `CanPlayerBeTeleported` signature and Valve's `IsHolidayActive` slot update.
3. Commit to `main`, verify with `scripts/smoke_test.sh`, then tag and push:
   ```bash
   git tag sm1.12.0-git7260
   git push origin main --tags
   ```
   GitHub Actions builds the bundle inside `steamrt/sniper/sdk:latest` and publishes the release tarball and `.sha256` automatically.

## Licensing

- Build scripts and patches in this repository are licensed under **GPLv3** (see `LICENSE`).
- **SourceMod** is licensed under **GPLv3** (upstream source commits and exact patches are recorded in `TF2VR_BUILD_INFO.txt` inside every release archive).
- **Metamod:Source** is licensed under the **zlib/libpng** license.
