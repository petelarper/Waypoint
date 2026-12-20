#!/usr/bin/env python3
"""Waypoint: iPhone location simulator, screenshot and screen viewer for macOS."""
import atexit, io, json, os, shlex, shutil, signal, subprocess, ssl, sys, threading, time, webbrowser, zipfile
import urllib.request
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

FROZEN = getattr(sys, "frozen", False)
HERE = Path(__file__).resolve().parent   # the app itself, or an installed update
BUNDLE = Path(getattr(sys, "_MEIPASS", HERE))


import device

DATA = Path(os.environ.get("WAYPOINT_DATA", str(Path.home() / "Library" / "Application Support" / "Waypoint")))
DATA.mkdir(parents=True, exist_ok=True)
SETTINGS = DATA / "settings.json"
UDID = os.environ.get("PMD3_UDID", "")
TUNNEL_URL = "http://127.0.0.1:49151"
REPO = "petelarper/Waypoint"
VERSION_URL = os.environ.get("WAYPOINT_VERSION_URL", "https://raw.githubusercontent.com/%s/main/version.txt" % REPO)
ZIP_URL = os.environ.get("WAYPOINT_ZIP_URL", "https://github.com/%s/archive/refs/heads/main.zip" % REPO)
CDN = "https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/"
NO_PROXY = urllib.request.build_opener(urllib.request.ProxyHandler({}))

lock = threading.Lock()
mount_error = ""
mounted = False
ready = None       # newer version installed, used from the next launch
window = None    # native window, when there is one
started_tunnel = False
port = int(os.environ.get("PORT", "8765"))


def pmd():
    if os.environ.get("PMD3_BIN"):
        return [os.environ["PMD3_BIN"]]
    if FROZEN:
        return [sys.executable, "--pmd"]
    return [sys.executable, "-m", "pymobiledevice3"]


def child_env():
    return dict(os.environ, PYTHONUNBUFFERED="1", PYINSTALLER_RESET_ENVIRONMENT="1")


def run(args, timeout):
    return subprocess.run(pmd() + args, stdin=subprocess.DEVNULL, capture_output=True,
                          text=True, timeout=timeout, env=child_env())


# ---- tunnel and phone ----

def tunnels():
    """Devices known to the tunnel service, or None if it is not running."""
    try:
        with NO_PROXY.open(TUNNEL_URL + "/", timeout=2) as r:
            return json.load(r)
    except Exception:
        return None


def stop_tunnel():
    """Ask a running tunnel service to quit (no password needed)."""
    try:
        NO_PROXY.open(TUNNEL_URL + "/shutdown", timeout=3).close()
    except Exception:
        pass
    for _ in range(20):
        if tunnels() is None:
            return True
        time.sleep(0.25)
    return False


def start_tunnel():
    """Start the tunnel service with the standard macOS password prompt."""
    global started_tunnel
    cmd = " ".join(shlex.quote(a) for a in pmd() + ["remote", "tunneld"])
    shell = "PYINSTALLER_RESET_ENVIRONMENT=1 %s </dev/null >/var/log/waypoint-tunnel.log 2>&1 &" % cmd
    script = 'do shell script "%s" with prompt "Waypoint needs your password to connect to your iPhone." ' \
             'with administrator privileges' % shell.replace("\\", "\\\\").replace('"', '\\"')
    if subprocess.run(["osascript", "-e", script], capture_output=True).returncode == 0:
        started_tunnel = True


def restart_tunnel():
    """Replace whatever tunnel is running, so a stale one is never reused."""
    if sys.platform != "darwin" and not os.environ.get("PMD3_BIN"):
        return
    with tunnel_lock:
        if tunnels() is None or stop_tunnel():
            start_tunnel()


tunnel_lock = threading.Lock()


def find_phone():
    mount()
    return device.pick_tunnel(tunnels(), UDID)


