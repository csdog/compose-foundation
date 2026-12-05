"""Run the staged Carousel contacts on one qualified iPhone Simulator.

Requires Xcode 26.2, Node 24.15+, npm 10+, and ffmpeg/ffprobe for the
visual gate. The Appium project is temporary and all automation listeners
are bound to IPv4 loopback. No repository or global package settings change.
The optional --host-hid stock diagnostic requires neither Node nor WebDriverAgent.
Add --isolated-stock-app to build only the same UIKit window and contact journal.
The isolated mode keeps the existing transport and touch acceptance.
Use --fresh-stock-simulator with the isolated app to create a separate simulator
and record install failure evidence before cleaning up that simulator.
Use --require-preprovisioned-stock-simulator to require an existing matching
device and remove only this audit's random bundle after the run.
Add --stock-xctest-install to let Xcode install and launch the isolated app.
"""

import argparse
from contextlib import ExitStack, contextmanager
import http.client
from itertools import groupby
import json
import os
from pathlib import Path
import platform
import plistlib
import shutil
import signal
import socket
import subprocess
import tempfile
from textwrap import dedent, indent
import time
from uuid import UUID, uuid4
import xml.etree.ElementTree as ET

from carousel_contact_actions import build_actions, verify_journal
from carousel_host_contacts import HostContacts, build_timeline


VERSIONS = {"appium": "4.0.2", "appium-xcuitest-driver": "13.8.5", "appium-webdriveragent": "17.2.0"}
SIMCTL = ("xcrun", "simctl")
DEVICE = "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro"
IOS_VERSION = "26.2"
RUNTIME = f"com.apple.CoreSimulator.SimRuntime.iOS-{IOS_VERSION.replace('.', '-')}"
BUNDLE = "com.toutiaoyan.compose.foundation.audit"
WDA_BUILD_TIMEOUT_SECONDS = 360
WDA_LAUNCH_TIMEOUT_MS = 180_000
APPIUM_SESSION_TIMEOUT_SECONDS = 360
RECORDER_READY_TIMEOUT_SECONDS = 25


class RecorderUnavailable(RuntimeError):
    pass


class StockXCTestUnavailable(RuntimeError):
    pass


def save(path, data):
    path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")


def stop(process, first=signal.SIGTERM):
    try:
        os.killpg(process.pid, first)
    except ProcessLookupError:
        pass
    try:
        process.wait(timeout=8)
    except subprocess.TimeoutExpired:
        os.killpg(process.pid, signal.SIGKILL)
        process.wait(timeout=5)


@contextmanager
def background(command, log, *, cwd=None, env=None, stdin=None, shutdown=signal.SIGTERM):
    with log.open("wb") as stream:
        process = subprocess.Popen(command, stdin=stdin, stdout=stream, stderr=subprocess.STDOUT, cwd=cwd, env=env,
                                   start_new_session=True)
        try:
            yield process
        finally:
            if process.poll() is None:
                stop(process, shutdown)


def run(command, log, timeout, **kwargs):
    with background(command, log, **kwargs) as process:
        if process.wait(timeout=timeout):
            raise RuntimeError(f"{command[0]} exited {process.returncode}; see {log.name}")
    return log.read_text(encoding="utf-8", errors="replace").strip()


def loopback_ports():
    sockets = [socket.socket() for _ in range(3)]
    try:
        for server in sockets:
            server.bind(("127.0.0.1", 0))
        return [server.getsockname()[1] for server in sockets]
    finally:
        for server in sockets:
            server.close()


def verify_loopback(ports, log):
    with log.open("w", encoding="utf-8") as trace:
        for name, port in ports.items():
            report = subprocess.run(["lsof", "-nP", "-a", f"-iTCP:{port}", "-sTCP:LISTEN", "-Fn"],
                                    capture_output=True, text=True, timeout=8)
            trace.write(f"{name} {port}\n{report.stdout}{report.stderr}\n")
            endpoints = [line[1:] for line in report.stdout.splitlines() if line.startswith("n")]
            assert endpoints or (name == "MJPEG" and report.returncode == 1 and not report.stderr), (
                f"Could not attest the {name} listener"
            )
            assert all(endpoint == f"127.0.0.1:{port}" for endpoint in endpoints), f"Non-loopback {name} listener"


def request(port, method, path, *, body=None, timeout=15):
    connection = http.client.HTTPConnection("127.0.0.1", port, timeout=timeout)
    try:
        connection.request(method, path, body=json.dumps(body) if body is not None else None,
                           headers={"Content-Type": "application/json"})
        response = connection.getresponse()
        data = response.read()
        payload = json.loads(data) if data else {}
        value = payload.get("value")
        if not 200 <= response.status < 300 or isinstance(value, dict) and value.get("error"):
            raise RuntimeError(f"{method} {path}: {response.status}: {value}")
        return value
    finally:
        connection.close()


def wait_for(probe, seconds, description):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        result = probe()
        if result:
            return result
        time.sleep(0.2)
    raise RuntimeError(f"Timed out waiting for {description}")


def wait_for_recorder(process, log):
    deadline = time.monotonic() + RECORDER_READY_TIMEOUT_SECONDS
    while time.monotonic() < deadline:
        status = process.poll()
        if status is not None:
            raise RecorderUnavailable(f"simctl recordVideo exited {status} before recording; see {log.name}")
        if "Recording started" in log.read_text():
            return
        time.sleep(0.2)
    raise RecorderUnavailable(f"simctl recordVideo did not confirm recording within {RECORDER_READY_TIMEOUT_SECONDS}s; see {log.name}")


def parse_elements(source):
    rows = {}
    for element in ET.fromstring(source).iter():
        label = element.get("label")
        if label and element.get("visible") != "false" and all(field in element.attrib for field in ("x", "y", "width", "height")):
            rows[label] = tuple(float(element.get(field)) for field in ("x", "y", "width", "height"))
    return rows


