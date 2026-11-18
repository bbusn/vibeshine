"""Real floating copy button, pinned HTTPS and Android clipboard in the disposable lab."""
import json
import subprocess
import time

from android import ADB, PACKAGE, adb, await_state, command, state
from lab import ROOT, request

repo = ROOT.parent / "vibeshine-microphone"
android_repo = ROOT.parent / "moonlight-microphone"
assert adb("emu", "avd", "name").splitlines()[0].strip() == "ApolloMicrophone_API30"
ready = json.loads((ROOT.parent / "microphone-vm/session-control/ready.json").read_text("utf-8-sig"))
host = ready["host"]
for relative in ["app/build/outputs/apk/nonRoot/debug/app-nonRoot-debug.apk",
                 "app/build/outputs/apk/androidTest/nonRoot/debug/app-nonRoot-debug-androidTest.apk"]:
    print(adb("install", "-r", "-t", str(android_repo / relative)), flush=True)
adb("shell", "wm", "dismiss-keyguard")
adb("shell", "am", "force-stop", PACKAGE)
adb("push", str(ROOT / "menu-server-cert.der"), "/data/local/tmp/menu-server-cert.der")
adb("shell", "run-as", PACKAGE, "cp", "/data/local/tmp/menu-server-cert.der", "files/session-test-cert.der")
proof = {"vm": ready["vm"], "route": "direct", "checks": []}
try:
    previous_run = state().get("testRun")
except (RuntimeError, json.JSONDecodeError):
    previous_run = None
log_path = ROOT / "clipboard-session.log"
with log_path.open("w", encoding="utf-8") as log:
    process = subprocess.Popen([ADB, "-s", "emulator-5554", "shell", "am", "instrument", "-w",
                                "-e", "suite", "microphone-session", "-e", "sessionHost", host,
                                PACKAGE + ".test/com.limelight.binding.video.DecoderInstrumentation"],
                               stdout=log, stderr=subprocess.STDOUT)
    try:
        initial = await_state(lambda state: state.get("testRun") != previous_run and state.get("connected") and state.get("videoFramesRendered", 0) > 3, 100)
        proof["videoFramesRendered"] = initial["videoFramesRendered"]
        fixture = request("run", script=str(repo / "tools/session/start-clipboard-fixture.ps1"))
        assert fixture["output"][0]["foregroundReady"], fixture
        expected = "Moonlight clipboard été — 中文 🌙\r\nsecond line"
        for attempt in range(3):
            started = time.monotonic()
            command_id = command("copy-selection", expectedText=expected)
            await_state(lambda state: state.get("clipboardVerified") == command_id, 50)
            proof["checks"].append({"attempt": attempt + 1, "textMatches": True,
                                    "seconds": round(time.monotonic() - started, 3)})
            print("PASS: floating copy button -> Windows selection -> Android clipboard", flush=True)
        proof["passed"] = True
    finally:
        try:
            command("stop")
            process.wait(timeout=30)
        except (RuntimeError, subprocess.TimeoutExpired):
            adb("shell", "am", "force-stop", PACKAGE)
        (ROOT / "clipboard-session-result.json").write_text(json.dumps(proof, indent=2), encoding="utf-8")
print(log_path.read_text("utf-8"), flush=True)
assert proof.get("passed"), proof
