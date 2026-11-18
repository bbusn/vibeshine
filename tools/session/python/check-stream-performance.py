"""End-to-end stream checks in the disposable lab.

Asserted, because the lab can decide them: 90 FPS negotiation, short packets on
an idle desktop, no frame lost there with two parity packets per frame and then
with one, a busy stream that keeps flowing, and the host applying runtime
bitrate requests, adapting parity and relaxing its minimum.

Recorded only (see observe()): what the bitrate controller does on a busy fast
link and on a throttled one. The guest has no GPU and the emulator no real
decoder, so those phases measure the lab as much as the stream.

Run from the microphone-speech folder after vm_session_controller.ps1 reports
ready and the lab emulator has booted, with a client built with
-PfecValidation=0:  python check-stream-performance.py [h264|hevc]
"""
import hashlib
import json
import os
import re
import subprocess
import sys
import time

from android import ADB, PACKAGE, adb, await_state, command, state
from lab import ROOT, request

CODECS = {"h264": "neverh265", "hevc": "forceh265"}
codec = sys.argv[1] if len(sys.argv) > 1 else "h264"
CEILING_KBPS = 12000
FPS = 90
# The emulator decodes in software and cannot keep up with a busy 720p stream:
# its backlog then looks like congestion and asks for key frames on its own.
RESOLUTION = os.environ.get("STREAM_LAB_RESOLUTION", "640x360")
# Set to stop once the stream has started, to try a resolution or a build quickly.
START_ONLY = os.environ.get("STREAM_LAB_START_ONLY") == "1"
# Set to stop after the idle phase.
IDLE_ONLY = os.environ.get("STREAM_LAB_IDLE_ONLY") == "1"
# The guest has no GPU and captures a busy screen at a fraction of the stream's
# frame rate, so what it sends is a fraction of the encoder's bitrate. The link
# is throttled relative to what the busy stream was measured to send.
LINK_SHARE = 0.5
# Never under what the stream needs at the controller's lowest budget (1.2 Mbps
# for this ceiling): no bitrate fits a link narrower than that.
LINK_FLOOR_KBPS = 1500

repo = ROOT.parent / "vibeshine-microphone"
android_repo = ROOT.parent / "moonlight-microphone"
session = repo / "tools/session"


def guest(script):
    output = request("run", script=str(session / script))["output"]
    return output[0] if output else {}


def received():
    """Bytes and packets the emulator has received on its uplinks, from the kernel's counters."""
    total_bytes = total_packets = 0
    for line in adb("shell", "cat", "/proc/net/dev").splitlines():
        name, _, counters = line.partition(":")
        if name.strip() in ("eth0", "wlan0", "radio0"):
            fields = counters.split()
            total_bytes += int(fields[0])
            total_packets += int(fields[1])
    return total_bytes, total_packets


def traffic(seconds):
    """Received kbps and mean packet size over the next seconds."""
    bytes_before, packets_before = received()
    time.sleep(seconds)
    bytes_after, packets_after = received()
    packets = packets_after - packets_before
    return {"receivedKbps": round((bytes_after - bytes_before) * 8 / seconds / 1000),
            "meanPacketBytes": round((bytes_after - bytes_before) / packets) if packets else 0}


def client_log():
    """What the stream and its bitrate controller logged on the emulator."""
    wanted = re.compile(r"Adaptive bitrate|Unrecoverable frame|IDR frame request|queue overflow|Network dropped")
    return [line[:200] for line in adb("logcat", "-d", "-v", "time").splitlines() if wanted.search(line)]


def frames(seconds):
    before = state()
    time.sleep(seconds)
    after = state()
    return {
        "receivedPerSecond": round((after["videoFramesReceived"] - before["videoFramesReceived"]) / seconds, 1),
        "renderedPerSecond": round((after["videoFramesRendered"] - before["videoFramesRendered"]) / seconds, 1),
        "lost": after["videoFramesLost"] - before["videoFramesLost"],
    }


def emulator_link(speed):
    # Kilobits per second in both directions, or "full" to lift the limit.
    print(adb("emu", "network", "speed", speed).strip(), flush=True)


avd = adb("emu", "avd", "name").splitlines()[0].strip()
assert avd in ("ApolloMicrophone_API30", "MoonlightShortcuts_API35"), avd
ready = json.loads((ROOT.parent / "microphone-vm/session-control/ready.json").read_text("utf-8-sig"))
host = ready["host"]
proof = {"vm": ready["vm"], "avd": avd, "codec": codec, "fps": FPS, "ceilingKbps": CEILING_KBPS}

request("upload", source=str(ROOT / "menu-test-client.json"),
        destination=r"C:\ApolloMicrophoneTest\menu-test-client.json")
# The guest's previous server holds sunshine.exe open while the controller unpacks
# a build over it, so the build under test is uploaded beside it and put in place
# by the guest script once that server has stopped.
server = repo / "build/microphone-release/sunshine.exe"
server_hash = hashlib.sha256(server.read_bytes()).hexdigest().upper()
(ROOT / "stream-sunshine.sha256").write_text(server_hash, encoding="ascii")
request("upload", source=str(server), destination=r"C:\ApolloMicrophoneTest\stream-sunshine.exe")
request("upload", source=str(ROOT / "stream-sunshine.sha256"),
        destination=r"C:\ApolloMicrophoneTest\stream-sunshine.sha256")
