"""Which way of sending a frame's packets loses the fewest frames on a lossy link.

A frame is N data packets plus P parity packets and is lost when fewer than N
arrive. The link drops packets at random and, separately, goes silent for short
periods (everything sent meanwhile is lost). Compared:

  burst    every packet at once (what the host does on a link it believes fast)
  spread   every packet evenly over part of the frame interval
  trail    data at once, parity evenly over the rest of that part

for several parity rules, link models and frame sizes. Prints lost frames per
minute, the wire overhead, and how much later a frame is complete.

This is a model, not a measurement: the outage lengths are assumptions.
"""
import math
import random
import sys

FPS = 60
T = 1000.0 / FPS
GAP = 0.08  # ms between packets of a burst


def parity(n, rule):
    percent, minimum, boost = rule
    p = max(math.ceil(n * percent / 100), minimum)
    if boost > p:
        p = max(p, min(boost, math.ceil(n / 2)))
    return p


def offsets(n, p, pattern, window):
    total = n + p
    if pattern == "burst":
        return [k * GAP for k in range(total)]
    span = window * T
    if pattern == "spread":
        if total == 1:
            return [0.0]
        step = max(span / (total - 1), GAP) if total * GAP < span else GAP
        return [k * step for k in range(total)]
    if pattern == "trail":
        data = [k * GAP for k in range(n)]
        start = data[-1]
        step = max((span - start) / p, GAP) if p else 0
        return data + [start + (j + 1) * step for j in range(p)]
    raise ValueError(pattern)


def frame_sizes(mean, rng):
    # Mostly near the mean, now and then several times larger (a scene change).
    while True:
        n = max(1, int(round(rng.lognormvariate(math.log(mean), 0.45))))
        if rng.random() < 0.01:
            n *= 6
        yield min(n, 200)


def outages(rate_per_s, mean_ms, minutes, rng, fixed=False):
    out = []
    t = 0.0
    end = minutes * 60000.0
    while True:
        t += rng.expovariate(rate_per_s / 1000.0)
        if t >= end:
            return out
        d = mean_ms if fixed else rng.expovariate(1.0 / mean_ms)
        out.append((t, t + d))


def run(mean_packets, rule, pattern, window, random_loss, outage_rate, outage_ms, minutes=20, seed=7):
    rng = random.Random(seed)
    gaps = outages(outage_rate, outage_ms, minutes, rng) if outage_rate else []
    sizes = frame_sizes(mean_packets, random.Random(seed + 1))
    loss_rng = random.Random(seed + 2)
    index = 0
    lost = frames = sent = data = 0
    late = 0.0
    done = 0
    busy_until = 0.0
    for f in range(int(minutes * 60 * FPS)):
        t0 = max(f * T, busy_until)
        n = next(sizes)
        p = parity(n, rule)
        offs = offsets(n, p, pattern, window)
        busy_until = t0 + offs[-1] + GAP
        frames += 1
        sent += n + p
        data += n
        while index < len(gaps) and gaps[index][1] < t0:
            index += 1
        received = 0
        complete = None
        for off in offs:
            when = t0 + off
            dropped = loss_rng.random() < random_loss
            j = index
            while not dropped and j < len(gaps) and gaps[j][0] <= when:
                dropped = when <= gaps[j][1]
                j += 1
            if not dropped:
                received += 1
                if received == n:
                    complete = when - f * T
        if complete is None:
            lost += 1
        else:
            late += complete
            done += 1
    return lost / minutes, sent / data - 1, late / max(done, 1)


LINKS = [
    ("random 1 %", 0.01, 0, 0),
    ("random 3 %", 0.03, 0, 0),
    ("random 5 %", 0.05, 0, 0),
    ("outages 1 ms, 2/s", 0.0, 2, 1),
    ("outages 3 ms, 2/s", 0.0, 2, 3),
    ("outages 8 ms, 1/s", 0.0, 1, 8),
    ("outages 30 ms, 1/s", 0.0, 1, 30),
    ("1 % + outages 3 ms, 1/s", 0.01, 1, 3),
    ("2 % + outages 10 ms, 0.5/s", 0.02, 0.5, 10),
]
RULES = [
    ("10 %, min 1", (10, 1, 0)),
    ("10 %, min 2", (10, 2, 0)),
    ("20 %, min 2", (20, 2, 0)),
    ("20 %, min 2, boost 4", (20, 2, 4)),
    ("20 %, min 2, boost 6", (20, 2, 6)),
    ("35 %, min 2, boost 6", (35, 2, 6)),
    ("50 %, min 2, boost 6", (50, 2, 6)),
]
PATTERNS = [("burst", 0), ("spread", 0.5), ("spread", 0.9), ("trail", 0.5), ("trail", 0.9)]

if __name__ == "__main__":
    means = [int(a) for a in sys.argv[1:]] or [2, 5, 17]
    for mean in means:
        print("\n=== about %d data packets per frame at %d fps ===" % (mean, FPS))
        for name, loss, rate, ms in LINKS:
            print("\n%s" % name)
            print("  %-24s" % "parity" + "".join("%-22s" % ("%s %s" % (p, w or "")) for p, w in PATTERNS) + " overhead")
            for label, rule in RULES:
                cells = []
                overhead = 0
                for pattern, window in PATTERNS:
                    lost, overhead, late = run(mean, rule, pattern, window, loss, rate, ms)
                    cells.append("%6.1f/min +%4.1f ms  " % (lost, late))
                print("  %-24s" % label + "".join(cells) + " +%3.0f %%" % (overhead * 100))