def mount():
    """Make sure the developer disk image is mounted. Runs before each new connection."""
    global mounted, mount_error
    if device.pick_tunnel(tunnels(), UDID):
        r = run(["mounter", "auto-mount"], 180)
        mounted, mount_error = r.returncode == 0, (r.stderr or r.stdout)[-600:]


phone = device.Device(find_phone)


def point(p):
    lat, lon = float(p[0]), float(p[1])
    if not (-90 <= lat <= 90 and -180 <= lon <= 180):
        raise ValueError("Coordinates are out of range")
    return lat, lon


def explain(e):
    text = str(e) or type(e).__name__
    if not mounted and mount_error:
        text += "\nDeveloper image: " + mount_error
    return text


# ---- settings, screenshots ----

def load():
    s = {"folder": str(Path.home() / "Downloads"), "places": []}
    try:
        s.update(json.loads(SETTINGS.read_text()))
    except (OSError, ValueError):
        pass
    return s


def save(s):
    tmp = SETTINGS.with_suffix(".tmp")
    tmp.write_text(json.dumps(s, indent=1))
    tmp.replace(SETTINGS)


def choose_folder():
    """Show the macOS folder picker; returns None if cancelled."""
    if window:
        import webview
        kind = webview.FileDialog.FOLDER if hasattr(webview, "FileDialog") else webview.FOLDER_DIALOG
        picked = window.create_file_dialog(kind, directory=load()["folder"])
        return picked[0] if picked else None
    r = subprocess.run(["osascript", "-e", 'POSIX path of (choose folder with prompt "Save screenshots to")'],
                       capture_output=True, text=True)
    return r.stdout.strip() if r.returncode == 0 else None


def screenshot():
    folder = Path(load()["folder"])
    if not folder.is_dir():
        raise RuntimeError("The save folder no longer exists. Choose another one.")
    data = phone.grab()
    path = folder / datetime.now().strftime("Waypoint %Y-%m-%d at %H.%M.%S.%f.png")
    path.write_bytes(data)
    return str(path)


# ---- iPhone app (Waypoint Go) ----
# Waypoint Go runs on the iPhone by itself. It is installed once over USB, signed with the
# user's own Apple ID by plumesign (github.com/claration/Impactor, MIT), and then this Mac
# copies in the pairing file and developer image it needs. Both downloads are built from
# pinned sources by .github/workflows/companion.yml and published to the "companion" release.

COMPANION_URL = os.environ.get("WAYPOINT_COMPANION_URL",
                               "https://github.com/%s/releases/download/companion/" % REPO)
COMPANION_ID = "local.waypoint.go"   # a free Apple ID adds ".<team id>" when it signs
COMPANION = DATA / "companion"
SIGNED_DAYS = 7                      # how long a free Apple ID's signature lasts
companion = {"state": "idle", "step": "", "error": "", "need": "", "installed": None}
companion_lock = threading.Lock()
companion_code = []                  # the 2FA code, handed from the window to the sign-in
plume_fresh = False                  # plumesign downloaded since this launch
idevice_tools_fresh = [False]        # idevice-tools downloaded since this launch


def companion_status():
    s = load()
    signed = s.get("companion_signed")
    return dict(companion, account=apple_id(), signed=signed,
                expires=signed + SIGNED_DAYS * 86400 if signed else None)


def apple_id():
    """The Apple ID plumesign is signed in with, if any."""
    try:
        return json.loads((COMPANION / "PlumeImpactor" / "accounts.json").read_text()).get("selected_account")
    except (OSError, ValueError, AttributeError):
        return None


def companion_task(work, *args):
    """Run one install or sign-in at a time, reporting progress through companion."""
    if not companion_lock.acquire(blocking=False):
        raise RuntimeError("Waypoint is already busy with the iPhone app")

    def go():
        try:
            companion.update(state="working", error="", need="", step="")
            work(*args)
            companion.update(state="done", step="")
        except Exception as e:
            companion.update(state="error", error=str(e) or type(e).__name__, need="", step="")
        finally:
            companion_lock.release()
    threading.Thread(target=go, daemon=True).start()


