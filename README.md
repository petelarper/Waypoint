<p align="center"><img src="icon.png" width="112" alt=""></p>

<h1 align="center">Waypoint</h1>

<p align="center">Put your iPhone anywhere on the map. A free location simulator for macOS.</p>

![Waypoint in light mode](docs/light.webp)

<sub>Previews use sample phone details. Map data © OpenStreetMap contributors.</sub>

## Install

Paste this into Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/petelarper/Waypoint/main/install.sh | bash
```

It downloads the ready-made app, puts it in Applications and opens it. You don't need Python, Xcode or anything else, and it takes under a minute.

**Prefer a file?** Download [Waypoint.dmg](https://github.com/petelarper/Waypoint/releases/latest/download/Waypoint.dmg), open it and drag Waypoint to Applications. The first time, macOS will say it can't verify the app. Go to **System Settings → Privacy & Security** and choose **Open Anyway**. The one-line command skips that step.

Requires a Mac with Apple silicon. On an Intel Mac the installer builds the app instead, which needs [Python 3.10 or newer](https://www.python.org/downloads/macos/).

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

![Waypoint running a route in dark mode](docs/dark.webp)

## Waypoint Go: the iPhone app

Waypoint Go changes the iPhone's location from the iPhone itself, with no Mac nearby. It needs iOS 17.4 or newer and Developer Mode.

1. In Waypoint, open **Settings → Waypoint Go for iPhone** and sign in with your Apple ID. The password goes only to Apple.
2. Plug the iPhone in by USB and press **Install on iPhone**. Waypoint signs the app with your Apple ID, installs it and copies over the pairing files it needs (it may ask you to tap Trust on the iPhone).
3. On the iPhone, install the free [Clash Mi](https://apps.apple.com/us/app/clash-mi/id6744321968) app. In Clash Mi tap **+**, add a profile from the link below, set **Core Overwrite** to **Built-in - No Overwrite**, select the profile and connect. Waypoint Go's Setup screen has a button that copies the link.

   ```
   https://raw.githubusercontent.com/petelarper/Waypoint/main/ios/clashmi-waypoint.yaml
   ```

   The profile loops a connection back to the phone, so the app can reach the phone's developer services. While it is connected, DNS lookups go to 1.1.1.1 and 8.8.8.8. Older WireGuard and LocalDevVPN setups still work on Wi-Fi.

   **On cellular only:** connect Clash Mi first, then turn on Airplane Mode (Wi-Fi off), set your location in Waypoint Go, then turn Airplane Mode off.
4. Open Waypoint Go, tap the map and press **Teleport**, or walk or drive to a place along real roads.

Waypoint Go talks to the phone through the same encrypted developer tunnel Xcode uses (Apple's remote pairing), made with [idevice](https://github.com/jkcoxson/idevice). If the app says *Broken pipe* or asks for the newer pairing file, plug the phone in and press **Copy pairing file again**. On iOS 27 you can pair without the Mac: in Waypoint Go's Setup tap **Pair on this iPhone**, then in Settings → Privacy & Security → Developer Mode tap **Pair with Waypoint Go**. Waypoint Go also tells you when a newer build is on GitHub.

With a free Apple ID the app stops opening after 7 days. To renew it without the Mac, open Waypoint Go's Setup and press **Renew and update now**: it signs the latest build from GitHub with your Apple ID and installs it over the old one (needs internet and the WaypointGo tunnel). Installing from the Mac copies your Apple ID session (not your password) into the app for this; you can also sign in there. Plug the phone in and press **Install on iPhone** again to renew it; saved places are kept. After the iPhone restarts, Waypoint Go mounts the developer image again by itself, which needs internet.

Signing uses [plumesign](https://github.com/claration/Impactor), which may ask a public anisette server (`mac-ani.jkcoxson.com`) for the device details Apple's sign-in expects. Your password is not sent there.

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

Waypoint checks this repository on every open, and automatically updates.

## Uninstall

Restore your real location, quit Waypoint, then delete `Waypoint.app` and `~/Library/Application Support/Waypoint`.

## For developers

| File | Purpose |
|---|---|
| `app.py` | Local server, settings and updates |
| `device.py` | Connection to the iPhone |
| `web/index.html` | Interface |
| `launcher.py` | Starts the app and loads updates |
| `build.command` | Builds `Waypoint.app` and a DMG on your own Mac |
| `install.sh` | The one-line installer |
| `.github/workflows/release.yml` | Builds, checks and publishes `Waypoint.dmg` |
| `ios/` | Waypoint Go, the iPhone app (SwiftUI, built with `ios/build-ipa.sh`) |
| `.github/workflows/companion.yml` | Builds `WaypointGo.ipa`, `plumesign` and `idevice-tools`, published to the `companion` release |
| `start.command` | Runs in the browser without building |

Built on [pymobiledevice3](https://github.com/doronz88/pymobiledevice3), [idevice](https://github.com/jkcoxson/idevice), [Impactor](https://github.com/claration/Impactor), [Leaflet](https://leafletjs.com) and [OpenStreetMap](https://www.openstreetmap.org/copyright).
