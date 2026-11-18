"""End-to-end checks of the data-saving options in the disposable lab.

Each phase is a session of its own, with the lab server restarted on the
settings the phase needs:

  packets     the same busy stream with zero-padded packets and with evenly
              sized ones: bytes on the wire per frame, and nothing lost
  recovery    evenly sized packets with a client that drops one packet of every
              block and checks what parity rebuilds (a debug build without
              -PfecValidation=0; skipped with the measurement build)
  cap         a busy stream with and without the quality cap: data used
  resolution  a starved busy stream shrinks its encoded size, the client follows,
              and a still screen gets its full size back
  microphone  the microphone compressed and uncompressed: uplink used
  protection  a busy stream on the laboratory link, which loses packets by
              itself, with loss protection off and on: the protection engages,
              and the stream and the server hold

Asserted where the lab can decide (the mechanism works, nothing is lost, the
direction and rough size of the saving); picture quality is not judged here, the
guest encodes in software and the emulator's decoder is not a tablet's.

Run from the microphone-speech folder once vm_session_controller.ps1 reports
ready and the lab emulator has booted:
    python check-stream-efficiency.py [phase ...]
"""
import hashlib
import json
import re
import subprocess
import sys
import time

from android import ADB, PACKAGE, adb, await_state, command, state
from lab import ROOT, request

FPS = 90
repo = ROOT.parent / "vibeshine-microphone"
android_repo = ROOT.parent / "moonlight-microphone"
session_scripts = repo / "tools/session"
wanted = sys.argv[1:] or ["packets", "cap", "resolution", "microphone"]

failures = []
proof = {"phases": {}}


def expect(condition, message):
    print(("PASS: " if condition else "FAIL: ") + message, flush=True)
    if not condition:
        failures.append(message)


def note(message):
    print("NOTE: " + message, flush=True)


def guest(script):
    output = request("run", script=str(session_scripts / script))["output"]
    return output[0] if output else {}


def counters():
    """Bytes and packets the emulator has received and sent, from the kernel's counters."""
    totals = [0, 0, 0, 0]
    for line in adb("shell", "cat", "/proc/net/dev").splitlines():
        name, _, values = line.partition(":")
        if name.strip() in ("eth0", "wlan0", "radio0"):
            fields = values.split()
            for index, column in enumerate((0, 1, 8, 9)):
                totals[index] += int(fields[column])
    return totals


def measure(seconds):
    """Traffic and frames over the next seconds."""
    before, state_before = counters(), state()
    time.sleep(seconds)
    after, state_after = counters(), state()
    received = state_after["videoFramesReceived"] - state_before["videoFramesReceived"]
    video = state_after.get("videoBytesReceived", 0) - state_before.get("videoBytesReceived", 0)
    packets = after[1] - before[1]
    return {
        # Everything the emulator received for each byte of video it could decode:
        # packet headers, padding and parity are the difference. Independent of
        # what was on screen, which no two sessions reproduce.
        "wirePerVideoByte": round((after[0] - before[0]) / video, 3) if video else 0,
        "videoKbps": round(video * 8 / seconds / 1000),
        "receivedKbps": round((after[0] - before[0]) * 8 / seconds / 1000),
        "sentKbps": round((after[2] - before[2]) * 8 / seconds / 1000),
        "meanPacketBytes": round((after[0] - before[0]) / packets) if packets else 0,
        "framesPerSecond": round(received / seconds, 1),
        "bytesPerFrame": round((after[0] - before[0]) / received) if received else 0,
        "rendered": state_after["videoFramesRendered"] - state_before["videoFramesRendered"],
        "lost": state_after["videoFramesLost"] - state_before["videoFramesLost"],
    }


def host_log():
    return "\n".join(guest("read-stream-lab-log.ps1").get("lines", []))