def fetch_companion(name, executable=False):
    COMPANION.mkdir(parents=True, exist_ok=True)
    data = download(COMPANION_URL + name, limit=150000000, timeout=180)
    path = COMPANION / name
    tmp = path.with_suffix(".part")
    tmp.write_bytes(data)
    if executable:
        tmp.chmod(0o755)
    tmp.replace(path)
    return path


def plume(args, password=None, failed="Signing failed"):
    """Run plumesign, answering its password and two-factor prompts. Returns its output."""
    global plume_fresh
    tool = COMPANION / "plumesign-macos-arm64"
    if not plume_fresh or not tool.is_file():
        # once per launch, so fixes to plumesign reach installed apps
        try:
            tool = fetch_companion("plumesign-macos-arm64", executable=True)
            plume_fresh = True
        except Exception:
            if not tool.is_file():
                raise
    env = dict(child_env(), XDG_CONFIG_HOME=str(COMPANION), RUST_LOG="info", NO_COLOR="1")
    p = subprocess.Popen([str(tool)] + args, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         stderr=subprocess.STDOUT, text=True, bufsize=1, env=env)
    lines = []
    try:
        if password is not None:
            p.stdin.write(password + "\n")
            p.stdin.flush()
        for line in p.stdout:
            lines.append(line.rstrip())
            low = line.lower()
            if "2fa" in low or "code sent" in low or "enter the code" in low:
                companion_code.clear()
                companion.update(need="code", step="Enter the code Apple sent to your devices")
                for _ in range(600):   # five minutes
                    if companion_code:
                        break
                    time.sleep(0.5)
                if not companion_code:
                    p.kill()
                    raise RuntimeError("No code was entered, so the sign-in stopped")
                companion.update(need="", step="Checking the code…")
                p.stdin.write(companion_code.pop() + "\n")
                p.stdin.flush()
            elif "installation progress" in low or "installing to device" in low:
                companion.update(step="Installing on the iPhone…")
            elif "registering" in low:
                companion.update(step="Registering the iPhone with your Apple ID…")
        p.wait(timeout=600)
    finally:
        if p.poll() is None:
            p.kill()
    if p.returncode != 0:
        detail = "\n".join(l for l in lines[-6:] if l.strip())
        raise RuntimeError(failed + ":\n" + detail)
    return lines


def companion_login(email, password):
    companion.update(step="Signing in to Apple…")
    plume(["account", "login", "-u", email], password=password, failed="Apple sign-in failed")


def companion_logout():
    plume(["account", "logout"])


def usb_phone():
    """UDID of the iPhone plugged in by USB (installing needs a cable)."""
    async def find():
        from pymobiledevice3.usbmux import list_devices
        found = [d for d in await list_devices() if d.connection_type == "USB"]
        return [d.serial for d in found]
    try:
        serials = asyncio_run(find(), 15)
    except Exception as e:
        print("Could not list USB devices:", e)
        serials = []
    if UDID and UDID in serials:
        return UDID
    if not serials:
        raise RuntimeError("Plug the iPhone into this Mac with a cable, unlock it and tap Trust.")
    return serials[0]


def asyncio_run(coro, timeout=600):
    import asyncio
    return asyncio.run_coroutine_threadsafe(coro, device._loop).result(timeout)


def developer_image_files():
    """The personalised developer disk image that Waypoint mounts, for the iPhone to keep a copy."""
    try:
        from pymobiledevice3.services.mobile_image_mounter import fetch_personalized_ddi
        image, manifest, trustcache = fetch_personalized_ddi()
    except ImportError:
        folder = Path.home() / ".pymobiledevice3" / "Xcode_iOS_DDI_Personalized"
        image, manifest, trustcache = (folder / "Image.dmg", folder / "BuildManifest.plist",
                                       folder / "Image.trustcache")
    return {"Image.dmg": image, "BuildManifest.plist": manifest, "Image.trustcache": trustcache}


