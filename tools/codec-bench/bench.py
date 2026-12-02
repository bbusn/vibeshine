"""Rate/quality bench for the host's encoder settings.

Encodes public test clips with ffmpeg's NVENC (the same Video Codec SDK knobs
the host sets through the native API) in the host's low-delay shape -- CBR,
one-frame VBV, no reordering, endless GOP -- and scores every decoded frame
against the source with VMAF, PSNR and SSIM. Results are cached per
(clip, settings, bitrate) so a suite can be extended without redoing the rest.

    python bench.py run <suite> [--clips a,b] [--bitrates 1000,2000] [--jobs 3]
    python bench.py report <suite> [--baseline name] [--metric vmaf]

A stream never starts over, so the opening key frame and the rate controller's
first frames are left out of both the bitrate and the scores (SKIP frames).
"""
import argparse
import concurrent.futures
import hashlib
import json
import math
import os
import re
import statistics
import subprocess
import sys

ROOT = os.path.dirname(os.path.abspath(__file__))
FFMPEG = os.path.join(ROOT, "tools", "ffmpeg-master-latest-win64-gpl", "bin", "ffmpeg.exe")
FFPROBE = os.path.join(ROOT, "tools", "ffmpeg-master-latest-win64-gpl", "bin", "ffprobe.exe")
CLIPS = os.path.join(ROOT, "clips")
WORK = os.path.join(ROOT, "work")
SKIP = 20

CLIP_FILES = {
    "witcher": "WITCHER3_1920x1080_60_8bit_420.y4m",
    "minecraft": "MINECRAFT_1080p_60_8bit.y4m",
    "dota": "DOTA2_1920x1080_60_8bit_420.y4m",
    "truck": "EuroTruckSimulator2_1920x1080p60_v2.y4m",
    "starcraft": "STARCRAFT_1080p60.y4m",
    "wikipedia": "Wikipedia_1920x1080p30.y4m",
    "mission": "MissionControlClip3_1920x1080_60_420.y4m",
    "debugging": "Debugging_1920x1080_30fps_8bit_420.y4m",
}

# What the host does today (src/nvenc/nvenc_base.cpp with the default settings).
HEVC_BASE = {
    "codec": "hevc_nvenc",
    "preset": "p1",
    "tune": "ull",
    "multipass": "qres",
    "extra": [],
}
H264_BASE = dict(HEVC_BASE, codec="h264_nvenc")


def variant(base=HEVC_BASE, **changes):
    result = dict(base)
    result["extra"] = list(base.get("extra", []))
    for key, value in changes.items():
        if key == "extra":
            result["extra"] += value
        else:
            result[key] = value
    return result


SUITES = {
    # One knob at a time against today's settings.
    "knobs": {
        "base": variant(),
        "p2": variant(preset="p2"),
        "p3": variant(preset="p3"),
        "p4": variant(preset="p4"),
        "p5": variant(preset="p5"),
        "p6": variant(preset="p6"),
        "p7": variant(preset="p7"),
        "mp-off": variant(multipass="disabled"),
        "mp-full": variant(multipass="fullres"),
        "saq": variant(extra=["-spatial-aq", "1"]),
        "taq": variant(extra=["-temporal-aq", "1"]),
        "saq-taq": variant(extra=["-spatial-aq", "1", "-temporal-aq", "1"]),
        "unidir-b": variant(extra=["-unidir_b", "1"]),
        "wp": variant(extra=["-weighted_pred", "1"]),
        "tune-ll": variant(tune="ll"),
        "main10": variant(extra=["-highbitdepth", "1"]),
        "refs2": variant(refs=2),
        "refs4": variant(refs=4),
        "ldkfs0": variant(ldkfs=0),
        "h264": variant(H264_BASE),
    },
}


def scaled(width, height, upscaler="bilinear", post="", **changes):
    return variant(scale=[width, height], upscaler=upscaler, post=post, neg=True, **changes)


# Encoding fewer pixels and letting the client stretch them back: which size
# wins at which bitrate, and what the way of stretching is worth.
SUITES["scale"] = {
    "base": variant(neg=True),
    "s83": scaled(1600, 900),
    "s75": scaled(1440, 810),
    "s67": scaled(1280, 720),
    "s50": scaled(960, 540),
    "s75-bicubic": scaled(1440, 810, "bicubic"),
    "s67-bicubic": scaled(1280, 720, "bicubic"),
    "s50-bicubic": scaled(960, 540, "bicubic"),
    "s67-lanczos": scaled(1280, 720, "lanczos"),
    "s50-lanczos": scaled(960, 540, "lanczos"),
    "s67-cas": scaled(1280, 720, "bilinear", "cas=strength=0.4"),
    "s50-cas": scaled(960, 540, "bilinear", "cas=strength=0.4"),
    "s67-lanczos-cas": scaled(1280, 720, "lanczos", "cas=strength=0.4"),
}

