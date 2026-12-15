"""Starts Waypoint, using an installed update if it is newer than this copy.

This file is only replaced by rebuilding the app. The administrator-level
tunnel (--pmd) always runs from the app itself, never from an update.
"""
import importlib.util, os, shutil, sys
from pathlib import Path

BUNDLE = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parent))
DATA = Path(os.environ.get("WAYPOINT_DATA", str(Path.home() / "Library" / "Application Support" / "Waypoint")))
UPDATE = DATA / "update"


def version(folder):
    try:
        return tuple(int(n) for n in (folder / "version.txt").read_text().strip().split("."))
    except (OSError, ValueError):
        return ()


def run_pmd(args):
    """Helper mode: the packaged app re-runs itself to act as the pymobiledevice3 command."""
    for fd, name in ((1, "stdout"), (2, "stderr")):
        if getattr(sys, name) is None:
            try:
                setattr(sys, name, os.fdopen(fd, "w"))
            except OSError:
                setattr(sys, name, open(os.devnull, "w"))
    from pymobiledevice3.__main__ import main as pmd_main
    sys.argv = ["pymobiledevice3"] + args
    pmd_main()


def load(folder):
    for name in ("device", "app"):
        spec = importlib.util.spec_from_file_location(name, str(folder / (name + ".py")))
        module = importlib.util.module_from_spec(spec)
        sys.modules[name] = module
        spec.loader.exec_module(module)
    return sys.modules["app"]


def discard():
    """Set a broken update aside so the app's own copy runs."""
    bad = DATA / "update-broken"
    shutil.rmtree(bad, ignore_errors=True)
    UPDATE.rename(bad)


def main():
    if sys.argv[1:2] == ["--pmd"]:
        return run_pmd(sys.argv[2:])
    app = None
    if "--selftest" not in sys.argv and version(UPDATE) > version(BUNDLE):
        try:
            app = load(UPDATE)
        except Exception as e:
            print("The installed update could not start:", e)
            discard()
            sys.modules.pop("app", None)
            sys.modules.pop("device", None)
    updated = app is not None
    if not updated:
        import device  # noqa: F401  (named here so the packager includes both)
        import app
    try:
        app.main()
    except Exception:
        if updated:
            discard()
        raise


if __name__ == "__main__":
    main()