def coordinates(screen, rows, action_builder=build_actions):
    origin_x, origin_y, width, height = screen
    assert origin_x == origin_y == 0, "Expected a full-screen Simulator window"
    assert rows["Slide 1"][2] > 0 and width > 200 and height > width, "Expected the portrait Carousel fixture"
    x, y, w, h = rows["Slide 1"]
    center, sample_y = round(x + w / 2), round(y + h / 2 - 24)
    # The existing fixture uses a 24pt inset. Anchor the actual hit points to the visible title.
    viewport = width - 48
    stride = round(viewport * 0.32)
    bx, by, bw, bh = rows["Bound selection: 1"]
    secondary = (round(bx + bw / 2), round(by + bh / 2))
    assert 24 < center - stride < center + stride < width - 24 and 0 < secondary[1] < sample_y - 20
    actions = action_builder((center + stride, sample_y), (center - stride, sample_y), (center, sample_y), secondary)
    return actions, sample_y, round(viewport)


def marker_stage(rgb):
    red, green, blue = (int(value > 150) for value in rgb)
    return {(1, 0, 1): 1, (0, 1, 1): 2, (1, 1, 0): 3, (0, 1, 0): 4, (1, 0, 0): 5,
            (0, 0, 1): 6}.get((red, green, blue), 0)


def video_samples(video, width, height, sample_y):
    probe = subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0", "-show_frames", "-show_streams",
        "-show_entries", "stream=width,height:frame=best_effort_timestamp_time", "-of", "json", str(video),
    ], timeout=30)
    metadata = json.loads(probe)
    stream = metadata["streams"][0]
    assert abs(stream["width"] / stream["height"] - width / height) < 0.02, "Recording orientation changed"
    marker_y = round(height / 2) + 8
    filters = (f"scale={width}:{height}:flags=area,format=rgb24,split[a][b];"
               f"[a]crop={width}:1:0:{sample_y}[slide];[b]crop={width}:1:0:{marker_y}[marker];"
               "[slide][marker]vstack,settb=1/600,setpts=N")
    raw = subprocess.check_output([
        "ffmpeg", "-nostdin", "-v", "error", "-i", str(video), "-filter_complex", filters,
        "-fps_mode", "passthrough", "-enc_time_base", "1:600", "-f", "rawvideo", "-pix_fmt", "rgb24", "pipe:1",
    ], timeout=45)
    line = 3 * width
    assert len(raw) == len(metadata["frames"]) * line * 2, "Recorder timestamps and decoded frames differ"
    samples = []
    for index, frame in enumerate(metadata["frames"]):
        start = index * line * 2
        row = raw[start:start + line]
        marker = start + line + 3 * 12
        blue = sum(b > 145 and r < 115 and g < 145 and b - max(r, g) > 55
                   for r, g, b in zip(row[::3], row[1::3], row[2::3]))
        samples.append({"ms": float(frame["best_effort_timestamp_time"]) * 1000,
                        "phase": marker_stage(raw[marker:marker + 3]), "blue": blue})
    return samples


def verify_video(samples, viewport):
    phases = [frame["phase"] for frame in samples if frame["phase"] >= 3]
    assert [phase for phase, _ in groupby(phases)] == [3, 4, 5, 6], "The recording did not show the ordered hold and release"
    hold = [frame for frame in samples if frame["phase"] in (3, 4, 5)]
    for phase in (3, 4, 5):
        window = [frame["ms"] for frame in hold if frame["phase"] == phase]
        assert len(window) >= 2 and max(window) - min(window) >= 30, f"Insufficient held phase {phase} video samples"
    widths = [frame["blue"] for frame in hold]
    assert max(widths) - min(widths) <= 5, "The Carousel resumed settling before the primary contact ended"
    assert 20 <= min(widths) <= max(widths) <= viewport - 20, "Primary contact did not hold a partially exposed page"
    released = [frame["blue"] for frame in samples if frame["phase"] == 6]
    assert len(released) >= 3 and min(released[-3:]) >= viewport - 5, "No settled page after the primary release"
    return {"heldExposureRange": [min(widths), max(widths)], "releasedExposure": released[-1]}


def stock_app_source(audit_source):
    window_start = "private final class CarouselContactAuditWindow: UIWindow {"
    scene_start = "@objc(IOSAuditSceneDelegate)"
    stock_start = "        if stockContactCalibration, let contactWindow = window as? CarouselContactAuditWindow {\n"
    stock_end = "            return\n        }"
    if any(audit_source.count(marker) != 1 for marker in (window_start, scene_start, stock_start)):
        raise ValueError("Cannot locate the existing stock UIKit audit declarations")
    start = audit_source.index(window_start)
    window = audit_source[start:audit_source.index(scene_start, start)].rstrip()
    start = audit_source.index(stock_start) + len(stock_start)
    setup = indent(dedent(audit_source[start:audit_source.index(stock_end, start)]), "        ")

    return f"""import UIKit
import QuartzCore

@main
final class CarouselStockAuditApp: NSObject, UIApplicationDelegate {{}}

{window}

@objc(IOSAuditSceneDelegate)
final class CarouselStockAuditSceneDelegate: NSObject, UIWindowSceneDelegate {{
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {{
        guard let windowScene = scene as? UIWindowScene,
              ProcessInfo.processInfo.arguments.contains("--carousel-stock-contacts") else {{ return }}
        let contactWindow = CarouselContactAuditWindow(windowScene: windowScene)
        let window: UIWindow = contactWindow
        self.window = window
{setup.rstrip()}
    }}
}}
"""


def build_app(scratch, output, bundle, *, sdk_timeout=15, isolated_stock=False):
    validation = Path(__file__).resolve().parent
    executable = "CarouselStockContacts" if isolated_stock else "ComposeFoundationAudit"
    app = scratch / f"{executable}.app"
    app.mkdir()
    info = plistlib.loads((validation / "IOSAuditInfo.plist").read_bytes())
    info["CFBundleIdentifier"] = bundle
    sdk = run(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], output / "sdk.log", sdk_timeout)
    if isolated_stock:
        info["CFBundleName"] = "Carousel Stock Contacts"
        info["CFBundleExecutable"] = executable
        source = output / "stock-app-source.swift"
        source.write_text(stock_app_source((validation / "IOSAuditApp.swift").read_text(encoding="utf-8")),
                          encoding="utf-8")
        sources = [source]
    else:
        sources = sorted((validation.parent / "Sources" / "ComposeFoundationSwiftUI").glob("*.swift"))
        sources.extend([validation / "AuditFixtures.swift", validation / "IOSAuditApp.swift"])
    (app / "Info.plist").write_bytes(plistlib.dumps(info))
    run(["xcrun", "--sdk", "iphonesimulator", "swiftc", "-sdk", sdk, "-parse-as-library", "-swift-version", "6",
         "-target", f"{platform.machine()}-apple-ios14.0-simulator", *sources, "-o", app / executable],
        output / "build.log", 300)
    return app


