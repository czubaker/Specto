#!/usr/bin/env python3 -I
"""Print markdown tables from run-series.sh results: python3 -I summarize.py <results-dir>."""
import json, os, re, sys

RUNS = [
    ("idle", "Idle, no video (30 s)"),
    ("vod-native-1", "VOD native #1 (1080p)"),
    ("vod-native-2", "VOD native #2 (1080p)"),
    ("vod-native-cap", "VOD native, capped to 720p"),
    ("vod-web-1", "VOD web #1 (720p)"),
    ("vod-web-2", "VOD web #2 (720p)"),
    ("vod-web-3", "VOD web #3 (720p)"),
    ("live-native", "Live native (fell back to web at 43 s)"),
    ("live-web", "Live web"),
    ("fallback-native", "No manifest → web player (never played: prototype bug)"),
    ("audio-native", "Song, bare AVPlayer (audio only)"),
    ("music-web", "Song, YouTube Music web view"),
]


def ms(trace, pattern):
    for line in trace:
        m = re.match(r"\+(\d+) ms " + pattern, line)
        if m:
            return int(m.group(1))
    return None


def find(trace, pattern):
    for line in trace:
        m = re.search(pattern, line)
        if m:
            return m
    return None


def main(folder):
    rows = []
    for label, title in RUNS:
        path = os.path.join(folder, label + ".json")
        if not os.path.exists(path):
            continue
        r = json.load(open(path))
        p = r.get("playing", {})
        trace = r.get("trace", [])
        # Playing, on comparable events: AVPlayer's time control status turning to playing, or the
        # page reporting playing with progress (the native path's service-side event fires while
        # AVPlayer still waits, so it isn't used). Layer-ready is reported apart.
        first = ms(trace, r"native timeControlStatus playing") or (
            None if ms(trace, r"first frame") else ms(trace, r"first content playing"))
        layer = ms(trace, r"first frame")
        seek = find(trace, r"seek landed and playing after (\d+) ms")
        page = find(trace, r"page seeked .* after (\d+) ms")
        res = find(trace, r"resolution (native|web) (\S+)(.*)")
        rows.append({
            "title": title,
            "fp": p.get("footprint_MB_mean"),
            "fpmax": p.get("footprint_MB_max"),
            "ins": p.get("instructions_G"),
            "secs": p.get("seconds"),
            "mw": p.get("avg_power_mW"),
            "cpu": p.get("cpu_pct_of_core"),
            "gpu": p.get("gpu_pct"),
            "first": first,
            "layer": layer,
            "seek": seek.group(1) if seek else (f"page {page.group(1)}, then stays paused" if page else None),
            "res": f"{res.group(2)}{res.group(3)}".strip() if res else "",
            "before": r.get("before_url_MB"),
            "after": r.get("after_stop_MB"),
            "procs": p.get("footprint_by_process_MB", {}),
        })

    def f(v, fmt="{}"):
        return "–" if v is None else fmt.format(v)

    print("| Run | Footprint mean (max), MB | Instructions, G / 60 s | Energy, mW | CPU, % of a core | GPU, % | Playing, ms | First frame (layer), ms | Seek, ms | Decoding |")
    print("|---|---|---|---|---|---|---|---|---|---|")
    for x in rows:
        per60 = None if not x["ins"] or not x["secs"] else round(x["ins"] * 60 / x["secs"], 1)
        print(f"| {x['title']} | {f(x['fp'])} ({f(x['fpmax'])}) | {f(per60)} | {f(x['mw'])} | {f(x['cpu'])} | {f(x['gpu'])} | {f(x['first'])} | {f(x['layer'])} | {f(x['seek'])} | {x['res']} |")
    print()
    print("| Run | Before the link, MB | After stop, MB | Biggest processes while playing, MB |")
    print("|---|---|---|---|")
    for x in rows:
        procs = ", ".join(f"{k.replace('com.apple.', '')} {v}" for k, v in sorted(x["procs"].items(), key=lambda kv: -kv[1])[:4])
        print(f"| {x['title']} | {f(x['before'])} | {f(x['after'])} | {procs} |")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "results")
