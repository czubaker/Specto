#!/usr/bin/env python3 -I
"""Measure one scripted Specto run: the app and every process it is responsible for.

Launches the app with `open -n --env ...`, waits for the trace's "first content playing", then
samples footprint, instructions, energy, CPU and GPU time over a steady window, reads TTFF and
seek latency from the trace, and the footprint after the script's stop.
"""
import argparse, ctypes, json, os, re, signal, subprocess, sys, time

libc = ctypes.CDLL("/usr/lib/libSystem.B.dylib")
proc = ctypes.CDLL("/usr/lib/libproc.dylib")

FIELDS = ["ri_user_time", "ri_system_time", "ri_pkg_idle_wkups", "ri_interrupt_wkups", "ri_pageins",
          "ri_wired_size", "ri_resident_size", "ri_phys_footprint", "ri_proc_start_abstime",
          "ri_proc_exit_abstime", "ri_child_user_time", "ri_child_system_time", "ri_child_pkg_idle_wkups",
          "ri_child_interrupt_wkups", "ri_child_pageins", "ri_child_elapsed_abstime", "ri_diskio_bytesread",
          "ri_diskio_byteswritten", "ri_cpu_time_qos_default", "ri_cpu_time_qos_maintenance",
          "ri_cpu_time_qos_background", "ri_cpu_time_qos_utility", "ri_cpu_time_qos_legacy",
          "ri_cpu_time_qos_user_initiated", "ri_cpu_time_qos_user_interactive", "ri_billed_system_time",
          "ri_serviced_system_time", "ri_logical_writes", "ri_lifetime_max_phys_footprint", "ri_instructions",
          "ri_cycles", "ri_billed_energy", "ri_serviced_energy", "ri_interval_max_phys_footprint",
          "ri_runnable_time", "ri_flags", "ri_user_ptime", "ri_system_ptime", "ri_pinstructions",
          "ri_pcycles", "ri_energy_nj", "ri_penergy_nj", "ri_secure_time_in_system",
          "ri_secure_ptime_in_system", "ri_neural_footprint", "ri_lifetime_max_neural_footprint",
          "ri_interval_max_neural_footprint", "ri_conclave_footprint", "ri_page_wait_time_mach",
          "ri_page_cache_hits"]


class RUsageV6(ctypes.Structure):
    _fields_ = [("ri_uuid", ctypes.c_uint8 * 16)] + [(f, ctypes.c_uint64) for f in FIELDS] + [("ri_reserved", ctypes.c_uint64 * 6)]


proc.proc_pid_rusage.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.POINTER(RUsageV6)]
libc.responsibility_get_pid_responsible_for_pid.argtypes = [ctypes.c_int]
libc.responsibility_get_pid_responsible_for_pid.restype = ctypes.c_int
proc.proc_name.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_uint32]

TICK_NS = 125 / 3  # mach ticks on Apple silicon


def rusage(pid):
    info = RUsageV6()
    if proc.proc_pid_rusage(pid, 6, ctypes.byref(info)) != 0:
        return None
    return {f: getattr(info, f) for f in ("ri_phys_footprint", "ri_instructions", "ri_energy_nj", "ri_user_time", "ri_system_time")}


def name_of(pid):
    buffer = ctypes.create_string_buffer(256)
    proc.proc_name(pid, buffer, 256)
    return buffer.value.decode(errors="replace")


def process_set(app_pid):
    out = subprocess.run(["ps", "-axo", "pid=,ppid="], capture_output=True, text=True).stdout.split("\n")
    parents = {}
    for line in out:
        parts = line.split()
        if len(parts) == 2:
            parents[int(parts[0])] = int(parts[1])
    members = {app_pid}
    for pid in parents:
        if pid != app_pid and libc.responsibility_get_pid_responsible_for_pid(pid) == app_pid:
            members.add(pid)
    changed = True
    while changed:
        changed = False
        for pid, parent in parents.items():
            if parent in members and pid not in members:
                members.add(pid)
                changed = True
    return members


def gpu_ns(pids):
    text = subprocess.run(["ioreg", "-r", "-l", "-w0", "-c", "AGXDeviceUserClient"], capture_output=True, text=True).stdout
    total = 0
    for block in text.split("+-o AGXDeviceUserClient")[1:]:
        creator = re.search(r'"IOUserClientCreator" = "pid (\d+)', block)
        if not creator or int(creator.group(1)) not in pids:
            continue
        total += sum(int(v) for v in re.findall(r'"accumulatedGPUTime"=(\d+)', block))
    return total


def snapshot(app_pid):
    pids = process_set(app_pid)
    rows = {}
    for pid in pids:
        r = rusage(pid)
        if r:
            r["name"] = name_of(pid)
            rows[pid] = r
    return {"t": time.time(), "rows": rows, "gpu": gpu_ns(set(rows))}


def footprint_mb(snap):
    return sum(r["ri_phys_footprint"] for r in snap["rows"].values()) / 1048576


