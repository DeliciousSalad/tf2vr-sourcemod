#!/bin/bash
# Automated live srcds_run_64 smoke test for TF2VR Metamod:Source + SourceMod.
#
#   scripts/smoke_test.sh STAGED_SERVER_ROOT [BUNDLE_DIR_OR_TARBALL]
#
# Compiles scripts/tfvr_sm_smoke.sp, launches srcds_run_64 in a PTY with 6 TF2 bots,
# exercises OnPlayerRunCmd, SDKHooks, SDKTools, TF2 Tools, and stock admin commands,
# asserts zero <FAILED> extensions/plugins and zero SourceMod error logs, and removes
# the temporary smoke plugin on exit.
set -euo pipefail

script_dir=$(cd "$(dirname -- "$0")" && pwd)
if [[ $# -lt 1 ]]; then
    echo "usage: $0 STAGED_SERVER_ROOT [BUNDLE_DIR_OR_TARBALL]" >&2
    exit 2
fi

server_root=$(realpath "$1")
bundle_arg="${2:-}"
smoke_sp="$script_dir/tfvr_sm_smoke.sp"
port="${TFVR_SMOKE_PORT:-27099}"

if [[ -n "$bundle_arg" ]]; then
    bundle_arg=$(realpath "$bundle_arg")
    rm -rf "$server_root/tfvr/addons" "$server_root/tfvr/cfg/sourcemod"
    if [[ -f "$bundle_arg" ]]; then
        tar -xzf "$bundle_arg" -C "$server_root/tfvr"
    elif [[ -d "$bundle_arg/addons" ]]; then
        cp -a "$bundle_arg/addons" "$server_root/tfvr/"
        [[ -d "$bundle_arg/cfg" ]] && cp -a "$bundle_arg/cfg" "$server_root/tfvr/"
    else
        echo "invalid bundle path: $bundle_arg" >&2
        exit 1
    fi
fi

sm_dir="$server_root/tfvr/addons/sourcemod"
[[ -d "$sm_dir" ]] || { echo "SourceMod not installed under $sm_dir" >&2; exit 1; }

spcomp="$sm_dir/scripting/spcomp64"
[[ -x "$spcomp" ]] || spcomp="$sm_dir/scripting/spcomp"
[[ -x "$spcomp" ]] || { echo "missing spcomp64/spcomp under $sm_dir/scripting" >&2; exit 1; }

smoke_smx="$sm_dir/plugins/tfvr_sm_smoke.smx"
cleanup() {
    rm -f "$smoke_smx"
}
trap cleanup EXIT

echo "== compiling tfvr_sm_smoke.sp"
"$spcomp" -i"$sm_dir/scripting/include" -o"$smoke_smx" "$smoke_sp"

rm -f "$sm_dir/logs"/errors_*.log
mkdir -p "$sm_dir/logs"

echo "== running live srcds_run_64 PTY smoke test (port $port)"
python3 - "$server_root" "$port" <<'PY'
import os, pty, re, select, signal, subprocess, sys, time

server_dir, port = sys.argv[1], sys.argv[2]
master_fd, slave_fd = pty.openpty()

cmd = [
    "./srcds_run_64",
    "-norestart",
    "-game", "tfvr",
    "-console",
    "-insecure",
    "-ip", "127.0.0.1",
    "-port", port,
    "+sv_lan", "1",
    "+sv_cheats", "1",
    "+tf_bot_join_after_player", "0",
    "+mp_disable_respawn_times", "1",
    "+map", "ctf_2fort",
]

proc = subprocess.Popen(
    cmd,
    cwd=server_dir,
    stdin=slave_fd,
    stdout=slave_fd,
    stderr=slave_fd,
    close_fds=True,
    start_new_session=True,
)
os.close(slave_fd)

def read_for(seconds, stop_on=None):
    buf = bytearray()
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        r, _, _ = select.select([master_fd], [], [], 0.2)
        if r:
            try:
                chunk = os.read(master_fd, 4096)
            except OSError:
                break
            if not chunk:
                break
            buf.extend(chunk)
            sys.stdout.buffer.write(chunk)
            sys.stdout.buffer.flush()
            if stop_on and stop_on in buf:
                break
        elif proc.poll() is not None:
            break
    return buf.decode("utf-8", "replace")

def send(line, wait=1.5):
    print(f"\n>>> SEND: {line}", flush=True)
    os.write(master_fd, (line + "\n").encode("utf-8"))
    return read_for(wait)

full_log = []
try:
    boot = read_for(60, stop_on=b"SV_ActivateServer")
    full_log.append(boot)
    if proc.poll() is not None:
        print(f"\n[FAIL] Server exited early during boot (code={proc.returncode})", file=sys.stderr)
        sys.exit(1)

    full_log.append(read_for(3.0))

    for c, w in [
        ("meta version", 1.0),
        ("meta game", 1.0),
        ("meta list", 1.0),
        ("sm version", 1.0),
        ("sm exts list", 1.2),
        ("sm plugins list", 1.2),
        ("tf_bot_add 6", 6.0),
        ("status", 1.5),
        ("sm_tfvr_smoke", 2.5),
        ("sm_burn @bots 1", 1.5),
        ("sm_freeze @bots 1", 1.5),
        ("sm_slay @bots", 2.0),
        ("sm_tfvr_smoke_stats", 1.5),
        ("quit", 5.0),
    ]:
        if proc.poll() is not None:
            print(f"\n[FAIL] Server crashed before command '{c}' (exit={proc.returncode})", file=sys.stderr)
            sys.exit(1)
        full_log.append(send(c, w))
    proc.wait(timeout=5)
finally:
    if proc.poll() is None:
        try:
            os.killpg(proc.pid, signal.SIGTERM)
            proc.wait(timeout=5)
        except Exception:
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except Exception:
                pass
    try:
        os.close(master_fd)
    except OSError:
        pass

text = "".join(full_log)
required = [
    "Engine: Team Fortress 2",
    "TF2 Tools",
    "SDK Hooks",
    "SDK Tools",
    "BinTools",
    "[TFVR_SMOKE] Plugin loaded successfully.",
    "[TFVR_SMOKE] Native suite tested 3 alive clients.",
    "[TFVR_SMOKE] STATS",
    "bad_runcmd=0",
]
missing = [r for r in required if r not in text]
if "<FAILED>" in text:
    missing.append("NO <FAILED> extensions/plugins")

m = re.search(
    r"\[TFVR_SMOKE\] STATS runcmd=(\d+) bad_runcmd=(\d+) changed=(\d+) postthink=(\d+) wepswitch=(\d+) takedmg=(\d+)",
    text,
)
if not m:
    missing.append("STATS line parsed")
else:
    runcmd, bad, changed, postthink, wepswitch, takedmg = map(int, m.groups())
    print(f"\nPARSED STATS: runcmd={runcmd} bad={bad} changed={changed} postthink={postthink} wepswitch={wepswitch} takedmg={takedmg}")
    if runcmd == 0:
        missing.append("runcmd > 0")
    if bad != 0:
        missing.append("bad_runcmd == 0")
    if changed == 0:
        missing.append("changed > 0")
    if postthink == 0:
        missing.append("postthink > 0")
    if wepswitch == 0:
        missing.append("wepswitch > 0")
    if takedmg == 0:
        missing.append("takedmg > 0")

if missing:
    print(f"\n[FAIL] Missing assertions: {missing}", file=sys.stderr)
    sys.exit(1)
print("PASS: All SourceMod PTY + bot + hook + CUserCmd assertions matched!")
PY

echo "== checking SourceMod error logs"
shopt -s nullglob
err_logs=("$sm_dir"/logs/errors_*.log)
if (( ${#err_logs[@]} > 0 )); then
    echo "FAIL: SourceMod generated error logs:" >&2
    for f in "${err_logs[@]}"; do
        echo "--- $f ---" >&2
        cat "$f" >&2
    done
    exit 1
fi
echo "PASS: Zero SourceMod error logs generated!"
