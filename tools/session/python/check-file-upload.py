"""End-to-end checks, in the disposable lab, of what the floating menu gained:
sending a file to the host's Downloads folder, the stream surviving Android's
file picker, and the Ctrl + click switch.

Run from the microphone-speech folder after vm_session_controller.ps1 reports
ready and the lab emulator has booted:  python check-file-upload.py
"""
import hashlib
import json
import re
import subprocess
import sys
import time

from android import ADB, PACKAGE, adb, await_state, command, state
from lab import ROOT, request

repo = ROOT.parent / "vibeshine-microphone"
android_repo = ROOT.parent / "moonlight-microphone"
session = repo / "tools/session"
# Accents and a dash: the name has to arrive intact through a URL, JSON and NTFS.
NAME = "Envoi \u00e9t\u00e9 \u2014 test.bin"
NUMBERED = "Envoi \u00e9t\u00e9 \u2014 test (1).bin"
SOURCE = "upload-fixture.bin"
# Four requests: three full chunks of 192 KiB and a partial one.
SIZE = 3 * 192 * 1024 + 54321

failures = []
proof = {}


def expect(condition, message):
    print(("PASS: " if condition else "FAIL: ") + message, flush=True)
    if not condition:
        failures.append(message)


def guest(script):
    output = request("run", script=str(session / script))["output"]
    return output[0] if output else {}


def start_server(file_upload):
    """Puts the build under test in place and starts it with or without the permission."""
    options = ROOT / "stream-lab-options.json"
    options.write_text(json.dumps({"fileUpload": file_upload, "runLevel": "Limited"}), encoding="ascii")
    request("upload", source=str(options), destination=r"C:\ApolloMicrophoneTest\stream-lab-options.json")
    prepared = guest("prepare-stream-lab.ps1")
    assert prepared["serverSha256"] == server_hash, prepared
    request("download", source=r"C:\ApolloMicrophoneTest\menu-server-cert.der",
            destination=str(ROOT / "menu-server-cert.der"))
    adb("push", str(ROOT / "menu-server-cert.der"), "/data/local/tmp/menu-server-cert.der")
    adb("shell", "run-as", PACKAGE, "cp", "/data/local/tmp/menu-server-cert.der", "files/session-test-cert.der")
    return prepared


def start_session(log):
    try:
        previous_run = state().get("testRun")
    except (RuntimeError, json.JSONDecodeError):
        previous_run = None
    process = subprocess.Popen([ADB, "-s", "emulator-5554", "shell", "am", "instrument", "-w",
                                "-e", "suite", "microphone-session", "-e", "sessionHost", host,
                                "-e", "sessionFps", "60", "-e", "sessionBitrateKbps", "4000",
                                "-e", "sessionVideoFormat", "neverh265", "-e", "sessionResolution", "640x360",
                                PACKAGE + ".test/com.limelight.binding.video.DecoderInstrumentation"],
                               stdout=log, stderr=subprocess.STDOUT)
    await_state(lambda s: s.get("testRun") != previous_run and s.get("connected")
                and s.get("videoFramesRendered", 0) > 20, 120)
    return process


def stop_session(process):
    try:
        command("stop")
        process.wait(timeout=40)
    except (RuntimeError, subprocess.TimeoutExpired):
        adb("shell", "am", "force-stop", PACKAGE)


def send_fixture():
    return command("upload", source=SOURCE, name=NAME)


def focused_window():
    # The line is in the full dump only; "dumpsys window windows" leaves it out on API 30.
    for line in adb("shell", "dumpsys", "window").splitlines():
        if "mCurrentFocus=" in line:
            return line.strip()
    return ""