def prepare_stock_xctest(scratch, output, bundle):
    validation = Path(__file__).resolve().parent
    project = scratch / "stock-xctest"
    project.mkdir()
    source = stock_app_source((validation / "IOSAuditApp.swift").read_text(encoding="utf-8"))
    (output / "stock-app-source.swift").write_text(source, encoding="utf-8")
    (project / "CarouselStockContacts.swift").write_text(source, encoding="utf-8")
    info = plistlib.loads((validation / "IOSAuditInfo.plist").read_bytes())
    info.update(CFBundleIdentifier=bundle, CFBundleExecutable="CarouselStockContacts", CFBundleName="Carousel Stock Contacts")
    (project / "IOSAuditInfo.plist").write_bytes(plistlib.dumps(info))
    spec = (validation / "CarouselStockUITests.yml").read_text(encoding="utf-8").replace("__STOCK_BUNDLE__", bundle)
    (project / "project.yml").write_text(spec, encoding="utf-8")
    shutil.copyfile(validation / "CarouselStockUITests.swift", project / "CarouselStockUITests.swift")
    run(["xcodegen", "generate", "--spec", "project.yml"], output / "xcodegen.log", 30, cwd=project)
    return project / "CarouselStockAudit.xcodeproj"


def stock_simulator_app_containers(device, inventory_path):
    inventory = json.loads(inventory_path.read_text(encoding="utf-8"))
    matches = [row for row in model_devices(inventory) if row["udid"] == device]
    if len(matches) != 1:
        raise StockXCTestUnavailable(f"No unique stock simulator in {inventory_path.name} for {device}")
    data = Path(matches[0]["dataPath"])
    if not data.is_absolute() or data.parent.name.upper() != device.upper() or data.name != "data":
        raise StockXCTestUnavailable("The stock simulator data path does not match the selected device")
    return data / "Containers" / "Data" / "Application"


def find_stock_app_container(root, bundle):
    matches = []
    for metadata in root.glob("*/.com.apple.mobile_container_manager.metadata.plist"):
        try:
            container = plistlib.loads(metadata.read_bytes())
        except (OSError, ValueError, plistlib.InvalidFileException):
            continue
        if container.get("MCMMetadataIdentifier") == bundle and metadata.parent.resolve().parent == root.resolve():
            matches.append(metadata.parent)
    if len(matches) > 1:
        raise StockXCTestUnavailable(f"Multiple simulator data containers for {bundle}")
    return matches[0] if matches else None


def calibrate_stock_with_xctest(project, host, device, bundle, runner_bundle, output, result):
    scratch = project.parent
    log = output / "stock-xctest.log"
    bundle_path = scratch / "stock.xcresult"
    evidence = result["stockXCTest"] = {"device": device, "runnerBundleId": runner_bundle, "foreground": "unverified"}
    # CoreSimulator may be busy launching the test while these containers become available.
    app_containers = stock_simulator_app_containers(device, output / "devices.json")
    command = ["xcodebuild", "test", "-project", project, "-scheme", "CarouselStockAudit",
               "-destination", f"platform=iOS Simulator,id={device}", "-derivedDataPath", scratch / "build",
               "-parallel-testing-enabled", "NO", "-test-timeouts-enabled", "YES",
               "-default-test-execution-time-allowance", "120", "-maximum-test-execution-time-allowance", "180",
               "-only-testing:CarouselStockUITests/CarouselStockUITests/testStockContactForegroundLease",
               "-resultBundlePath", bundle_path, "CODE_SIGNING_ALLOWED=NO"]
    contact_error = None
    try:
        with ExitStack() as processes:
            dispatch_log = output / "stock-host-dispatch.log"
            dispatcher = processes.enter_context(
                background(host.command(device, "-"), dispatch_log, stdin=subprocess.PIPE)
            )

            def transport_ready():
                if dispatcher.poll() is not None:
                    raise StockXCTestUnavailable("Indigo exited before its readiness receipt; see stock-host-dispatch.log")
                return "TRACE: Indigo client ready for timeline" in dispatch_log.read_text(encoding="utf-8")

            wait_for(transport_ready, 30, "the preconnected Indigo client")
            evidence["transportReadyBeforeXCTest"] = True
            process = processes.enter_context(background(command, log))

            def test_started():
                if process.poll() is not None:
                    raise StockXCTestUnavailable("XCTest ended before the stock UIKit app could be qualified; see stock-xctest.log")
                with log.open(encoding="utf-8", errors="replace") as contents:
                    contents.seek(max(0, log.stat().st_size - 16_384))
                    return "testStockContactForegroundLease]' started." in contents.read()

            wait_for(test_started, 330, "the Apple stock install and XCTest start")
            runner = wait_for(lambda: find_stock_app_container(app_containers, runner_bundle), 20,
                              "the installed XCTest runner data container")
            receipt = runner / "Documents" / "stock-carousel-foreground.json"
            wait_for(receipt.is_file, 45, "the XCTest foreground window")
            data = wait_for(lambda: find_stock_app_container(app_containers, bundle), 8,
                            "the installed stock app data container")
            evidence["installed"] = True
            result["isolatedStockApp"].update(build="passed", install="passed")
            initial = json.loads(receipt.read_text())
            started = initial["started"]
            if "ended" in initial or process.poll() is not None or not 0 <= time.time() - started < 20:
                raise StockXCTestUnavailable("XCTest did not have sufficient foreground time left for the one stock contact sequence")
            try:
                dispatch_start = time.time()
                handoff, _ = calibrate_host_contacts(
                    host, device, bundle, data, output, xctest_foreground=True, dispatcher=dispatcher,
                )
                dispatch_end = time.time()
            except (AssertionError, OSError, RuntimeError, ValueError, subprocess.SubprocessError) as error:
                contact_error = error

            def finished_foreground():
                mark = json.loads(receipt.read_text())
                return mark if "ended" in mark else None

            foreground = wait_for(finished_foreground, 55, "XCTest's final stock foreground receipt")
            save(output / "stock-xctest-foreground.json", foreground)
            if process.wait(timeout=90):
                raise StockXCTestUnavailable("XCTest did not finish successfully after the stock foreground interval")
    except (KeyError, OSError, RuntimeError, ValueError, subprocess.SubprocessError) as error:
        raise StockXCTestUnavailable(str(error)) from error
    finally:
        if bundle_path.is_dir():
            try:
                run(["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", bundle_path],
                    output / "stock-xctest-summary.json", 15)
            except (OSError, RuntimeError, subprocess.SubprocessError) as error:
                evidence["resultExportError"] = str(error)
    summary_path = output / "stock-xctest-summary.json"
    if not summary_path.is_file() or "resultExportError" in evidence:
        raise StockXCTestUnavailable("The stock XCTest result summary could not be verified")
    try:
        summary = json.loads(summary_path.read_text())
    except (OSError, ValueError) as error:
        raise StockXCTestUnavailable("The stock XCTest result summary is unreadable") from error
    if summary.get("passedTests") != 1 or summary.get("totalTestCount") != 1:
        raise StockXCTestUnavailable("One successful stock XCTest is required, with no skipped or additional tests")
    evidence["foreground"] = "verified"
    if contact_error is not None:
        raise contact_error
    if not started == foreground["started"] <= dispatch_start < dispatch_end <= foreground["ended"]:
        raise StockXCTestUnavailable("The one stock contact sequence did not stay inside the measured foreground interval")
    evidence["contactIntervalEpochSeconds"] = [dispatch_start, dispatch_end]
    return handoff


