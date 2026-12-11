#!/usr/bin/env python3
"""One-time setup of the cloned mrtklib-docker-ui compose file for direct USB serial.

Run inside Ubuntu:
    python3 setup_compose.py /home/ponareaysr/mrtklib-docker-ui

Changes (a .bak backup of docker-compose.yml is kept):
  1. Add the prebuilt image so `docker compose up -d --no-build` starts in seconds.
  2. Uncomment the `devices:` mapping so the container sees the receiver.
  3. Write a `.env` selecting /dev/ttyACM0 and keeping data inside the repo
     (./workspace = Ubuntu home, as the user requested).
"""
import pathlib
import sys

repo = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "/home/ponareaysr/mrtklib-docker-ui")
compose = repo / "docker-compose.yml"
text = compose.read_text()

if "image: hatognss" not in text:
    text = text.replace(
        "  mrtklib-web-ui:\n    build:",
        "  mrtklib-web-ui:\n"
        "    image: hatognss/mrtklib-docker-ui:0.4.9-alpha\n"
        "    build:",
        1,
    )

text = text.replace("    # devices:\n", "    devices:\n")
text = text.replace('    #   - "${CLAS_INPUT_DEVICE', '      - "${CLAS_INPUT_DEVICE')

backup = repo / "docker-compose.yml.bak"
if not backup.exists():
    backup.write_text(compose.read_text())
compose.write_text(text)

(repo / ".env").write_text(
    "# Direct USB serial via usbipd (XIAO ESP32S3 -> /dev/ttyACM0)\n"
    "CLAS_INPUT_DEVICE=/dev/ttyACM0\n"
    "# Data stays inside Ubuntu home, next to the cloned repo\n"
    "WORKSPACE_DIR=./workspace\n"
    "DATA_DIR=./data\n"
    "PUID=1000\n"
    "PGID=1000\n"
)

(repo / "workspace").mkdir(exist_ok=True)
(repo / "data").mkdir(exist_ok=True)

print("--- image / devices section now ---")
for line in text.splitlines():
    if "image:" in line or "devices" in line or "CLAS_INPUT_DEVICE" in line or "WORKSPACE_DIR" in line:
        print(line)
print("--- .env ---")
print((repo / ".env").read_text())
