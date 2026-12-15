#!/bin/bash
# Runs Waypoint in your browser without building the app.
cd "$(dirname "$0")" || exit 1
if [ ! -x .venv/bin/pymobiledevice3 ]; then
  echo "First run: installing pymobiledevice3..."
  python3 -m venv .venv && ./.venv/bin/pip install --upgrade pip pymobiledevice3 || {
    echo "Install failed. Delete the .venv folder and try again."; exit 1; }
fi
./.venv/bin/python launcher.py
