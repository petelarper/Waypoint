Waypoint - iPhone location simulator, screenshots and screen view (iOS 17 or newer)

Build the Mac app (once)
  In Terminal, type  bash  and a space, drag build.command into the window, press Return.
  You get Waypoint.dmg. Open it and drag Waypoint into Applications.
  If macOS blocks it: System Settings > Privacy & Security > Open Anyway.

Or run in the browser without building
  Same steps with start.command.

iPhone
  Connect by USB, tap Trust, and turn on Settings > Privacy & Security > Developer Mode.

Good to know
  Waypoint asks for your Mac password to start the connection to the phone.
  That part runs with administrator rights, so only use a copy you built yourself.
  Plug in by USB. If anything stops responding, press Reconnect phone.
  Quit with Cmd+Q. Press "Restore real location" before unplugging.
  Saved places and the save folder are in ~/Library/Application Support/Waypoint.
  Tunnel errors are in /var/log/waypoint-tunnel.log.

Updates
  Waypoint installs newer versions from github.com/petelarper/Waypoint by itself,
  at launch and every 6 hours. It does this when version.txt there is higher.
  You can also click Install update and choose a newer Waypoint.zip.
  Updated code can control what runs after you type your password, so keep the
  GitHub account protected with two-factor authentication.
  Only install zips you trust. To undo, delete the "update" folder in
  ~/Library/Application Support/Waypoint.
  Changes to the libraries or launcher.py still need a rebuild.
