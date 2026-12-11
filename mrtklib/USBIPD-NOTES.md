# USB passthrough notes — XIAO ESP32S3 between Windows and Ubuntu

Device: XIAO ESP32S3, **BUSID 1-4**, VID:PID `303a:1001`.
Windows name: `USB Serial Device (COM4)`. Ubuntu name: **`/dev/ttyACM0`**.
Tool: usbipd-win 5.3.0 (installed 2026-11-30, MSI kept in `mrtklib\installers`).

**Rule: the device belongs to ONE side at a time.** Attached to Ubuntu = no COM4
in Windows. Detached = COM4 returns and Browser-serial recording works again.

## Give the device to Ubuntu (what we did)

```powershell
# Windows PowerShell. usbipd list shows the BUSID and current state.
& 'C:\Program Files\usbipd-win\usbipd.exe' list

# Only needed once, as Administrator (already done):
& 'C:\Program Files\usbipd-win\usbipd.exe' bind --busid 1-4

# Every time you want Ubuntu to own it (no admin needed after bind):
& 'C:\Program Files\usbipd-win\usbipd.exe' attach --wsl Ubuntu-24.04 --busid 1-4
```

Verify in Ubuntu:

```bash
ls -l /dev/ttyACM*
python3 "/mnt/e/Master Degree/Term 1/Satelilite Navigation and Positioning Technology/ProjectGNSS/mrtklib/read_serial_linux.py" /dev/ttyACM0 8
```

Good result ≈ 30,000+ bytes in 8 s with UBX frames counted.

## Give COM4 back to Windows (after recording)

```powershell
& 'C:\Program Files\usbipd-win\usbipd.exe' detach --busid 1-4
```

COM4 reappears in Windows within a few seconds. Chrome → Streams → Browser
serial works again as before.

Optional, to completely stop sharing (Administrator):

```powershell
& 'C:\Program Files\usbipd-win\usbipd.exe' unbind --busid 1-4
```

## Things we learned the hard way

- **Do not press RESET on the XIAO while it is attached.** The USB re-enumeration
  drops the USB/IP link and the device falls back to Windows. If that happens,
  just run the `attach` command again.
- If the port opens but delivers **0 bytes**, the firmware usually needs a fresh
  start: detach, press RESET once, attach again, then test.
- `/dev/ttyACM0` is owned by `root:dialout`. To use it without sudo in Ubuntu:

  ```bash
  sudo usermod -aG dialout $USER
  ```

  Then restart the Ubuntu session. Docker containers running as root are not
  affected by this.
- After a Windows reboot you must run `attach` again. `bind` persists.
- The usbipd message "device will be available in all WSL 2 distributions" is
  what allows Docker Desktop's own WSL environment to see the same device.