async def _companion_app(lockdown):
    from pymobiledevice3.services.installation_proxy import InstallationProxyService
    async with InstallationProxyService(lockdown=lockdown) as proxy:
        apps = await proxy.get_apps(application_type="User")
    found = [(app.get("CFBundleShortVersionString", ""), bundle) for bundle, app in apps.items()
             if bundle == COMPANION_ID or bundle.startswith(COMPANION_ID + ".")]
    return found[0][1] if found else None


def remote_pairing_file(udid):
    """A remote pairing file for Waypoint Go, made over USB by idevice-tools (MIT, built by the
    companion workflow). Recent iOS refuses the older lockdown pairing over the app's loopback
    VPN, so the app opens Apple's remote pairing tunnel with this instead. Returns its bytes."""
    import tempfile
    tool = COMPANION / "idevice-tools-macos-arm64"
    if not idevice_tools_fresh[0] or not tool.is_file():
        try:
            tool = fetch_companion("idevice-tools-macos-arm64", executable=True)
            idevice_tools_fresh[0] = True
        except Exception:
            if not tool.is_file():
                raise
    with tempfile.TemporaryDirectory() as folder:
        out = Path(folder) / "rpPairingFile.plist"
        p = subprocess.run([str(tool), "--udid", udid, "rppairing", "pair", "WaypointGo", str(out)],
                           capture_output=True, text=True, timeout=120, env=child_env())
        log = (p.stdout + p.stderr).strip()
        if "Paired!" not in log or not out.is_file():
            lines = [l for l in log.splitlines() if l.strip() and "Connecting" not in l][-3:]
            raise RuntimeError("Pairing Waypoint Go with the iPhone failed. Unlock the iPhone, tap Trust if it asks, "
                               "and try again." + ("\n" + "\n".join(lines) if lines else ""))
        return out.read_bytes()


async def _send_to_phone(udid, remote_pairing=None):
    """Copy the pairing files and developer image into Waypoint Go's Documents folder."""
    import plistlib
    from pymobiledevice3.lockdown import create_using_usbmux
    from pymobiledevice3.services.house_arrest import HouseArrestService
    lockdown = await create_using_usbmux(serial=udid)
    try:
        bundle = await _companion_app(lockdown)
        if not bundle:
            raise RuntimeError("Waypoint Go is not on the iPhone. Press Install on iPhone.")
        record = dict(lockdown.pair_record or {})
        if not record.get("HostPrivateKey"):
            raise RuntimeError("This Mac has no pairing record for the iPhone. Unplug it, plug it in and tap Trust.")
        record["UDID"] = udid
        # The app reaches the iPhone over a network connection, which needs this switched on.
        try:
            await lockdown.set_value(True, domain="com.apple.mobile.wireless_lockdown", key="EnableWifiDebugging")
        except Exception as e:
            print("Could not enable network debugging:", e)
        async with await HouseArrestService.create(lockdown, bundle, documents_only=True) as afc:
            await afc.set_file_contents("/Documents/pairingFile.plist", plistlib.dumps(record))
            if remote_pairing:
                await afc.set_file_contents("/Documents/rpPairingFile.plist", remote_pairing)
            await _send_signing_session(afc)
            try:
                files = developer_image_files()
            except Exception as e:
                print("No developer image to copy:", e)
                files = {}
            if files and all(Path(p).is_file() for p in files.values()):
                companion.update(step="Copying the developer image…")
                await afc.makedirs("/Documents/DDI")
                for name, path in files.items():
                    await afc.set_file_contents("/Documents/DDI/" + name, Path(path).read_bytes())
        return bundle
    finally:
        await lockdown.close()


