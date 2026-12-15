<p align="center"><img src="icon.png" width="112" alt=""></p>

<h1 align="center">Waypoint</h1>

<p align="center">Put your iPhone anywhere on the map. A free location simulator for macOS.</p>

![Waypoint in light mode](docs/light.png)

<sub>Previews use a sample map and sample phone details.</sub>

## Install

Paste this into Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/petelarper/Waypoint/main/install.sh | bash
```

It downloads the newest version, builds the app on your Mac, puts it in Applications and opens it. The build takes a few minutes.

You need macOS, [Python 3.10 or newer](https://www.python.org/downloads/macos/) and an internet connection.

## Set up your iPhone

Waypoint works with iOS 17 or newer. No jailbreak needed.

1. Connect the iPhone with a USB cable, unlock it and tap **Trust**.
2. Turn on **Settings → Privacy & Security → Developer Mode**, then restart the phone.
3. Open Waypoint and enter your Mac password when asked. It is used to connect to the phone.

## What it does

| | |
|---|---|
| **Teleport** | Click the map or search, then set your location. Save places you use often. |
| **Routes** | Follow roads, repeat laps, import GPX files, pause and resume. |
| **Live speed** | Change from walking to driving while a route is running. |
| **Your phone** | See its name, iOS version, battery, storage and current screen. |
| **Screen** | Take screenshots or watch a live view (a few frames per second, view only). |
| **Updates** | New versions install themselves. |

![Waypoint running a route in dark mode](docs/dark.png)

## Good to know

- Press **Restore real location** before unplugging or walking away with your phone.
- Wi-Fi works after the first USB pairing, if the Mac and phone share a network.
- Map tiles, searches and road routing use OpenStreetMap services, so they see the places you look up.
- Some apps, especially location-based games, detect simulated locations and may ban accounts.

## Troubleshooting

| Problem | Try |
|---|---|
| "The iPhone did not answer" | Turn off any VPN, unlock the phone, then **Settings → Reconnect phone**. |
| No phone shown | Use a different cable or port, and tap **Trust** on the phone. |
| Location does not change | Check that Developer Mode is on. Restart the phone and reopen Waypoint. |
| macOS blocks the app | **System Settings → Privacy & Security → Open Anyway**. |

Connection errors are logged in `/var/log/waypoint-tunnel.log`. App messages are in `~/Library/Application Support/Waypoint/waypoint.log`.

## Updates and security

At launch and every six hours, Waypoint checks this repository and installs a higher version without asking. Updated code controls what runs after you type your password, so only install Waypoint from a repository you trust. If you maintain it, protect the GitHub account with two-factor authentication.

## Uninstall

Restore your real location, quit Waypoint, then delete `Waypoint.app` and `~/Library/Application Support/Waypoint`.

## For developers

| File | Purpose |
|---|---|
| `app.py` | Local server, settings and updates |
| `device.py` | Connection to the iPhone |
| `web/index.html` | Interface |
| `launcher.py` | Starts the app and loads updates |
| `build.command` | Builds `Waypoint.app` and a DMG |
| `start.command` | Runs in the browser without building |

To release, raise the number in `version.txt` and push to `main`. Changes to `launcher.py`, `build.command` or the libraries need a reinstall.

Built on [pymobiledevice3](https://github.com/doronz88/pymobiledevice3), [Leaflet](https://leafletjs.com) and [OpenStreetMap](https://www.openstreetmap.org/copyright).
