"""Which encoded size looks best at which bitrate, and what the quantiser says at that point.

For every clip and bitrate of the 'scale' suite: the score of each size after
stretching back to the source size, the best one, and the average quantiser of
the full-size encode. The scaler's thresholds come from this table: the 'high'
threshold is the full-size quantiser above which a smaller size scores better.
"""
import sys

import bench

SIZES = ["base", "s83", "s75", "s67", "s50"]
LABEL = {"base": "100", "s83": " 83", "s75": " 75", "s67": " 67", "s50": " 50"}


def main():
    metric = sys.argv[1] if len(sys.argv) > 1 else "vmaf_neg"
    suite = bench.load_suite("scale")
    bitrates = [500, 1000, 2000, 3500, 6000]
    print("metric %s; per size: score (average quantiser)" % metric)
    print("%-10s %5s  " % ("clip", "kbps") + "  ".join("%12s" % (LABEL[name] + " %") for name in SIZES) + "   best")
    wins = []
    for clip in bench.CLIP_FILES:
        for kbps in bitrates:
            row = {}
            for name in SIZES:
                record = bench.measure(clip, name, suite[name], kbps)
                if "error" not in record:
                    row[name] = record
            if "base" not in row:
                continue
            best = max(row, key=lambda name: row[name][metric])
            print("%-10s %5d  " % (clip, kbps) + "  ".join(
                "%6.1f (%4.1f)" % (row[name][metric], row[name]["qp"] or 0) if name in row else " " * 13 for name in SIZES) +
                "   %s%%  gain %+.1f" % (LABEL[best].strip(), row[best][metric] - row["base"][metric]))
            wins.append((row["base"]["qp"], best, row[best][metric] - row["base"][metric], clip, kbps))
    print("\nfull-size quantiser, sorted, with the size that scored best:")
    for qp, best, gain, clip, kbps in sorted(wins):
        print("  qp %4.1f  best %s%%  gain %+5.1f  (%s %d)" % (qp, LABEL[best].strip(), gain, clip, kbps))


if __name__ == "__main__":
    main()