# Not spending bits past the point where the picture stops improving.
SUITES["cap"] = {
    "base": variant(),
    "qmin18": variant(extra=["-qmin", "18", "-qmax", "51"]),
    "qmin21": variant(extra=["-qmin", "21", "-qmax", "51"]),
    "qmin24": variant(extra=["-qmin", "24", "-qmax", "51"]),
    "qmin27": variant(extra=["-qmin", "27", "-qmax", "51"]),
    "qmin30": variant(extra=["-qmin", "30", "-qmax", "51"]),
}

# The same floor where ffmpeg hands it to NVENC: its CBR path ignores -qmin, its VBR
# path does not. VBR capped at the same rate with the same one-frame buffer is
# the closest ffmpeg gets to the host's CBR with a quantiser floor.
SUITES["capvbr"] = {"base": variant(rc="vbr")}
for _level in (21, 24, 27, 30, 33):
    SUITES["capvbr"]["qmin%d" % _level] = variant(rc="vbr", extra=["-qmin", str(_level), "-qmax", "51"])

# A rate controller allowed to borrow from the next frames.
SUITES["vbv"] = {
    "base": variant(),
    "vbv1.5": variant(vbv_frames=1.5),
    "vbv2": variant(vbv_frames=2),
    "vbv3": variant(vbv_frames=3),
    "vbv5": variant(vbv_frames=5),
}

# The knobs that helped, together.
SUITES["combo"] = {
    "base": variant(),
    "p4-refs1": variant(preset="p4", refs=1),
    "p3-refs2": variant(preset="p3", refs=2),
    "p4-refs4": variant(preset="p4", refs=4),
    "p5-refs4": variant(preset="p5", refs=4),
}


def run(command, **kwargs):
    return subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
                          creationflags=0x00004000, **kwargs)


CLIP_INFO = {}


def clip_info(path):
    if path not in CLIP_INFO:
        probe = run([FFPROBE, "-v", "error", "-select_streams", "v:0", "-show_entries",
                     "stream=width,height,r_frame_rate", "-of", "json", path])
        stream = json.loads(probe.stdout)["streams"][0]
        num, den = stream["r_frame_rate"].split("/")
        CLIP_INFO[path] = {"width": int(stream["width"]), "height": int(stream["height"]),
                           "fps": float(num) / float(den)}
    return CLIP_INFO[path]


def encode_arguments(settings, kbps, fps):
    codec = settings["codec"]
    bits = kbps * 1000
    arguments = ["-c:v", codec]
    if codec.endswith("_nvenc"):
        rate_mode = settings.get("rc", "cbr")
        arguments += ["-preset", settings["preset"], "-tune", settings["tune"], "-rc", rate_mode,
                      "-multipass", settings["multipass"], "-zerolatency", "1", "-bf", "0",
                      "-g", "100000", "-ldkfs", str(settings.get("ldkfs", 1)),
                      "-b:v", str(bits), "-maxrate", str(bits),
                      "-bufsize", str(int(bits * settings.get("vbv_frames", 1.0) / fps))]
        if "refs" in settings:
            arguments += ["-refs", str(settings["refs"])]
    arguments += settings.get("extra", [])
    return arguments