async def _send_signing_session(afc):
    """Copy plumesign's Apple ID session (tokens, signing key, anisette state, not the password)
    so Waypoint Go can renew and update itself on the iPhone with the same certificate."""
    folder = COMPANION / "PlumeImpactor"
    if not (folder / "accounts.json").is_file():
        return
    for path in sorted(folder.rglob("*")):
        if not path.is_file() or path.stat().st_size > 5_000_000:
            continue
        remote = "/Documents/.signing/" + path.relative_to(folder).as_posix()
        try:
            await afc.makedirs(remote.rsplit("/", 1)[0])
            await afc.set_file_contents(remote, path.read_bytes())
        except Exception as e:
            print("Could not copy", path.name, "to Waypoint Go:", e)


async def _check_installed(udid):
    from pymobiledevice3.lockdown import create_using_usbmux
    lockdown = await create_using_usbmux(serial=udid)
    try:
        return await _companion_app(lockdown)
    finally:
        await lockdown.close()


def companion_check():
    try:
        companion["installed"] = bool(asyncio_run(_check_installed(usb_phone()), 30))
    except Exception:
        companion["installed"] = None   # unknown: no cable


def companion_install():
    udid = usb_phone()
    if not apple_id():
        raise RuntimeError("Sign in with your Apple ID first")
    companion.update(step="Downloading Waypoint Go…")
    ipa = fetch_companion("WaypointGo.ipa")
    companion.update(step="Signing with your Apple ID…")
    plume(["sign", "--package", str(ipa), "--apple-id", "--register-and-install", "--udid", udid])
    s = load()
    s["companion_signed"] = time.time()
    save(s)
    companion.update(installed=True)
    companion_send(udid)


def companion_send(udid=None):
    udid = udid or usb_phone()
    companion.update(step="Pairing Waypoint Go with the iPhone (tap Trust if it asks)…")
    remote_pairing = remote_pairing_file(udid)
    companion.update(step="Copying the pairing file…")
    asyncio_run(_send_to_phone(udid, remote_pairing))


def companion_action(path, body):
    if path == "/companion/login":
        companion_task(companion_login, str(body["email"]).strip(), str(body["password"]))
    elif path == "/companion/code":
        companion_code[:] = [str(body["code"]).strip()]
    elif path == "/companion/install":
        companion_task(companion_install)
    elif path == "/companion/send":
        companion_task(companion_send)
    elif path == "/companion/logout":
        companion_task(companion_logout)
    elif path == "/companion/check":
        companion_check()
    else:
        raise ValueError("Unknown request")


def action(path, body):
    if path == "/set":
        phone.set_point(point(body["point"]))
    elif path == "/route":
        phone.start_route([point(p) for p in body["points"]], float(body["speed"]), int(body.get("laps", 1)))
    elif path in ("/pause", "/resume"):
        phone.pause(path == "/pause")
    elif path == "/speed":
        phone.set_speed(float(body["speed"]))
    elif path == "/clear":
        phone.clear()
    elif path == "/reconnect":
        phone.reset()
        restart_tunnel()
    elif path == "/folder":
        picked = choose_folder()
        if picked:
            s = load()
            s["folder"] = picked.rstrip("/") or "/"
            save(s)
    elif path == "/places":
        s = load()
        s["places"].append({"name": str(body["name"])[:60], "point": point(body["point"])})
        save(s)
    elif path == "/places/delete":
        s = load()
        del s["places"][int(body["index"])]
        save(s)
    else:
        return False
    return True


# ---- updates ----

UPDATE_FILES = ("version.txt", "app.py", "device.py", "web/index.html")


def version_of(text):
    return tuple(int(n) for n in text.strip().split("."))


VERSION = (HERE / "version.txt").read_text().strip()