class Session:
    """One stream: the lab server restarted on `settings`, the client started with `arguments`."""

    def __init__(self, settings=None, microphone=False, **arguments):
        self.settings = settings or {}
        self.microphone = microphone
        self.arguments = {"sessionFps": str(FPS), "sessionBitrateKbps": "3000", "sessionVideoFormat": "neverh265",
                          "sessionResolution": "640x360", "sessionAdaptiveBitrate": "false"}
        self.arguments.update(arguments)

    def __enter__(self):
        options = ROOT / "stream-lab-options.json"
        options.write_text(json.dumps({"settings": self.settings}), encoding="ascii")
        request("upload", source=str(options), destination=r"C:\ApolloMicrophoneTest\stream-lab-options.json")
        prepared = guest("prepare-stream-lab.ps1")
        assert prepared["serverSha256"] == proof["serverSha256"], prepared
        adb("shell", "am", "force-stop", PACKAGE)
        try:
            previous = state().get("testRun")
        except (RuntimeError, json.JSONDecodeError):
            previous = None
        adb("logcat", "-c")
        self.log = (ROOT / "stream-efficiency.log").open("a", encoding="utf-8")
        launch = [ADB, "-s", "emulator-5554", "shell", "am", "instrument", "-w", "-e", "suite", "microphone-session",
                  "-e", "sessionHost", host]
        for name, value in self.arguments.items():
            launch += ["-e", name, value]
        launch.append(PACKAGE + ".test/com.limelight.binding.video.DecoderInstrumentation")
        self.process = subprocess.Popen(launch, stdout=self.log, stderr=subprocess.STDOUT)
        self.started = await_state(lambda s: s.get("testRun") != previous and s.get("connected")
                                   and s.get("videoFramesRendered", 0) > 20, 150)
        if not self.microphone:
            # Its packets and their acknowledgements would be counted with the video's.
            command("off")
            await_state(lambda s: not s.get("microphoneEnabled"), 20)
        return self

    def __exit__(self, kind, value, trace):
        try:
            guest("stop-motion-fixture.ps1")
        except Exception:  # the fixture is a convenience; the session result is what matters
            pass
        try:
            command("stop")
            self.process.wait(timeout=30)
        except (RuntimeError, subprocess.TimeoutExpired):
            adb("shell", "am", "force-stop", PACKAGE)
        self.log.close()
        return False


def busy(seconds=10):
    guest("start-motion-fixture.ps1")
    time.sleep(6)
    return measure(seconds)


def crashed():
    return [line[:160] for line in adb("logcat", "-d", "-v", "time").splitlines()
            if re.search(r"FATAL EXCEPTION|Fatal signal|LC_ASSERT|Assertion failed|SIGABRT", line)]


# --- deployment -------------------------------------------------------------------------------
avd = adb("emu", "avd", "name").splitlines()[0].strip()
assert avd in ("ApolloMicrophone_API30", "MoonlightShortcuts_API35"), avd
ready = json.loads((ROOT.parent / "microphone-vm/session-control/ready.json").read_text("utf-8-sig"))
host = ready["host"]
request("upload", source=str(ROOT / "menu-test-client.json"), destination=r"C:\ApolloMicrophoneTest\menu-test-client.json")
server = repo / "build/microphone-release/sunshine.exe"
proof["serverSha256"] = hashlib.sha256(server.read_bytes()).hexdigest().upper()
(ROOT / "stream-sunshine.sha256").write_text(proof["serverSha256"], encoding="ascii")
request("upload", source=str(server), destination=r"C:\ApolloMicrophoneTest\stream-sunshine.exe")
request("upload", source=str(ROOT / "stream-sunshine.sha256"), destination=r"C:\ApolloMicrophoneTest\stream-sunshine.sha256")
guest("prepare-stream-lab.ps1")
request("download", source=r"C:\ApolloMicrophoneTest\menu-server-cert.der", destination=str(ROOT / "menu-server-cert.der"))
for relative in ["app/build/outputs/apk/nonRoot/debug/app-nonRoot-debug.apk",
                 "app/build/outputs/apk/androidTest/nonRoot/debug/app-nonRoot-debug-androidTest.apk"]:
    print(adb("install", "-r", "-t", str(android_repo / relative)).strip(), flush=True)