def measure(clip, name, settings, kbps):
    """Encode one point and score it. Returns the cached record when present."""
    source = os.path.join(CLIPS, CLIP_FILES[clip])
    key = hashlib.sha1(json.dumps([clip, settings, kbps, SKIP], sort_keys=True).encode()).hexdigest()[:16]
    record_path = os.path.join(WORK, "records", key + ".json")
    if os.path.exists(record_path):
        with open(record_path, encoding="utf-8") as handle:
            return json.load(handle)
    os.makedirs(os.path.join(WORK, "records"), exist_ok=True)
    scratch = os.path.join(WORK, "scratch")
    os.makedirs(scratch, exist_ok=True)
    info = clip_info(source)
    encoded = os.path.join(scratch, key + ".mkv")
    scale = settings.get("scale")
    command = [FFMPEG, "-hide_banner", "-y", "-loglevel", "error", "-i", source]
    if scale:
        command += ["-vf", "scale=%d:%d:flags=%s" % (scale[0], scale[1], settings.get("downscaler", "bicubic"))]
    command += encode_arguments(settings, kbps, info["fps"]) + ["-an", encoded]
    done = run(command)
    if done.returncode != 0:
        return {"clip": clip, "name": name, "kbps": kbps, "error": done.stderr.strip()[-400:]}

    packets = run([FFPROBE, "-v", "error", "-select_streams", "v:0", "-show_entries", "packet=size",
                   "-of", "csv=p=0", encoded])
    sizes = [int(line.split(",")[0]) for line in packets.stdout.split() if line.strip()]
    steady = sizes[SKIP:]
    actual_kbps = sum(steady) * 8 * info["fps"] / len(steady) / 1000

    quantisers = slice_quantisers(encoded)[SKIP:]

    log_name = key + ".vmaf.json"
    upscaler = settings.get("upscaler", "bicubic")
    post = settings.get("post", "")
    chain = "[0:v]setpts=PTS-STARTPTS,scale=%d:%d:flags=%s%s[d];[1:v]setpts=PTS-STARTPTS[r];" % (
        info["width"], info["height"], upscaler, ("," + post) if post else "")
    models = "version=vmaf_v0.6.1\\:name=vmaf"
    if settings.get("neg"):
        models += "|version=vmaf_v0.6.1neg\\:name=vmaf_neg"
    chain += ("[d][r]libvmaf=log_fmt=json:log_path=%s:n_threads=5:shortest=1:"
              "model='%s':feature='name=psnr'" % (log_name, models))
    scored = run([FFMPEG, "-hide_banner", "-loglevel", "error", "-i", encoded, "-i", source,
                  "-lavfi", chain, "-f", "null", "-"], cwd=scratch)
    if scored.returncode != 0:
        return {"clip": clip, "name": name, "kbps": kbps, "error": scored.stderr.strip()[-400:]}
    with open(os.path.join(scratch, log_name), encoding="utf-8") as handle:
        frames = json.load(handle)["frames"][SKIP:]

    def column(metric):
        return [frame["metrics"][metric] for frame in frames]

    def low(values):
        ordered = sorted(values)
        return ordered[max(0, int(len(ordered) * 0.05) - 1)]

    vmaf = column("vmaf")
    record = {
        "clip": clip, "name": name, "kbps": kbps, "actual_kbps": round(actual_kbps, 1),
        "frames": len(frames), "largest_frame_bytes": max(steady),
        "frame_budget_bytes": int(kbps * 1000 / 8 / info["fps"]),
        "vmaf": round(statistics.fmean(vmaf), 3), "vmaf_low": round(low(vmaf), 3),
        "vmaf_neg": round(statistics.fmean(column("vmaf_neg")), 3) if settings.get("neg") else None,
        "psnr": round(statistics.fmean(column("psnr_y")), 3),
        "qp": round(statistics.fmean(quantisers), 2) if quantisers else None,
    }
    with open(record_path, "w", encoding="utf-8") as handle:
        json.dump(record, handle)
    for leftover in (encoded, os.path.join(scratch, log_name)):
        try:
            os.remove(leftover)
        except OSError:
            pass
    return record


def slice_quantisers(encoded):
    """Quantiser of the first slice of each frame, as the rate controller set it."""
    trace = run([FFMPEG, "-hide_banner", "-i", encoded, "-c", "copy", "-bsf:v", "trace_headers", "-f", "null", "-"])
    initial, values, expect_first = 26, [], True
    for line in trace.stderr.splitlines():
        found = re.search(r"\b(init_qp_minus26|pic_init_qp_minus26|slice_qp_delta|first_slice_segment_in_pic_flag|first_mb_in_slice)\b.*=\s*(-?\d+)\s*$", line)
        if not found:
            continue
        field, value = found.group(1), int(found.group(2))
        if field in ("init_qp_minus26", "pic_init_qp_minus26"):
            initial = 26 + value
        elif field == "first_slice_segment_in_pic_flag":
            expect_first = value == 1
        elif field == "first_mb_in_slice":
            expect_first = value == 0
        elif expect_first:
            values.append(initial + value)
    return values