def install_update(data):
    """Unpack a Waypoint zip. Only the known files are read, to fixed locations."""
    try:
        with zipfile.ZipFile(io.BytesIO(data)) as z:
            # the folder is Waypoint/ in a zip from chat and Waypoint-main/ from GitHub
            tops = [n[:-len("version.txt")] for n in z.namelist()
                    if n.endswith("/version.txt") and n.count("/") == 1]
            if len(tops) != 1:
                raise KeyError("version.txt")
            files = {}
            for name in UPDATE_FILES:
                info = z.getinfo(tops[0] + name)
                if info.file_size > 2000000:
                    raise ValueError("That file is too large to be a Waypoint update")
                files[name] = z.read(info)
    except (zipfile.BadZipFile, KeyError):
        raise ValueError("That is not a Waypoint update zip")
    new = files["version.txt"].decode().strip()
    if version_of(new) <= version_of(VERSION):
        raise ValueError("That zip is version %s. You already have %s." % (new, VERSION))
    for name in ("app.py", "device.py"):
        compile(files[name], name, "exec")  # refuse a damaged download
    staging, target = DATA / "update.new", DATA / "update"
    shutil.rmtree(staging, ignore_errors=True)
    for name, content in files.items():
        path = staging / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content)
    shutil.rmtree(target, ignore_errors=True)
    staging.rename(target)
    return new


def download(url, limit=5000000, timeout=20):
    context = None
    try:
        import certifi  # the packaged app has no system certificates of its own
        context = ssl.create_default_context(cafile=certifi.where())
    except ImportError:
        pass
    with urllib.request.urlopen(url, timeout=timeout, context=context) as r:
        data = r.read(limit + 1)
    if len(data) > limit:
        raise ValueError("The download is too large to be a Waypoint update")
    return data


def saved_version(folder):
    try:
        return version_of((DATA / folder / "version.txt").read_text())
    except (OSError, ValueError):
        return ()


def auto_update():
    """Install a newer version from GitHub, if there is one. Returns True if it did."""
    global ready
    try:
        latest = version_of(download(VERSION_URL, 100, timeout=4).decode())
        # skip versions already installed, and ones that failed to start
        if latest <= max(version_of(VERSION), saved_version("update"), saved_version("update-broken")):
            return False
        ready = install_update(download(ZIP_URL))
        return True
    except Exception as e:  # offline, or a bad upload
        print("Update check failed:", e)
        return False


def restart():
    """Start again in the same process, so the launcher loads the new version."""
    os.environ["PYINSTALLER_RESET_ENVIRONMENT"] = "1"
    launcher = [] if FROZEN else [sys.modules["__main__"].__file__]
    sys.stdout.flush()
    os.execv(sys.executable, [sys.executable] + launcher)


def watch_for_updates():
    while True:
        time.sleep(6 * 3600)
        auto_update()


# ---- web server ----