def calibrate_host_contacts(host, device, bundle, container, output, *, xctest_foreground=False, dispatcher=None):
    stock = output / "stock"
    stock.mkdir()
    documents = container / "Documents"
    journal = documents / "stock-carousel-contact-journal.json"
    geometry = documents / "stock-carousel-geometry.json"
    if not xctest_foreground:
        assert not journal.exists() and not geometry.exists(), "The stock contact fixture was already used"
    timings = {}

    @contextmanager
    def observe(name):
        started = time.monotonic_ns()
        stage = timings[name] = {"startedMonotonicNs": started}
        try:
            yield stage
        except BaseException as error:
            stage.update(status="failed", exception=type(error).__name__, error=str(error))
            raise
        else:
            stage["status"] = "passed"
        finally:
            stage["elapsedMilliseconds"] = round((time.monotonic_ns() - started) / 1_000_000, 2)

    primary_failed = False
    termination_failure = None
    try:
        if not xctest_foreground:
            with observe("launch"):
                run([*SIMCTL, "launch", "--terminate-running-process", device, bundle, "--carousel-stock-contacts"],
                    stock / "launch.log", 25)
        with observe("waitForWindow"):
            wait_for(lambda: journal.is_file() and geometry.is_file(), 10, "stock native UIKit contact window")
            assert json.loads(journal.read_text()) == [], "Unexpected input in the stock calibration window"
            screen = json.loads(geometry.read_text())
            shutil.copyfile(geometry, stock / geometry.name)
        _, _, width, height = screen
        midpoint, stride, y = width / 2, width * 0.28, height * 0.4
        timeline = stock / "timeline.json"
        save(timeline, build_timeline(screen, (midpoint + stride, y), (midpoint - stride, y),
                                      (midpoint, y), (midpoint, height * 0.25)))
        with observe("hostDispatch"):
            if dispatcher is None:
                run(host.command(device, timeline), stock / "host-dispatch.log", 10)
            else:
                try:
                    dispatcher.communicate(timeline.read_bytes(), timeout=10)
                except subprocess.TimeoutExpired:
                    stop(dispatcher)
                    raise
                if dispatcher.returncode:
                    raise RuntimeError("The preconnected Indigo client failed; see stock-host-dispatch.log")
        with observe("waitForTouches"):
            wait_for(lambda: len(json.loads(journal.read_text())) >= 6, 4, "stock UIKit touch lifetimes")
        with observe("verifyTouchLifetimes"):
            time.sleep(0.3)
            handoff = verify_journal(json.loads(journal.read_text()))
    except BaseException:
        primary_failed = True
        raise
    finally:
        retention_failure = None
        try:
            with observe("retainJournal") as stage:
                stage["present"] = journal.is_file()
                if stage["present"]:
                    saved_journal = stock / journal.name
                    shutil.copyfile(journal, saved_journal)
                    stage["bytes"] = saved_journal.stat().st_size
                elif not primary_failed:
                    raise RuntimeError("The verified stock UIKit journal disappeared")
        except (OSError, RuntimeError) as error:
            retention_failure = error
            print(f"Stock journal retention: {error}", flush=True)
        if not xctest_foreground:
            try:
                with observe("terminate"):
                    run([*SIMCTL, "terminate", device, bundle], stock / "terminate.log", 10)
            except (OSError, RuntimeError, subprocess.SubprocessError) as error:
                termination_failure = str(error)
                print(f"Stock simulator cleanup: {error}", flush=True)
        try:
            save(stock / "timings.json", timings)
        except OSError as error:
            if not primary_failed and retention_failure is None:
                raise
            print(f"Stock timing retention: {error}", flush=True)
        if retention_failure is not None and not primary_failed:
            raise retention_failure
    return handoff, termination_failure


