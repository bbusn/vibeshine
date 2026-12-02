"""What zero padding costs on the wire, and what sizing a frame's packets evenly saves.

GameStream cuts each frame into packets of the negotiated size; the last one is
zero-filled and every parity packet is as long as a full data packet. This
replays the host's arithmetic (src/stream.cpp) on encoded frame sizes, for the
classic scheme and for evenly sized packets, and reports bytes on the wire.

    python packet_padding.py            a table over bitrates and frame rates
"""
import math
import random

FRAME_HEADER = 8          # video_short_frame_header_t
PACKET_HEADER = 32        # RTP (12) + reserved (4) + NV_VIDEO_PACKET (16)
ENCRYPTION = 32           # video_packet_enc_prefix_t when the stream is encrypted
UDP_IP = 28
WIREGUARD = 60            # outer IPv4 + UDP + WireGuard header and tag


def wire_bytes(frame, packet_size, fec_percent, min_parity, even, encrypted, tunnel):
    payload = packet_size - 16
    framed = FRAME_HEADER + frame
    data = math.ceil(framed / payload)
    parity = max(math.ceil(data * fec_percent / 100), min_parity)
    if even:
        payload = math.ceil(framed / data)
    elif data == 1 and not encrypted:
        payload = framed          # video_short_packets: single-packet frames already go out unpadded
    per_packet = payload + PACKET_HEADER + (ENCRYPTION if encrypted else 0) + UDP_IP + (WIREGUARD if tunnel else 0)
    return (data + parity) * per_packet, data + parity


def frame_sizes(kbps, fps, count, busy):
    """Busy content fills its one-frame budget; a desktop mixes full frames with small ones."""
    budget = kbps * 1000 / 8 / fps
    generator = random.Random(7)
    sizes = []
    for _ in range(count):
        if busy:
            sizes.append(int(budget * generator.uniform(0.75, 1.0)))
        else:
            sizes.append(int(budget * generator.uniform(0.75, 1.0)) if generator.random() < 0.25 else int(generator.uniform(60, 0.25 * budget)))
    return sizes


def table(encrypted, tunnel, packet_size, min_parity):
    print("\npackets of %d bytes, %s, %s, parity 10%% with at least %d per frame" % (
        packet_size, "encrypted" if encrypted else "clear", "through WireGuard" if tunnel else "direct", min_parity))
    print("%-22s %10s %10s %10s %8s" % ("stream", "video", "wire now", "wire even", "saved"))
    for fps in (60, 90, 120):
        for kbps in (1500, 3000, 6000, 12000):
            for busy in (True, False):
                sizes = frame_sizes(kbps, fps, 4000, busy)
                video = sum(sizes) * 8 * fps / len(sizes) / 1000
                now = sum(wire_bytes(s, packet_size, 10, min_parity, False, encrypted, tunnel)[0] for s in sizes) * 8 * fps / len(sizes) / 1000
                even = sum(wire_bytes(s, packet_size, 10, min_parity, True, encrypted, tunnel)[0] for s in sizes) * 8 * fps / len(sizes) / 1000
                print("%-22s %10.0f %10.0f %10.0f %7.1f%%" % (
                    "%d fps %5d kbps %s" % (fps, kbps, "game" if busy else "desk"), video, now, even, 100 * (now - even) / now))


if __name__ == "__main__":
    table(encrypted=True, tunnel=True, packet_size=1024, min_parity=1)
    table(encrypted=False, tunnel=False, packet_size=1392, min_parity=2)