def bd_rate(reference, candidate, metric):
    """Average bitrate difference (%) of candidate against reference at equal
    quality, over the quality range both cover. Piecewise-linear in log rate."""
    def curve(points):
        ordered = sorted((p[metric], math.log(p["actual_kbps"])) for p in points)
        cleaned = []
        for quality, rate in ordered:
            if cleaned and quality <= cleaned[-1][0]:
                continue
            cleaned.append((quality, rate))
        return cleaned

    a, b = curve(reference), curve(candidate)
    if len(a) < 2 or len(b) < 2:
        return None
    lowest, highest = max(a[0][0], b[0][0]), min(a[-1][0], b[-1][0])
    if highest <= lowest:
        return None

    def area(points):
        total = 0.0
        steps = 200
        for step in range(steps):
            quality = lowest + (highest - lowest) * (step + 0.5) / steps
            for (q0, r0), (q1, r1) in zip(points, points[1:]):
                if q0 <= quality <= q1:
                    total += r0 + (r1 - r0) * (quality - q0) / (q1 - q0)
                    break
        return total / steps

    return (math.exp(area(b) - area(a)) - 1) * 100


def load_suite(name):
    if name in SUITES:
        return SUITES[name]
    path = os.path.join(ROOT, "suites", name + ".json")
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


def command_run(options):
    suite = load_suite(options.suite)
    names = options.only.split(",") if options.only else list(suite)
    clips = options.clips.split(",") if options.clips else list(CLIP_FILES)
    bitrates = [int(value) for value in options.bitrates.split(",")]
    jobs = [(clip, name, suite[name], kbps) for name in names for clip in clips for kbps in bitrates
            if os.path.exists(os.path.join(CLIPS, CLIP_FILES[clip]))]
    failures = 0
    with concurrent.futures.ThreadPoolExecutor(max_workers=options.jobs) as pool:
        for index, record in enumerate(pool.map(lambda job: measure(*job), jobs), 1):
            if "error" in record:
                failures += 1
                print("FAILED %s %s %d: %s" % (record["clip"], record["name"], record["kbps"], record["error"]), flush=True)
            elif options.verbose:
                print("%4d/%d %-10s %-12s %5d -> %7.1f kbps vmaf %.2f" % (
                    index, len(jobs), record["clip"], record["name"], record["kbps"], record["actual_kbps"], record["vmaf"]), flush=True)
    print("done: %d points, %d failed" % (len(jobs), failures))


def command_report(options):
    suite = load_suite(options.suite)
    names = options.only.split(",") if options.only else list(suite)
    clips = options.clips.split(",") if options.clips else list(CLIP_FILES)
    bitrates = [int(value) for value in options.bitrates.split(",")]
    table = {}
    for name in names:
        for clip in clips:
            if not os.path.exists(os.path.join(CLIPS, CLIP_FILES[clip])):
                continue
            points = [measure(clip, name, suite[name], kbps) for kbps in bitrates]
            table[(name, clip)] = [point for point in points if "error" not in point]
    present = [clip for clip in clips if any((name, clip) in table for name in names)]
    metrics = options.metric.split(",")
    for metric in metrics:
        print("\nBD-rate against '%s' on %s (negative = fewer bits for the same quality)" % (options.baseline, metric))
        print("%-14s" % "setting" + "".join("%11s" % clip[:10] for clip in present) + "%10s" % "mean")
        for name in names:
            if name == options.baseline:
                continue
            row, values = "%-14s" % name, []
            for clip in present:
                value = bd_rate(table.get((options.baseline, clip), []), table.get((name, clip), []), metric)
                row += "%11s" % ("n/a" if value is None else "%+.1f%%" % value)
                if value is not None:
                    values.append(value)
            row += "%10s" % ("n/a" if not values else "%+.1f%%" % statistics.fmean(values))
            print(row)
    if options.points:
        print("\nPoints (requested kbps: actual kbps / vmaf / low-5%% vmaf / psnr / largest frame as a multiple of the budget)")
        for name in names:
            for clip in present:
                for point in table.get((name, clip), []):
                    print("%-12s %-10s %5d: %7.1f  %6.2f  %6.2f  %6.2f  x%.1f" % (
                        name, clip, point["kbps"], point["actual_kbps"], point["vmaf"], point["vmaf_low"], point["psnr"],
                        point["largest_frame_bytes"] / max(1, point["frame_budget_bytes"])))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=["run", "report"])
    parser.add_argument("suite")
    parser.add_argument("--clips", default="")
    parser.add_argument("--only", default="")
    parser.add_argument("--bitrates", default="1000,2000,3500,6000")
    parser.add_argument("--jobs", type=int, default=3)
    parser.add_argument("--baseline", default="base")
    parser.add_argument("--metric", default="vmaf,psnr")
    parser.add_argument("--points", action="store_true")
    parser.add_argument("--verbose", action="store_true")
    options = parser.parse_args()
    if options.action == "run":
        command_run(options)
    else:
        command_report(options)


if __name__ == "__main__":
    sys.exit(main())