def perform_session(port, session, device, container, output, transport_only, result, *,
                    allow_unrecorded_transport=False, host=None):
    route = f"/session/{session}"

    def visible(expected, absent=()):
        xml = request(port, "GET", f"{route}/source", timeout=10)
        rows = parse_elements(xml)
        if all(label in rows for label in expected) and all(label not in rows for label in absent):
            return xml, rows
        return None

    started, rows = wait_for(lambda: visible(("Slide 1", "Bound selection: 1", "Activated slide: 0")), 22, "initial Carousel AX")
    (output / "before.xml").write_text(started, encoding="utf-8")
    bounds = request(port, "GET", f"{route}/window/rect")
    screen = tuple(int(bounds[key]) for key in ("x", "y", "width", "height"))
    if host:
        payload, sample_y, viewport = coordinates(screen, rows, lambda *points: build_timeline(screen, *points))
        timeline = output / "host-timeline.json"
        save(timeline, payload)
    else:
        payload, sample_y, viewport = coordinates(screen, rows)
        save(output / "actions.json", payload)
    journal = container / "Documents" / "carousel-contact-journal.json"
    assert journal.is_file() and json.loads(journal.read_text()) == [], "Contact fixture was not freshly armed"
    result["nativeReadiness"] = "Carousel accessibility, window geometry and empty UIKit journal verified"

    if not host:
        settings_route = f"{route}/appium/settings"
        # WDA normally waits for animations after every action request. This
        # session must send the next contact while the Carousel is still settling.
        request(port, "POST", settings_route, body={"settings": {"animationCoolOffTimeout": 0}})
        settings = request(port, "GET", settings_route)
        assert settings["animationCoolOffTimeout"] == 0, "WDA still waits for animations after input"
        save(output / "actions-settings.json", {"animationCoolOffTimeout": settings["animationCoolOffTimeout"]})

    actions_attempted = False

    def act():
        nonlocal actions_attempted
        if actions_attempted:
            raise RuntimeError("Carousel action requests were already attempted")
        actions_attempted = True
        if host:
            run(host.command(device, timeline), output / "host-dispatch.log", 10)
            wait_for(lambda: len(json.loads(journal.read_text())) >= 6, 4, "Carousel UIKit touch lifetimes")
            return
        receipts = {}
        try:
            for stage in ("seed", "overlap"):
                receipt = {"status": "submitted", "submittedMonotonicNs": time.monotonic_ns()}
                receipts[stage] = receipt
                request(port, "POST", f"{route}/actions", body=payload[stage], timeout=22)
                receipt.update(status="accepted", acceptedMonotonicNs=time.monotonic_ns())
        finally:
            save(output / "actions-result.json", receipts)

    video = output / "contacts.mov"
    unrecorded = False
    try:
        if transport_only:
            act()
        else:
            log = output / "record.log"
            try:
                started_at = time.monotonic()
                with background([*SIMCTL, "io", device, "recordVideo", "--codec=h264", str(video)], log,
                                shutdown=signal.SIGINT) as recorder:
                    wait_for_recorder(recorder, log)
                    time.sleep(0.7)
                    status = recorder.poll()
                    if status is not None:
                        raise RecorderUnavailable(f"simctl recordVideo exited {status} before input; see {log.name}")
                    result["recording"] = {"status": "started", "startupSeconds": round(time.monotonic() - started_at, 3)}
                    act()
                    time.sleep(1.5)
            except RecorderUnavailable as error:
                result["recording"] = {"status": "unavailable", "detail": str(error)}
                result["visual"] = "inconclusive"
                if not allow_unrecorded_transport:
                    raise
                if actions_attempted or (output / "actions-result.json").exists() or json.loads(journal.read_text()) != []:
                    raise RuntimeError("Cannot fall back after any Carousel input attempt or UIKit contact") from error
                unrecorded = True
                print(f"INCONCLUSIVE: {error}. Checking unrecorded transport in the same session.", flush=True)
                act()
    finally:
        if journal.is_file():
            shutil.copyfile(journal, output / journal.name)
    handoff = verify_journal(json.loads(journal.read_text()))
    result.update(transport="passed", handoffMilliseconds=handoff)
    print(f"PASS: UIKit transport delivered three distinct touch lifetimes ({handoff:.1f} ms handoff)", flush=True)
    if transport_only:
        return
    if unrecorded:
        raise RuntimeError("UIKit transport passed, but the Carousel visual check is inconclusive without recording")
    samples = video_samples(video, screen[2], screen[3], sample_y)
    save(output / "frames.json", samples)
    result.update(verify_video(samples, viewport))
    after, _ = wait_for(lambda: visible(("Slide 2", "Bound selection: 2", "Activated slide: 0"), ("Slide 1", "Slide 3")),
                        12, "settled page and unchanged activation")
    (output / "after.xml").write_text(after, encoding="utf-8")
    result["visual"] = "passed"
    print("PASS: Carousel held until the primary release and settled on page 2", flush=True)


def model_devices(inventory):
    return [row for row in inventory["devices"].get(RUNTIME, []) if row.get("deviceTypeIdentifier") == DEVICE]


def record_simulator_processes(output, attempt):
    names = ("coresimulator", "simdiskimage", "simulatortrampoline")
    try:
        listing = subprocess.run(["ps", "-ax", "-o", "pid=,state=,etime=,comm="],
                                 capture_output=True, text=True, timeout=5, check=True).stdout
        details = [line for line in listing.splitlines() if any(name in line.lower() for name in names)]
    except (OSError, subprocess.SubprocessError) as error:
        details = [f"Could not inspect Simulator process state: {error}"]
    (output / f"inventory-processes-{attempt}.log").write_text(
        "\n".join(details or ["No matching Simulator processes were visible"]) + "\n", encoding="utf-8"
    )


def simulator_inventory(output):
    command = [*SIMCTL, "list", "devices", "available", "--json"]
    for attempt, timeout in enumerate((20, 60), start=1):
        print(f"Simulator inventory attempt {attempt} ({timeout}s limit)", flush=True)
        try:
            raw = run(command, output / f"inventory-attempt-{attempt}.log", timeout)
            inventory = json.loads(raw)
            if not isinstance(inventory, dict) or not isinstance(inventory.get("devices"), dict):
                raise ValueError("Simulator inventory is missing the devices map")
        except (RuntimeError, ValueError, subprocess.TimeoutExpired) as error:
            record_simulator_processes(output, attempt)
            print(f"Simulator inventory attempt {attempt} failed: {error}", flush=True)
            if attempt == 2:
                raise RuntimeError(f"Read-only Simulator inventory did not become ready: {error}") from error
            # CoreSimulator may still be starting on the hosted runner.
            time.sleep(0.5)
        else:
            (output / "devices.json").write_text(raw + "\n", encoding="utf-8")
            return inventory