class Handler(BaseHTTPRequestHandler):
    def reply(self, code, body, kind="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def local(self):
        return self.headers.get("Host") in ("127.0.0.1:%d" % port, "localhost:%d" % port)

    def trusted(self):
        # Other websites cannot send this header, so they cannot drive your phone.
        return self.headers.get("X-Waypoint") == "1"

    def do_GET(self):
        if not self.local():
            return self.reply(403, {"error": "forbidden"})
        if self.path == "/":
            return self.reply(200, (HERE / "web" / "index.html").read_bytes(), "text/html; charset=utf-8")
        if self.path in ("/vendor/leaflet.js", "/vendor/leaflet.css"):
            name = self.path.rsplit("/", 1)[1]
            local = BUNDLE / "web" / "vendor" / name
            if local.is_file():
                return self.reply(200, local.read_bytes(), "text/css" if name.endswith("css") else "text/javascript")
            self.send_response(302)
            self.send_header("Location", CDN + name.replace(".", ".min.", 1))
            return self.end_headers()
        if not self.trusted():
            return self.reply(403, {"error": "forbidden"})
        try:
            if self.path == "/status":
                found = device.pick_tunnel(tunnels(), UDID)
                s = load()
                return self.reply(200, dict(phone.status(), version=VERSION, ready=ready, folder=s["folder"], places=s["places"],
                                            phone=None if not found else "wifi" if found["wifi"] else "usb"))
            if self.path == "/device":
                found = device.pick_tunnel(tunnels(), UDID)
                if not found:
                    raise RuntimeError("No iPhone found")
                return self.reply(200, phone.info(found["udid"]))
            if self.path == "/screen":
                return self.reply(200, phone.grab(), "image/png")
            if self.path == "/companion":
                return self.reply(200, companion_status())
        except Exception as e:
            return self.reply(500, {"error": explain(e)})
        self.reply(404, {"error": "not found"})

    def do_POST(self):
        if not self.local() or not self.trusted():
            return self.reply(403, {"error": "forbidden"})
        try:
            length = int(self.headers.get("Content-Length", 0))
            if length > 5000000:
                raise ValueError("That file is too large")
            raw = self.rfile.read(length)
            if self.path == "/update":
                return self.reply(200, {"version": install_update(raw)})
            body = json.loads(raw or b"{}")
            if self.path == "/screenshot":
                return self.reply(200, {"path": screenshot()})
            if self.path.startswith("/companion/"):
                companion_action(self.path, body)
            elif self.path in ("/pause", "/resume", "/speed"):
                action(self.path, body)
            else:
                with lock:
                    if not action(self.path, body):
                        return self.reply(404, {"error": "not found"})
            self.reply(200, {})
        except Exception as e:
            self.reply(500, {"error": explain(e)})

    def log_message(self, *args):
        pass


def shutdown():
    global started_tunnel
    if phone.holding():
        try:
            phone.clear()
        except Exception as e:
            print("Could not restore location (restart the iPhone to reset it):", e)
    if started_tunnel:
        started_tunnel = False
        stop_tunnel()


def selftest():
    """Used by the build script to check that everything got packaged."""
    import webview  # noqa: F401
    from pymobiledevice3.services.dvt.instruments.dvt_provider import DvtProvider  # noqa: F401
    from pymobiledevice3.lockdown import create_using_usbmux  # noqa: F401
    from pymobiledevice3.services.dvt.instruments.screenshot import Screenshot  # noqa: F401
    from pymobiledevice3.services.dvt.instruments.location_simulation import LocationSimulation  # noqa: F401
    from pymobiledevice3.remote.remote_service_discovery import RemoteServiceDiscoveryService  # noqa: F401
    assert (HERE / "web" / "index.html").is_file() and (BUNDLE / "web" / "vendor" / "leaflet.js").is_file()
    for args in (["remote", "tunneld", "--help"], ["mounter", "auto-mount", "--help"],
                 ["developer", "dvt", "simulate-location", "set", "--help"]):
        r = run(args, 120)
        assert r.returncode == 0, (args, r.stderr[-800:])
    (DATA / "selftest.ok").write_text("ok")


def main():
    global port, window
    if "--selftest" in sys.argv:
        return selftest()
    if FROZEN:
        sys.stdout = sys.stderr = open(DATA / "waypoint.log", "a", buffering=1)
    if auto_update():  # before the window opens, so the new version is what appears
        restart()
    try:
        server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    except OSError:
        server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    port = server.server_address[1]
    atexit.register(shutdown)
    signal.signal(signal.SIGTERM, lambda *a: sys.exit(0))
    url = "http://127.0.0.1:%d" % port
    threading.Thread(target=watch_for_updates, daemon=True).start()
    threading.Thread(target=restart_tunnel, daemon=True).start()
    try:
        if os.environ.get("NO_WINDOW"):
            raise ImportError
        import webview
    except ImportError:
        print("Waypoint running at", url, "- press Ctrl+C to quit")
        if not os.environ.get("NO_BROWSER"):
            threading.Timer(0.5, webbrowser.open, [url]).start()
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass
        finally:
            shutdown()  # while Python can still do network work
        return
    threading.Thread(target=server.serve_forever, daemon=True).start()
    window = webview.create_window("Waypoint", url, width=1240, height=800, min_size=(940, 620))
    webview.start()
    shutdown()


if __name__ == "__main__":
    main()