proof["server"] = guest("prepare-stream-lab.ps1")
assert proof["server"]["serverSha256"] == server_hash, proof["server"]
proof["serverSha256"] = server_hash
request("download", source=r"C:\ApolloMicrophoneTest\menu-server-cert.der",
        destination=str(ROOT / "menu-server-cert.der"))

for relative in ["app/build/outputs/apk/nonRoot/debug/app-nonRoot-debug.apk",
                 "app/build/outputs/apk/androidTest/nonRoot/debug/app-nonRoot-debug-androidTest.apk"]:
    print(adb("install", "-r", "-t", str(android_repo / relative)).strip(), flush=True)
adb("shell", "wm", "dismiss-keyguard")
adb("shell", "am", "force-stop", PACKAGE)
adb("push", str(ROOT / "menu-server-cert.der"), "/data/local/tmp/menu-server-cert.der")
adb("shell", "run-as", PACKAGE, "cp", "/data/local/tmp/menu-server-cert.der", "files/session-test-cert.der")
emulator_link("full")

try:
    previous_run = state().get("testRun")
except (RuntimeError, json.JSONDecodeError):
    previous_run = None
log_path = ROOT / f"stream-performance-{codec}.log"
result_path = ROOT / f"stream-performance-{codec}.json"
failures = []


def expect(condition, message):
    print(("PASS: " if condition else "FAIL: ") + message, flush=True)
    if not condition:
        failures.append(message)


observations = []


def observe(condition, message):
    """A check this lab cannot decide: the guest encodes in software and rebuilds
    its encoder, with a key frame far over its buffer, on every bitrate change;
    the emulator cannot decode a busy stream in real time, which delays its own
    receive thread; and its link limit drops packets instead of queueing them.
    The outcome is recorded, not asserted."""
    print(("SEEN: " if condition else "NOTE: ") + message, flush=True)
    observations.append({"held": bool(condition), "what": message})


def session_alive():
    try:
        return bool(state().get("connected")) and "adaptiveBitrateKbps" in state()
    except (RuntimeError, json.JSONDecodeError):
        return False


def budget(fallback):
    """The controller's current budget, or the fallback once the session is gone."""
    try:
        return state().get("adaptiveBitrateKbps", fallback)
    except (RuntimeError, json.JSONDecodeError):
        return fallback


