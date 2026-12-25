#!/usr/bin/env python3
import datetime
import subprocess
import sys
import time
import zoneinfo
import serial

args = [a for a in sys.argv[1:] if not a.startswith("-")]
PORT = args[0] if args else "/dev/ttyACM0"
TZ = zoneinfo.ZoneInfo("America/Edmonton")


def sync_host_ntp() -> None:
    print("Checking host NTP synchronization...")
    subprocess.run(["sudo", "timedatectl", "set-ntp", "true"], check=False)
    for _ in range(10):
        out = subprocess.check_output(
            ["timedatectl", "show", "-p", "NTPSynchronized", "--value"],
            text=True,
        ).strip()
        if out == "yes":
            print("Host clock is NTP-synchronized.")
            return
        time.sleep(0.5)
    print("Warning: Host NTP not yet synchronized; using current system clock.")


def main() -> None:
    if "--ntp" in sys.argv:
        sync_host_ntp()

    with serial.Serial(PORT, 115200, timeout=1.5) as s:
        # Let cdc_acm finish initial line-coding setup before flushing/writing
        time.sleep(0.25)
        s.reset_input_buffer()

        # Sleep until exact top of next second (minus ~2 ms USB/I2C latency)
        now = time.time()
        sleep_s = 1.0 - (now % 1.0) - 0.002
        if sleep_s > 0:
            time.sleep(sleep_s)

        sent_dt = datetime.datetime.now(TZ)
        cmd = sent_dt.strftime("T%Y-%m-%d %H:%M:%S\n").encode("ascii")
        print(f"Sent -> {cmd.decode().strip()!r}")
        s.write(cmd)
        s.flush()

        # Capture host_dt the instant each line arrives from the RP2040
        deadline = time.time() + 2.5
        while time.time() < deadline:
            raw = s.readline()
            recv_dt = datetime.datetime.now(TZ)
            if not raw:
                continue
            line = raw.decode("utf-8", errors="replace").strip()
            print(f"RTC -> {line}")
            if " | OSF=" in line and not line.startswith("SYNCED"):
                rtc_str = line.split(" | ")[0].strip()
                rtc_dt = datetime.datetime.strptime(
                    rtc_str, "%Y-%m-%d %H:%M:%S"
                ).replace(tzinfo=TZ)
                skew = (rtc_dt - recv_dt.replace(microsecond=0)).total_seconds()
                print(
                    f"Host: {recv_dt.strftime('%Y-%m-%d %H:%M:%S.%f')[:-3]} | "
                    f"RTC: {rtc_str} | Skew: {skew:+.0f}s"
                )
                if abs(skew) > 1.0 or "OSF=TRUE" in line or "Status=OK" not in line:
                    sys.exit(1)
                print("Verification PASSED.")
                return

    print("Error: Timed out waiting for periodic timestamp readback.")
    sys.exit(1)


if __name__ == "__main__":
    main()
