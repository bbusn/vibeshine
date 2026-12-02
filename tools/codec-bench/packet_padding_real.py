"""Bytes on the wire for real encoded frames, with zero-padded and with evenly sized packets.

Encodes the test clips with NVENC in the host's low-delay shape, takes the size of
every frame, and replays the host's packet arithmetic (src/video_packet_layout.h,
the parity rule of src/stream.cpp) for both layouts. The clips are 60 or 30
frames per second: what matters is the size of a frame, bitrate / frame rate, so
a 60 fps row at 2 Mbit/s is also a 90 fps stream at 3 Mbit/s.

    python packet_padding_real.py
"""
import math
import os

import bench

FRAME_HEADER = 8
PACKET_HEADER = 32
ENCRYPTION = 32
UDP_IP = 28
WIREGUARD = 60


def wire(frame, packet_size, min_parity, even, encrypted, tunnel):
    payload = packet_size - 16
    framed = FRAME_HEADER + frame
    data = math.ceil(framed / payload)
    parity = max(math.ceil(data * 10 / 100), min_parity)
    if even:
        payload = math.ceil(framed / data)
    elif data == 1 and not encrypted:
        payload = framed  # single-packet frames already travel unpadded when not encrypted
    return (data + parity) * (payload + PACKET_HEADER + (ENCRYPTION if encrypted else 0) + UDP_IP + (WIREGUARD if tunnel else 0))


def frame_sizes(clip, kbps):
    source = os.path.join(bench.CLIPS, bench.CLIP_FILES[clip])
    info = bench.clip_info(source)
    out = os.path.join(bench.WORK, "padding-%s-%d.mkv" % (clip, kbps))
    done = bench.run([bench.FFMPEG, "-hide_banner", "-y", "-loglevel", "error", "-i", source] +
                     bench.encode_arguments(bench.HEVC_BASE, kbps, info["fps"]) + ["-an", out])
    assert done.returncode == 0, done.stderr
    packets = bench.run([bench.FFPROBE, "-v", "error", "-select_streams", "v:0", "-show_entries", "packet=size",
                         "-of", "csv=p=0", out])
    os.remove(out)
    sizes = [int(line.split(",")[0]) for line in packets.stdout.split() if line.strip()]
    return sizes[bench.SKIP:], info["fps"]


def main():
    cases = [
        ("VPN, clear, 1024-byte packets, 1 parity packet", dict(packet_size=1024, min_parity=1, encrypted=False, tunnel=True)),
        ("VPN, clear, 1024-byte packets, 2 parity packets", dict(packet_size=1024, min_parity=2, encrypted=False, tunnel=True)),
        ("VPN, encrypted, 1024-byte packets, 1 parity packet", dict(packet_size=1024, min_parity=1, encrypted=True, tunnel=True)),
        ("LAN, clear, 1392-byte packets, 2 parity packets", dict(packet_size=1392, min_parity=2, encrypted=False, tunnel=False)),
    ]
    os.makedirs(bench.WORK, exist_ok=True)
    rows = []
    for clip in ("witcher", "starcraft", "truck", "wikipedia", "mission", "debugging"):
        for kbps in (1000, 2000, 4000, 8000):
            sizes, fps = frame_sizes(clip, kbps)
            rows.append((clip, kbps, fps, sizes))
    for title, options in cases:
        print("\n" + title)
        print("%-10s %5s %4s %9s %9s %9s %7s" % ("clip", "kbps", "fps", "video", "wire now", "even", "saved"))
        total_now = total_even = 0
        for clip, kbps, fps, sizes in rows:
            scale = 8 * fps / len(sizes) / 1000
            video = sum(sizes) * scale
            now = sum(wire(s, even=False, **options) for s in sizes) * scale
            even = sum(wire(s, even=True, **options) for s in sizes) * scale
            total_now += now
            total_even += even
            print("%-10s %5d %4.0f %9.0f %9.0f %9.0f %6.1f%%" % (clip, kbps, fps, video, now, even, 100 * (now - even) / now))
        print("%-21s %29s %6.1f%%" % ("all rows", "", 100 * (total_now - total_even) / total_now))


if __name__ == "__main__":
    main()