adb("shell", "wm", "dismiss-keyguard")
adb("shell", "am", "force-stop", PACKAGE)
adb("push", str(ROOT / "menu-server-cert.der"), "/data/local/tmp/menu-server-cert.der")
adb("shell", "run-as", PACKAGE, "cp", "/data/local/tmp/menu-server-cert.der", "files/session-test-cert.der")
(ROOT / "stream-efficiency.log").write_text("", encoding="utf-8")

try:
    # --- evenly sized packets -----------------------------------------------------------------
    if "packets" in wanted:
        result = {}
        for name, setting in (("padded", "disabled"), ("even", "enabled")):
            # At 8 Mbit/s a busy frame is several packets, which is where the layouts differ;
            # a frame that fits one packet already travels unpadded on an unencrypted link.
            with Session({"video_equal_packets": setting}, sessionFps="30", sessionBitrateKbps="1200"):
                # Past the first quiet period, so that both sessions are measured with
                # the same parity minimum.
                time.sleep(28)
                idle = measure(8)
                moving = busy(20)
                result[name] = {"idle": idle, "busy": moving}
                expect(idle["rendered"] > 30, f"{name} packets: the still screen is shown ({idle})")
                expect(moving["framesPerSecond"] > 5 and moving["rendered"] > 30,
                       f"{name} packets: the busy stream flows ({moving})")
                expect(not crashed(), f"{name} packets: the client did not fail")
        padded, even = result["padded"]["busy"], result["even"]["busy"]
        expect(0 < even["meanPacketBytes"] < padded["meanPacketBytes"] * 0.95,
               f"the packets of multi-packet frames are no longer full size ({even['meanPacketBytes']} bytes on average "
               f"against {padded['meanPacketBytes']})")
        if padded["wirePerVideoByte"] and even["wirePerVideoByte"]:
            # Recorded, not asserted: at this bitrate the emulator skips frames whose bytes
            # still crossed the wire, and the two sessions do not show the same pictures.
            saved = 100 * (padded["wirePerVideoByte"] - even["wirePerVideoByte"]) / padded["wirePerVideoByte"]
            result["savedPercent"] = round(saved, 1)
            note(f"{saved:.1f} % fewer bytes on the wire for the same video in this run "
                 f"({even['wirePerVideoByte']} wire bytes per video byte against {padded['wirePerVideoByte']})")
        proof["phases"]["packets"] = result

    # --- recovery of evenly sized packets -------------------------------------------------------
    if "recovery" in wanted:
        with Session({"video_equal_packets": "enabled"}, sessionBitrateKbps="3000"):
            time.sleep(8)
            idle = measure(6)
            moving = busy(15)
            failed = crashed()
            validated = [line for line in adb("logcat", "-d").splitlines() if "Recovery error" in line]
            proof["phases"]["recovery"] = {"idle": idle, "busy": moving, "failures": failed, "recoveryErrors": validated[:5]}
            expect(moving["rendered"] > 30, f"with one packet of every block rebuilt from parity, the stream flows ({moving})")
            expect(not failed and not validated, "every rebuilt packet matched the one that was dropped")

    # --- loss protection ------------------------------------------------------------------------
    if "protection" in wanted or "protection-reversed" in wanted:
        # The emulator's own link loses packets under a busy stream; narrowing it
        # further with "adb emu network speed" cuts the control connection too.
        result = {}
        # The emulator's decoder tires from one session to the next: the second of the
        # two is at a disadvantage, so the order can be turned round to tell the two apart.
        order = (("unprotected", "disabled"), ("protected", "enabled"))
        for name, value in (order[::-1] if "protection-reversed" in wanted else order):
            with Session({"video_loss_protection": value}, sessionFps="30", sessionBitrateKbps="3000"):
                time.sleep(8)
                first = busy(40)
                second = measure(45)  # the once-a-minute summary falls in here
                log = host_log()
                failed = crashed()
                result[name] = {
                    "firstMinute": first, "afterwards": second, "failures": failed,
                    "protection": [line[27:160] for line in log.splitlines() if "Video loss protection" in line][:6],
                    "summaries": [line[27:260] for line in log.splitlines() if "Video loss in the last minute" in line][-2:],
                    "running": guest("read-stream-lab-log.ps1").get("running"),
                    "connected": bool(state().get("connected")),
                }
                expect(result[name]["running"] == 1 and not failed and result[name]["connected"],
                       f"{name}: the server and the client hold a busy session of a minute and a half")
                expect(second["rendered"] > 30, f"{name}: the stream still flows at the end ({second})")
        free, kept = result["unprotected"], result["protected"]
        expect(not free["protection"], "with the option off nothing is added to the parity")
        lossy = free["firstMinute"]["lost"] + free["afterwards"]["lost"] + kept["firstMinute"]["lost"] + kept["afterwards"]["lost"] > 0
        if lossy:
            expect(any("the link lost a packet" in line for line in kept["protection"]),
                   f"with it on, a lost packet marks the link as losing packets ({kept['protection'][:2]})")
            expect(bool(kept["summaries"]), f"and the minute's losses are summarised in the log ({kept['summaries'][-1:]})")
        else:
            note("the laboratory link lost nothing in this run: the protection had nothing to do")
        note(f"frames the client lost, first 40 s then next 45 s: without {free['firstMinute']['lost']} then {free['afterwards']['lost']} "
             f"of {free['firstMinute']['rendered']} and {free['afterwards']['rendered']} shown; "
             f"with {kept['firstMinute']['lost']} then {kept['afterwards']['lost']} "
             f"of {kept['firstMinute']['rendered']} and {kept['afterwards']['rendered']} shown")
        proof["phases"]["protection"] = result

    # --- quality cap ----------------------------------------------------------------------------
    if "cap" in wanted:
        result = {}
        for name, level in (("uncapped", "0"), ("capped", "3")):
            # 30 frames per second and 12 Mbit/s: far more than the moving rectangles
            # need, which is the situation a cap is for.
            with Session({}, sessionFps="30", sessionBitrateKbps="12000", sessionQualityCap=level):
                time.sleep(8)
                result[name] = busy(12)
                expect(result[name]["rendered"] > 30, f"{name}: the busy stream flows ({result[name]})")
            result[name]["floor"] = re.findall(r"Quality cap: quantiser floor (\d+)", host_log())
        free, capped = result["uncapped"], result["capped"]
        expect(not free["floor"] and capped["floor"] == ["26"],
               f"the client's request reaches the encoder as a quantiser floor ({free['floor']}, {capped['floor']})")
        if free["videoKbps"] and capped["videoKbps"]:
            saved = 100 * (free["videoKbps"] - capped["videoKbps"]) / free["videoKbps"]
            result["savedPercent"] = round(saved, 1)
            expect(saved > 15, f"the strongest quality cap spends {saved:.1f} % less video on the same busy screen "
                               f"({capped['videoKbps']} against {free['videoKbps']} kbps)")
        proof["phases"]["cap"] = result

    # --- adaptive resolution --------------------------------------------------------------------
    if "resolution" in wanted:
        # 720p is the smallest size with a step to go down to (960x540).
        # 30 frames per second and 2 Mbit/s: a per-frame budget the guest's software encoder
        # can actually spend, on content (noise) that leaves it starved all the same.
        with Session({}, sessionResolution="1280x720", sessionFps="30", sessionBitrateKbps="2000", sessionAdaptiveResolution="true") as run:
            result = {"negotiated": [run.started.get("videoWidth"), run.started.get("videoHeight")]}
            guest("start-noise-fixture.ps1")
            deadline = time.monotonic() + 45
            shrunk = None
            while time.monotonic() < deadline and not shrunk:
                time.sleep(1)
                current = state()
                if current.get("decodedWidth", 1280) < 1200:
                    shrunk = current
            result["shrunk"] = shrunk and [shrunk.get("decodedWidth"), shrunk.get("decodedHeight")]
            expect(shrunk is not None, f"a starved busy stream is encoded smaller and the client follows ({result['shrunk']})")
            if shrunk:
                after = measure(8)
                result["afterShrink"] = after
                expect(after["rendered"] > 20, f"frames keep being shown at the smaller size ({after})")
                expect(state().get("videoWidth") == 1280, "the client's own picture size has not changed")
                guest("stop-motion-fixture.ps1")
                deadline = time.monotonic() + 60
                restored = None
                while time.monotonic() < deadline and not restored:
                    time.sleep(1)
                    current = state()
                    if current.get("decodedWidth", 0) >= 1200:
                        restored = current
                result["restored"] = restored and [restored.get("decodedWidth"), restored.get("decodedHeight")]
                expect(restored is not None, f"a still screen gets its full size back ({result['restored']})")
                still = measure(6)
                result["afterRestore"] = still
                # Frames skipped here are the emulator's decoder falling behind at 720p
                # ("decode unit queue overflow"), which it also does without any size change.
                expect(still["rendered"] > 20, f"frames keep being shown once back at full size ({still})")
            expect(not crashed(), "the client did not fail across the size changes")
        text = host_log()
        result["hostChanges"] = re.findall(r"Encoded size changes to [^\n]+", text)
        # What the scaler measured, every five seconds.
        result["quantiser"] = re.findall(r"average quantiser [^\n]+", text)
        expect("Adaptive resolution" in text, "the host enabled adaptive resolution for this client")
        expect(len(result["hostChanges"]) >= (2 if result.get("restored") else 1), f"the host logged its size changes ({result['hostChanges']})")
        # Without the client's consent the host never moves.
        with Session({}, sessionResolution="1280x720", sessionFps="30", sessionBitrateKbps="2000"):
            guest("start-noise-fixture.ps1")
            time.sleep(25)
            fixed = state()
            result["withoutConsent"] = [fixed.get("decodedWidth"), fixed.get("decodedHeight")]
            expect(fixed.get("decodedWidth", 1280) >= 1200, f"a client that did not ask keeps its size ({result['withoutConsent']})")
        expect("Encoded size changes" not in host_log(), "and the host changed nothing for it")
        proof["phases"]["resolution"] = result

    # --- compressed microphone ------------------------------------------------------------------
    if "microphone" in wanted:
        result = {}
        for name, flag in (("raw", "false"), ("opus", "true")):
            with Session({}, microphone=True, sessionMicrophoneOpus=flag):
                time.sleep(12)
                current = state()
                result[name] = {"status": current.get("microphoneStatusName"), "compressed": current.get("microphoneCompressed"),
                                "recorder": current.get("recorder")}
                result[name].update({"sentKbps": measure(10)["sentKbps"]})
        proof["phases"]["microphone"] = result
        raw, opus = result["raw"], result["opus"]
        if raw["status"] == "microphone_on" and opus["status"] == "microphone_on":
            expect(opus["compressed"] is True and raw["compressed"] is False, "the client compresses only when asked to")
            expect(opus["sentKbps"] < raw["sentKbps"] * 0.4,
                   f"the compressed microphone uses {opus['sentKbps']} kbps of uplink against {raw['sentKbps']}")
        else:
            note(f"the lab's microphone endpoint was not streaming ({raw['status']}, {opus['status']}): uplink not compared")
finally:
    proof["passed"] = not failures
    proof["failures"] = failures
    (ROOT / "stream-efficiency.json").write_text(json.dumps(proof, indent=2), encoding="utf-8")

print(json.dumps(proof, indent=2), flush=True)
assert proof["passed"], failures