def provisioned_device(output):
    inventory = simulator_inventory(output)
    candidates = [row for row in model_devices(inventory)
                  if row.get("isAvailable") and row.get("state") in ("Booted", "Shutdown")]
    preferred = min(candidates, key=lambda row: (row["state"] != "Booted", row["udid"]), default=None)
    if preferred:
        UUID(preferred["udid"])
        return preferred["udid"]
    return None


def find_created_device(name, output, stage):
    # Match this attempt's random name as well as its exact model and runtime.
    inventory = json.loads(run([*SIMCTL, "list", "devices", "--json"], output / f"{stage}.log", 8))
    matches = [row["udid"] for row in model_devices(inventory) if row["name"] == name]
    if len(matches) > 1:
        raise RuntimeError("Multiple devices share the unique create request name")
    if matches:
        UUID(matches[0])
        return matches[0]
    return None


def create_device(name, output):
    try:
        created = run([*SIMCTL, "create", name, DEVICE, RUNTIME], output / "create.log", 35).splitlines()[-1]
        UUID(created)
        return created
    except (IndexError, OSError, RuntimeError, ValueError, subprocess.TimeoutExpired):
        # A timed-out or interrupted create can take effect without returning the UUID.
        for attempt in (1, 2):
            try:
                created = find_created_device(name, output, f"create-recovery-{attempt}")
            except (KeyError, OSError, RuntimeError, ValueError, subprocess.TimeoutExpired) as error:
                print(f"Create recovery inventory {attempt}: {error}", flush=True)
            else:
                if created:
                    print(f"Recovered device {created} from the original create request", flush=True)
                    return created
            if attempt == 1:
                time.sleep(0.5)
        raise


def clean_device(device, name, owned, installed_bundle, output):
    if owned and device is None:
        try:
            device = find_created_device(name, output, "cleanup-inventory")
        except (KeyError, OSError, RuntimeError, ValueError, subprocess.TimeoutExpired) as error:
            print(f"Simulator cleanup inventory: {error}", flush=True)
    if device is None:
        return
    if owned:
        actions = [("shutdown", device), ("delete", device)]
    elif installed_bundle:
        # Leave the provisioned simulator and its pre-existing apps intact.
        actions = [("uninstall", device, installed_bundle)]
    else:
        return
    for action in actions:
        try:
            run([*SIMCTL, *action], output / f"{action[0]}.log", 20)
        except (OSError, RuntimeError, subprocess.TimeoutExpired) as error:
            print(f"Simulator {action[0]}: {error}", flush=True)


def install_appium(scratch, output, env):
    save(scratch / "package.json", {"private": True, "dependencies": VERSIONS})
    run(["npm", "install", "--no-audit", "--no-fund", "--ignore-scripts", "--engine-strict",
         "--registry=https://registry.npmjs.org", "--cache", scratch / "npm-cache"], output / "npm-install.log", 210,
        cwd=scratch, env=env)
    shutil.copyfile(scratch / "package-lock.json", output / "appium-package-lock.json")
    run(["npm", "ls", "appium", "appium-xcuitest-driver", "appium-webdriveragent", "--json"],
        output / "appium-versions.json", 15, cwd=scratch, env=env)


def build_wda(scratch, output, env, device):
    # Resolve WebDriverAgent as the pinned XCUITest driver sees it, including a nested npm dependency.
    probe = """
const { createRequire } = require('node:module');
const driver = require.resolve('appium-xcuitest-driver/package.json');
const fromDriver = createRequire(driver);
const agent = fromDriver.resolve('appium-webdriveragent/package.json');
console.log(JSON.stringify({driver: require(driver).version, agent: require(agent).version, manifest: agent}));
"""
    packages = json.loads(run(["node", "-e", probe], output / "wda-packages.json", 15, cwd=scratch, env=env))
    if (packages["driver"] != VERSIONS["appium-xcuitest-driver"]
            or packages["agent"] != VERSIONS["appium-webdriveragent"]):
        raise RuntimeError("The driver-resolved WebDriverAgent dependencies do not match the pinned versions")
    project = Path(packages["manifest"]).parent / "WebDriverAgent.xcodeproj"
    derived = scratch / "wda"
    print("Building the pinned WebDriverAgent before creating the Appium session", flush=True)
    run(["xcodebuild", "build-for-testing", "-project", project, "-scheme", "WebDriverAgentRunner",
         "-derivedDataPath", derived, "-destination", f"id={device}", f"IPHONEOS_DEPLOYMENT_TARGET={IOS_VERSION}",
         "GCC_TREAT_WARNINGS_AS_ERRORS=0", "COMPILER_INDEX_STORE_ENABLE=NO"],
        output / "wda-build.log", WDA_BUILD_TIMEOUT_SECONDS, cwd=project.parent, env=env)
    products = derived / "Build" / "Products"
    runner = products / "Debug-iphonesimulator" / "WebDriverAgentRunner-Runner.app"
    if not (runner / "PlugIns" / "WebDriverAgentRunner.xctest").is_dir() or not list(products.glob("*.xctestrun")):
        raise RuntimeError("WebDriverAgent build did not produce a simulator test runner and xctestrun file")
    return derived


@contextmanager
def observe_simulator_stage(trace, name):
    if trace is None:
        yield
        return
    started = time.monotonic_ns()
    stage = trace[name] = {"status": "started"}
    try:
        yield
    except BaseException as error:
        stage.update(status="failed", exception=type(error).__name__, error=str(error))
        raise
    else:
        stage["status"] = "passed"
    finally:
        stage["elapsedMilliseconds"] = round((time.monotonic_ns() - started) / 1_000_000, 2)