def dismiss_not_responding():
    """Taps "Wait" on the "System UI isn't responding" dialog this emulator raises
    when it is short of CPU. It takes the focus, and the keys meant for the app."""
    try:
        adb("shell", "uiautomator", "dump", "/sdcard/moonlight-ui.xml")
        layout = adb("shell", "cat", "/sdcard/moonlight-ui.xml")
    except RuntimeError:
        return False
    button = re.search(r'resource-id="android:id/aerr_wait"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', layout)
    if not button:
        return False
    left, top, right, bottom = map(int, button.groups())
    adb("shell", "input", "tap", str((left + right) // 2), str((top + bottom) // 2))
    return True


def await_focus(fragment, timeout):
    """Waits for the window in front to belong to a package: the emulator can take
    fifteen seconds to show the picker, and a key sent before then goes elsewhere."""
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        front = focused_window()
        if fragment in front:
            return True
        if "Not Responding" in front:
            dismiss_not_responding()
        time.sleep(1)
    return False


def client_log():
    """What the stream logged on the emulator, to explain a picture that did not come back."""
    wanted = re.compile(r"LimeLog|moonlight-common-c|MediaCodec|Codec2|OMX|AndroidRuntime|SurfaceTexture|BufferQueue")
    noise = re.compile(r"Adaptive bitrate sample|ran long")
    return [line[:220] for line in adb("logcat", "-d", "-v", "time").splitlines()
            if wanted.search(line) and not noise.search(line)][-400:]


def rendered(seconds):
    before = state()
    time.sleep(seconds)
    after = state()
    return {"received": after["videoFramesReceived"] - before["videoFramesReceived"],
            "rendered": after["videoFramesRendered"] - before["videoFramesRendered"],
            "connected": bool(after.get("connected"))}


avd = adb("emu", "avd", "name").splitlines()[0].strip()
assert avd in ("ApolloMicrophone_API30", "MoonlightShortcuts_API35"), avd
ready = json.loads((ROOT.parent / "microphone-vm/session-control/ready.json").read_text("utf-8-sig"))
host = ready["host"]

request("upload", source=str(ROOT / "menu-test-client.json"),
        destination=r"C:\ApolloMicrophoneTest\menu-test-client.json")
server = repo / "build/microphone-release/sunshine.exe"
server_hash = hashlib.sha256(server.read_bytes()).hexdigest().upper()
(ROOT / "stream-sunshine.sha256").write_text(server_hash, encoding="ascii")
request("upload", source=str(server), destination=r"C:\ApolloMicrophoneTest\stream-sunshine.exe")
request("upload", source=str(ROOT / "stream-sunshine.sha256"),
        destination=r"C:\ApolloMicrophoneTest\stream-sunshine.sha256")
proof["serverSha256"] = server_hash

for relative in ["app/build/outputs/apk/nonRoot/debug/app-nonRoot-debug.apk",
                 "app/build/outputs/apk/androidTest/nonRoot/debug/app-nonRoot-debug-androidTest.apk"]:
    print(adb("install", "-r", "-t", str(android_repo / relative)).strip(), flush=True)
adb("shell", "wm", "dismiss-keyguard")
adb("shell", "am", "force-stop", PACKAGE)
adb("emu", "network", "speed", "full")

content = hashlib.shake_256(b"moonlight upload fixture").digest(SIZE)
fixture = ROOT / SOURCE
fixture.write_bytes(content)
fixture_hash = hashlib.sha256(content).hexdigest()
adb("push", str(fixture), "/data/local/tmp/" + SOURCE)
adb("shell", "chmod", "644", "/data/local/tmp/" + SOURCE)
adb("shell", "run-as", PACKAGE, "cp", "/data/local/tmp/" + SOURCE, "files/" + SOURCE)
adb("shell", "rm", "-f", "/data/local/tmp/" + SOURCE)
guest("clear-upload-lab.ps1")

log_path = ROOT / "file-upload.log"
result_path = ROOT / "file-upload.json"
with log_path.open("w", encoding="utf-8") as log:
    # 1. A client without the permission is refused, and nothing is written.
    proof["denied"] = {"server": start_server("deny")}
    process = start_session(log)
    try:
        send_fixture()
        refused = await_state(lambda s: "uploadTitle" in s and not s.get("uploadOngoing") and s.get("uploadText"), 40)
        proof["denied"]["notification"] = {key: refused.get(key) for key in ("uploadTitle", "uploadText")}
        expect("Vibeshine" in refused.get("uploadText", ""),
               f"a client without the permission is told to ask for it ({refused.get('uploadText')!r})")
        proof["denied"]["files"] = guest("read-upload-lab.ps1")["files"]
        expect(proof["denied"]["files"] == [], "and nothing reaches the Downloads folder")
        expect(state().get("connected") is True, "the stream is unaffected by the refusal")
    finally:
        stop_session(process)

    # 2. With the permission: the file arrives whole, under its name, owned by the user.
    proof["granted"] = {"server": start_server("grant")}
    process = start_session(log)
    try:
        send_fixture()
        sent = await_state(lambda s: not s.get("uploadOngoing") and "Downloads" in s.get("uploadTitle", ""), 90)
        proof["granted"]["notification"] = sent.get("uploadTitle")
        files = guest("read-upload-lab.ps1")["files"]
        proof["granted"]["files"] = files
        expect(len(files) == 1 and files[0]["name"] == NAME, f"the file is in Downloads under its own name ({[f['name'] for f in files]})")
        expect(len(files) == 1 and files[0]["bytes"] == SIZE and files[0]["sha256"] == fixture_hash,
               f"with exactly the {SIZE} bytes that were sent")
        expect(len(files) == 1 and files[0]["owner"].lower().endswith("\\apollolab"),
               f"and it belongs to the logged-in user ({files[0]['owner'] if files else None})")
        expect(NAME in sent.get("uploadTitle", ""), "the client names the file the host kept")

        # A second file of the same name is numbered, not overwritten.
        send_fixture()
        again = await_state(lambda s: not s.get("uploadOngoing") and NUMBERED in s.get("uploadTitle", ""), 90)
        files = guest("read-upload-lab.ps1")["files"]
        proof["granted"]["filesAfterSecond"] = files
        expect(sorted(f["name"] for f in files) == sorted([NAME, NUMBERED]) and all(f["sha256"] == fixture_hash for f in files),
               f"a second file of the same name is kept beside the first ({[f['name'] for f in files]})")
        expect(again.get("connected") is True, "the stream is still running after two transfers")

        # 3. The stream goes on under Android's file picker and comes back.
        proof["picker"] = {"before": rendered(4)}
        adb("logcat", "-c")
        command("upload-picker")
        covered = await_state(lambda s: s.get("filePickerOpen") is True, 20)
        expect(await_focus("documentsui", 90), "Android's file picker opens over the stream")
        time.sleep(3)
        under = state()
        proof["picker"]["detached"] = under.get("renderTargetDetached")
        proof["picker"]["under"] = rendered(5)
        expect(under.get("connected") is True and proof["picker"]["under"]["connected"],
               "the stream stays connected under the file picker")
        expect(proof["picker"]["under"]["received"] > 0,
               f"and keeps decoding there ({proof['picker']['under']['received']} frames in 5 s, output detached: {under.get('renderTargetDetached')})")
        adb("shell", "input", "keyevent", "KEYCODE_BACK")
        back = await_state(lambda s: s.get("filePickerOpen") is False and s.get("renderTargetDetached") is False, 60)
        expect(await_focus(PACKAGE, 60), "the stream is in front again")
        time.sleep(3)
        proof["picker"]["after"] = rendered(5)
        proof["picker"]["clientLog"] = client_log()
        expect(back.get("connected") is True and proof["picker"]["after"]["rendered"] > 0,
               f"closing the picker brings the picture back ({proof['picker']['after']['rendered']} frames shown in 5 s)")

        # 4. The Ctrl + click switch.
        command("control-click-off")
        off = await_state(lambda s: s.get("controlRightClick") is False, 15)
        command("control-click-on")
        on = await_state(lambda s: s.get("controlRightClick") is True, 15)
        expect(off.get("controlRightClick") is False and on.get("controlRightClick") is True,
               "the menu switch turns Ctrl + click = right click off and on")

        # 5. Leaving the stream any other way still ends it, as it did when the
        # stream screen was declared noHistory.
        adb("shell", "input", "keyevent", "KEYCODE_HOME")
        left = await_state(lambda s: s.get("connected") is False and s.get("finishing") is True, 30)
        expect(left.get("connected") is False, "going to the home screen ends the stream")
    finally:
        stop_session(process)
        host_log = request("run", script=str(session / "read-stream-lab-log.ps1"))["output"][0]
        received = [line for line in host_log.get("lines", []) if "Received a file" in line or "File transfer" in line]
        proof["hostLog"] = received
        expect(sum("Received a file" in line for line in received) >= 2, f"the host logged both files ({len(received)} lines)")
        proof["cleanup"] = guest("clear-upload-lab.ps1")
        proof["passed"] = not failures
        proof["failures"] = failures
        result_path.write_text(json.dumps(proof, indent=2, ensure_ascii=False), encoding="utf-8")

print(json.dumps(proof, indent=2, ensure_ascii=False), flush=True)
assert proof.get("passed"), failures