# AdaptiveBitrate's floor for this ceiling.
floor_kbps = min(CEILING_KBPS, max(1000, min(CEILING_KBPS // 10, 3000)))


adb("logcat", "-c")
with log_path.open("w", encoding="utf-8") as log:
    process = subprocess.Popen([ADB, "-s", "emulator-5554", "shell", "am", "instrument", "-w",
                                "-e", "suite", "microphone-session", "-e", "sessionHost", host,
                                "-e", "sessionFps", str(FPS), "-e", "sessionBitrateKbps", str(CEILING_KBPS),
                                "-e", "sessionVideoFormat", CODECS[codec], "-e", "sessionResolution", RESOLUTION,
                                PACKAGE + ".test/com.limelight.binding.video.DecoderInstrumentation"],
                               stdout=log, stderr=subprocess.STDOUT)
    try:
        started = await_state(lambda s: s.get("testRun") != previous_run and s.get("connected")
                              and s.get("videoFramesRendered", 0) > 20, 120)
        expect(started.get("fps") == FPS, f"client streams at {started.get('fps')} FPS")
        expect(started.get("adaptiveBitrate") is True, "adaptive bitrate is running")
        started_at = time.monotonic()
        if START_ONLY:
            raise SystemExit(0)
        time.sleep(12)  # past the controller's start-up window and the encoder settling on a still picture

        # An idle desktop. A frame that fits one packet is sent at its own length,
        # so the mean packet is far smaller than the negotiated packet size.
        proof["idle"] = frames(10)
        proof["idle"].update(traffic(10))
        expect(proof["idle"]["lost"] == 0, f"no frame lost while idle ({proof['idle']})")
        expect(0 < proof["idle"]["meanPacketBytes"] < 700,
               f"idle packets average {proof['idle']['meanPacketBytes']} bytes (padded ones are about 1400)")
        expect(state()["adaptiveBitrateKbps"] == CEILING_KBPS, "bitrate untouched on an idle healthy link")
        if IDLE_ONLY:
            raise SystemExit(0)

        # Twenty seconds without a reported loss, with parity at its floor, and the
        # host sends one parity packet per small frame instead of the client's two.
        time.sleep(max(0, 50 - (time.monotonic() - started_at)))
        proof["idleSingleParity"] = frames(8)
        expect(proof["idleSingleParity"]["lost"] == 0,
               f"no frame lost while idle with the relaxed parity minimum ({proof['idleSingleParity']})")

        # A busy screen on an unconstrained link.
        proof["motionFixture"] = guest("start-motion-fixture.ps1")
        time.sleep(6)
        proof["busy"] = frames(12)
        proof["busy"].update(traffic(8))
        proof["busy"]["adaptiveBitrateKbps"] = state()["adaptiveBitrateKbps"]
        busy = proof["busy"]
        expect(busy["receivedPerSecond"] > 5, f"busy stream delivers {busy['receivedPerSecond']} frames/s")
        observe(busy["adaptiveBitrateKbps"] >= CEILING_KBPS * 0.7,
                f"bitrate stays near its ceiling on a fast link ({busy['adaptiveBitrateKbps']} kbps, "
                f"{busy['receivedKbps']} kbps received, {busy['lost']} frames skipped)")

        # Throttle the emulator's link to a share of what the busy stream sends.
        link = max(LINK_FLOOR_KBPS, int(busy["receivedKbps"] * LINK_SHARE))
        observe(busy["receivedKbps"] > link * 1.3,
                f"busy stream ({busy['receivedKbps']} kbps) exceeds the {link} kbps the link will be cut to")
        before_throttle = busy["adaptiveBitrateKbps"]
        emulator_link(f"{link}:{link}")
        throttled_at = time.monotonic()
        lowest = before_throttle
        while time.monotonic() - throttled_at < 40 and lowest >= before_throttle and lowest > floor_kbps:
            time.sleep(1)
            lowest = min(lowest, budget(lowest))
        proof["throttled"] = {"linkKbps": link, "budgetBeforeKbps": before_throttle,
                              "secondsToReact": round(time.monotonic() - throttled_at, 1)}
        observe(lowest < before_throttle or lowest <= floor_kbps,
                f"budget cut from {before_throttle} to {lowest} kbps within "
                f"{proof['throttled']['secondsToReact']} s of the link narrowing to {link} kbps")
        time.sleep(15)  # let the controller find the rate the link carries
        if session_alive():
            settled = frames(12)
            settled.update(traffic(6))
            lowest = min(lowest, budget(lowest))
            proof["throttled"].update({"lowestBudgetKbps": lowest, "settled": settled})
            observe(settled["receivedPerSecond"] >= busy["receivedPerSecond"] * 0.5,
                    f"throttled stream still delivers {settled['receivedPerSecond']} frames/s "
                    f"({settled['receivedKbps']} kbps, {settled['lost']} skipped in 12 s)")
        observe(session_alive(), "session survived the throttled link")

        # Lift the limit: the budget climbs back.
        emulator_link("full")
        if session_alive():
            lifted_at = time.monotonic()
            recovered = budget(lowest)
            while time.monotonic() - lifted_at < 150 and recovered < CEILING_KBPS * 0.8 and session_alive():
                time.sleep(2)
                recovered = max(recovered, budget(recovered))
            proof["recovered"] = {"budgetKbps": recovered, "seconds": round(time.monotonic() - lifted_at, 1)}
            observe(recovered >= CEILING_KBPS * 0.8, f"budget returned to {recovered} kbps "
                    f"{proof['recovered']['seconds']} s after the limit was lifted")

        final = state()
        proof["final"] = {key: final.get(key) for key in ("videoFramesReceived", "videoFramesRendered", "videoFramesLost",
                                                          "videoWidth", "videoHeight", "fps", "adaptiveBitrateKbps")}
    finally:
        emulator_link("full")
        proof["clientLog"] = client_log()
        try:
            command("stop")
            process.wait(timeout=30)
        except (RuntimeError, subprocess.TimeoutExpired):
            adb("shell", "am", "force-stop", PACKAGE)
        log_lines = guest("read-stream-lab-log.ps1").get("lines", [])
        proof["hostLog"] = log_lines
        text = "\n".join(log_lines)
        # DXGI capture logs the rate it was asked for; with WGC the evidence is the
        # host noting that the emulator's 60 Hz panel disagrees with the stream rate.
        requested = re.search(r"Requested frame rate \[(\d+)|disagrees with maxFPS \((\d+)\)", text)
        host_fps = next((int(group) for group in requested.groups() if group), None) if requested else None
        expect(host_fps == FPS, f"host negotiated {host_fps} FPS")
        expect(re.search(r"[Rr]untime bitrate", text) is not None, "host applied runtime bitrate changes")
        expect("Adaptive video FEC" in text, "host adapted its FEC percentage")
        if not (START_ONLY or IDLE_ONLY):
            expect("at least 1 parity packet" in text, "host relaxed the parity minimum on the clean link")
        proof["observations"] = observations
        proof["keyFrameRequests"] = {"received": text.count("IDX_REQUEST_IDR_FRAME"),
                                     "held": text.count("Key frame request held")}
        proof["passed"] = not failures
        proof["failures"] = failures
        result_path.write_text(json.dumps(proof, indent=2), encoding="utf-8")

print(log_path.read_text("utf-8"), flush=True)
print(json.dumps({k: v for k, v in proof.items() if k not in ("hostLog", "clientLog")}, indent=2), flush=True)
assert proof.get("passed"), failures