def capture_failed_install(device, bundle, output, trace):
    # An interrupted install can still register the app. Observe and retain that distinction
    # without attempting a second installation or dispatching contacts.
    probes = (
        ("containerAfterFailure", [*SIMCTL, "get_app_container", device, bundle, "data"],
         "install-failure-container.log"),
        ("installerLogs", [*SIMCTL, "spawn", device, "log", "show", "--last", "2m", "--style", "compact",
                          "--predicate", f'process == "installd" OR eventMessage CONTAINS "{bundle}"'],
         "install-failure-simulator.log"),
    )
    for name, command, filename in probes:
        try:
            with observe_simulator_stage(trace, name):
                detail = run(command, output / filename, 8)
                if name == "containerAfterFailure":
                    trace[name]["readableContainer"] = bool(detail and Path(detail).is_absolute()
                                                            and Path(detail).is_dir())
        except (OSError, RuntimeError, subprocess.SubprocessError) as error:
            print(f"Install failure probe {name}: {error}", flush=True)


def audit(scratch, output, transport_only, result, *,
          allow_unrecorded_transport=False, host_mode=None, isolated_stock_app=False, fresh_stock_simulator=False,
          require_preprovisioned_stock_simulator=False, stock_xctest_install=False):
    env = dict(os.environ, NO_PROXY="127.0.0.1,localhost", no_proxy="127.0.0.1,localhost")
    env.pop("APPIUM_HOME", None)
    run(["xcodebuild", "-version"], output / "xcode.log", 15)
    token = uuid4()
    name = f"Carousel contacts {token}"
    bundle_role = "carousel-stock" if isolated_stock_app else "carousel"
    bundle = f"{BUNDLE}.{bundle_role}-{token.hex}"
    host = None
    app = None
    stock_project = None
    runner_bundle = f"{bundle}.uitests.xctrunner"
    if isolated_stock_app:
        result["isolatedStockApp"] = {"bundleId": bundle, "build": "unverified", "install": "unverified"}
    if host_mode:
        result["stockCalibration"] = "unverified"
        # Compile before CoreSimulator boots so SDK discovery does not contend with migration.
        host = HostContacts.build(scratch, output, run)
        if isolated_stock_app:
            result["isolatedStockApp"]["build"] = "started"
        if stock_xctest_install:
            stock_project = prepare_stock_xctest(scratch, output, bundle)
            result["isolatedStockApp"].update(build="staged", installer="xctest")
        else:
            app = build_app(scratch, output, bundle, sdk_timeout=45, isolated_stock=isolated_stock_app)
            if isolated_stock_app:
                result["isolatedStockApp"].update(
                    build="passed", executableBytes=(app / "CarouselStockContacts").stat().st_size,
                )
    trace = None
    if fresh_stock_simulator:
        trace = result["simulatorTrace"] = {}
        result["simulator"] = {"requested": "fresh", "ownership": "created"}
    elif require_preprovisioned_stock_simulator:
        trace = result["simulatorTrace"] = {}
        result["simulator"] = {"requested": "preprovisioned"}
    with observe_simulator_stage(trace if require_preprovisioned_stock_simulator else None, "selectProvisioned"):
        device = None if fresh_stock_simulator else provisioned_device(output)
        if require_preprovisioned_stock_simulator and device is None:
            raise RuntimeError(f"No available preprovisioned simulator matches {DEVICE} on {RUNTIME}; see devices.json")
    owned = device is None
    installed_bundle = None
    try:
        if owned:
            with observe_simulator_stage(trace, "create"):
                device = create_device(name, output)
        result.setdefault("simulator", {}).update(udid=device, ownership="created" if owned else "provisioned")
        print(f"Simulator {device} ({result['simulator']['ownership']})", flush=True)
        with observe_simulator_stage(trace, "boot"):
            run([*SIMCTL, "bootstatus", device, "-b"], output / "boot-ready.log", 180)
        result["simulator"]["bootStatus"] = "ready"
        if stock_xctest_install:
            installed_bundle = bundle
            handoff = calibrate_stock_with_xctest(stock_project, host, device, bundle, runner_bundle, output, result)
            result["stockCalibration"] = {"status": "passed", "handoffMilliseconds": handoff}
            print(f"PASS: stock UIKit received three independent lifetimes ({handoff:.1f} ms handoff)", flush=True)
            return
        if app is None:
            install_appium(scratch, output, env)
            app = build_app(scratch, output, bundle)
        installed_bundle = bundle
        if isolated_stock_app:
            result["isolatedStockApp"]["install"] = "requested"
        try:
            with observe_simulator_stage(trace, "install"):
                run([*SIMCTL, "install", device, app], output / "install.log", 60)
        except (OSError, RuntimeError, subprocess.SubprocessError):
            if trace is not None:
                capture_failed_install(device, bundle, output, trace)
            raise
        if isolated_stock_app:
            result["isolatedStockApp"]["install"] = "passed"
        with observe_simulator_stage(trace, "verifyContainer"):
            container = Path(run([*SIMCTL, "get_app_container", device, bundle, "data"], output / "container.log", 12))
            if not container.is_absolute() or not container.is_dir():
                raise RuntimeError("The installed Carousel audit app has no data container; see container.log")
        result["auditApp"] = {"bundleId": bundle, "containerVerified": True}
        if host is not None:
            handoff, termination_failure = calibrate_host_contacts(host, device, bundle, container, output)
            result["stockCalibration"] = {"status": "passed", "handoffMilliseconds": handoff}
            result["stockCleanup"] = ({"status": "failed", "detail": termination_failure}
                                      if termination_failure else {"status": "passed"})
            print(f"PASS: stock UIKit received three independent lifetimes ({handoff:.1f} ms handoff)", flush=True)
            if host_mode == "stock":
                return
            if termination_failure:
                raise RuntimeError(f"Stock UIKit calibration passed but the audit app did not terminate: {termination_failure}")
            install_appium(scratch, output, env)
        wda = result["webdriverAgent"] = {"build": "started", "session": "unverified"}
        derived = build_wda(scratch, output, env, device)
        wda["build"] = "passed"
        appium_port, wda_port, mjpeg_port = loopback_ports()
        command = [scratch / "node_modules" / ".bin" / "appium", "--address", "127.0.0.1", "--port", str(appium_port),
                   "--use-drivers", "xcuitest", "--log-no-colors"]
        with background(command, output / "appium.log", cwd=scratch, env=env) as server:
            def ready():
                if server.poll() is not None:
                    raise RuntimeError("Appium exited before initial status; see appium.log")
                try:
                    return request(appium_port, "GET", "/status", timeout=2).get("ready")
                except ConnectionRefusedError:
                    return False

            wait_for(ready, 30, "Appium loopback status")
            capabilities = {
                "platformName": "iOS", "appium:platformVersion": IOS_VERSION,
                "appium:automationName": "XCUITest", "appium:udid": device,
                "appium:bundleId": bundle, "appium:noReset": True, "appium:forceAppLaunch": True,
                "appium:processArguments": {"args": ["--carousel-interaction", "--carousel-contact-audit"]},
                "appium:wdaBindingIP": "127.0.0.1", "appium:wdaLocalPort": wda_port, "appium:wdaRemotePort": wda_port,
                "appium:mjpegServerPort": mjpeg_port, "appium:usePrebuiltWDA": True, "appium:derivedDataPath": str(derived),
                "appium:waitForIdleTimeout": 2, "appium:wdaLaunchTimeout": WDA_LAUNCH_TIMEOUT_MS,
                "appium:wdaStartupRetries": 1, "appium:showXcodeLog": True,
            }
            wda["session"] = "requested"
            try:
                session = request(appium_port, "POST", "/session", timeout=APPIUM_SESSION_TIMEOUT_SECONDS,
                                  body={"capabilities": {"alwaysMatch": capabilities}})["sessionId"]
            except TimeoutError as error:
                wda["session"] = "timed-out"
                raise RuntimeError("The single Appium session request timed out after the pinned WDA build. "
                                   "See appium.log for simulator startup or test-without-building.") from error
            wda["session"] = "created"
            try:
                verify_loopback({"Appium": appium_port, "WDA": wda_port, "MJPEG": mjpeg_port}, output / "listeners.log")
                perform_session(appium_port, session, device, container, output, transport_only, result,
                                allow_unrecorded_transport=allow_unrecorded_transport, host=host)
            finally:
                try:
                    request(appium_port, "DELETE", f"/session/{session}", timeout=12)
                except (OSError, RuntimeError, ValueError) as error:
                    print(f"Session cleanup: {error}", flush=True)
    finally:
        if stock_xctest_install and installed_bundle:
            try:
                run([*SIMCTL, "uninstall", device, runner_bundle], output / "uninstall-xctrunner.log", 12)
            except (OSError, RuntimeError, subprocess.SubprocessError) as error:
                print(f"Stock test runner cleanup: {error}", flush=True)
        clean_device(device, name, owned, installed_bundle, output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="New artifact directory")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--transport-only", action="store_true", help="Verify native contact delivery without recording")
    mode.add_argument("--allow-unrecorded-transport", action="store_true",
                      help="If recording cannot start, verify native transport and report visual proof as inconclusive")
    parser.add_argument("--host-hid", choices=("stock", "carousel"),
                        help="Calibrate the experimental macOS host digitizer on stock UIKit, then optionally verify Carousel")
    parser.add_argument("--isolated-stock-app", action="store_true",
                        help="Build the same UIKit contact observer without the SwiftUI catalog; requires --host-hid stock")
    simulator = parser.add_mutually_exclusive_group()
    simulator.add_argument("--fresh-stock-simulator", action="store_true",
                           help="Use a newly created iPhone simulator; requires --isolated-stock-app")
    simulator.add_argument("--require-preprovisioned-stock-simulator", action="store_true",
                           help="Use an existing matching iPhone simulator; requires --isolated-stock-app")
    parser.add_argument("--stock-xctest-install", action="store_true",
                        help="Use XcodeGen and XCTest to install and launch the isolated stock calibration on a borrowed simulator")
    args = parser.parse_args()
    if args.fresh_stock_simulator and not args.isolated_stock_app:
        parser.error("--fresh-stock-simulator requires --isolated-stock-app")
    if args.require_preprovisioned_stock_simulator and not args.isolated_stock_app:
        parser.error("--require-preprovisioned-stock-simulator requires --isolated-stock-app")
    if args.isolated_stock_app and args.host_hid != "stock":
        parser.error("--isolated-stock-app requires --host-hid stock")
    if args.stock_xctest_install and not (args.isolated_stock_app and args.require_preprovisioned_stock_simulator):
        parser.error("--stock-xctest-install requires --isolated-stock-app and --require-preprovisioned-stock-simulator")
    if platform.system() != "Darwin":
        parser.error("This runner requires an Apple host")
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    skipped = args.transport_only or args.host_hid == "stock"
    result = {"transport": "skipped" if args.host_hid == "stock" else "unverified",
              "visual": "skipped" if skipped else "unverified"}

    def interrupt(_signum, _frame):
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, interrupt)
    try:
        with tempfile.TemporaryDirectory(prefix="carousel-contacts-") as temp:
            audit(Path(temp), output, args.transport_only, result,
                  allow_unrecorded_transport=args.allow_unrecorded_transport, host_mode=args.host_hid,
                  isolated_stock_app=args.isolated_stock_app, fresh_stock_simulator=args.fresh_stock_simulator,
                  require_preprovisioned_stock_simulator=args.require_preprovisioned_stock_simulator,
                  stock_xctest_install=args.stock_xctest_install)
    except StockXCTestUnavailable as error:
        result["error"] = str(error)
        print(f"INCONCLUSIVE: {error}", flush=True)
        return 2
    except (AssertionError, IndexError, KeyError, OSError, RuntimeError, ValueError, subprocess.SubprocessError) as error:
        result["error"] = str(error)
        print(f"FAIL: {error}", flush=True)
        return 1
    except KeyboardInterrupt:
        result["error"] = "interrupted"
        return 130
    finally:
        save(output / "result.json", result)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