def by_name_mb(snap):
    groups = {}
    for r in snap["rows"].values():
        key = r["name"]
        groups[key] = groups.get(key, 0) + r["ri_phys_footprint"] / 1048576
    return {k: round(v, 1) for k, v in sorted(groups.items(), key=lambda kv: -kv[1])}


def delta(a, b):
    """Counters over [a, b] for processes alive at both ends, plus whole counters of ones born in between."""
    out = {"instructions": 0, "energy_nj": 0, "cpu_ns": 0}
    for pid, rb in b["rows"].items():
        ra = a["rows"].get(pid, {"ri_instructions": 0, "ri_energy_nj": 0, "ri_user_time": 0, "ri_system_time": 0})
        out["instructions"] += rb["ri_instructions"] - ra["ri_instructions"]
        out["energy_nj"] += rb["ri_energy_nj"] - ra["ri_energy_nj"]
        out["cpu_ns"] += (rb["ri_user_time"] + rb["ri_system_time"] - ra["ri_user_time"] - ra["ri_system_time"]) * TICK_NS
    out["gpu_ns"] = b["gpu"] - a["gpu"]
    seconds = b["t"] - a["t"]
    out["seconds"] = round(seconds, 1)
    out["instructions_G"] = round(out["instructions"] / 1e9, 2)
    out["avg_power_mW"] = round(out["energy_nj"] / seconds / 1e6, 1)
    out["cpu_pct_of_core"] = round(out["cpu_ns"] / seconds / 1e7, 2)
    out["gpu_pct"] = round(out["gpu_ns"] / seconds / 1e7, 2)
    return out


def read_trace(path):
    try:
        return open(path).read().splitlines()
    except OSError:
        return []


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--label", required=True)
    parser.add_argument("--app", required=True)
    parser.add_argument("--container", required=True)
    parser.add_argument("--env", action="append", default=[])
    parser.add_argument("--settle", type=float, default=5)
    parser.add_argument("--window", type=float, default=60)
    parser.add_argument("--stop-at", type=float, default=100, help="the script's stop, seconds after first frame")
    parser.add_argument("--after-stop", type=float, default=15)
    parser.add_argument("--out", required=True)
    parser.add_argument("--fixed-first", type=float, default=None, help="treat this many seconds after launch as the first frame")
    args = parser.parse_args()

    trace_path = os.path.join(args.container, "Data/tmp/specto-proto-trace.txt")
    if os.path.exists(trace_path):
        os.remove(trace_path)
    command = ["open", "-n", "-a", args.app]
    for item in args.env:
        command += ["--env", item]
    launched = time.time()
    subprocess.run(command, check=True)

    app_pid = None
    deadline = time.time() + 30
    while time.time() < deadline and app_pid is None:
        for line in read_trace(trace_path):
            m = re.search(r"launch pid=(\d+)", line)
            if m:
                app_pid = int(m.group(1))
        time.sleep(0.2)
    if app_pid is None:
        print("no launch line in the trace", file=sys.stderr)
        sys.exit(1)

    time.sleep(max(0, launched + 3.5 - time.time()))
    before_url = snapshot(app_pid)

    first = launched + args.fixed_first if args.fixed_first is not None else None
    deadline = time.time() + 90
    while time.time() < deadline and first is None:
        for line in read_trace(trace_path):
            if "first content playing" in line:
                first = int(line.split()[0]) / 1000
        time.sleep(0.1)
    result = {"label": args.label, "env": [e for e in args.env if not e.startswith("SPECTO_PROTO_URL")], "before_url_MB": round(footprint_mb(before_url), 1)}
    if first is None:
        result["error"] = "never reached first content playing"
    else:
        time.sleep(max(0, first + args.settle - time.time()))
        start = snapshot(app_pid)
        footprints = [footprint_mb(start)]
        while time.time() < first + args.settle + args.window:
            time.sleep(2)
            footprints.append(footprint_mb(snapshot(app_pid)))
        end = snapshot(app_pid)
        footprints.append(footprint_mb(end))
        result["playing"] = delta(start, end)
        result["playing"]["footprint_MB_mean"] = round(sum(footprints) / len(footprints), 1)
        result["playing"]["footprint_MB_max"] = round(max(footprints), 1)
        result["playing"]["footprint_by_process_MB"] = by_name_mb(end)
        time.sleep(max(0, first + args.stop_at + args.after_stop - time.time()))
        after = snapshot(app_pid)
        result["after_stop_MB"] = round(footprint_mb(after), 1)
        result["after_stop_by_process_MB"] = by_name_mb(after)
    result["trace"] = [line.split(" ", 1)[1] for line in read_trace(trace_path)]
    try:
        os.kill(app_pid, signal.SIGTERM)
    except ProcessLookupError:
        pass
    time.sleep(3)
    with open(args.out, "w") as f:
        json.dump(result, f, indent=1)
    print(json.dumps({k: v for k, v in result.items() if k != "trace"}, indent=1))
    print("\n".join(result["trace"]))


if __name__ == "__main__":
    main()
