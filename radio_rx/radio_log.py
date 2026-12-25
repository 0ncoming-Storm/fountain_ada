#!/usr/bin/env python3
"""Datalogger for the fountain_ada radio stress test.

Usage:  tio /dev/ttyACM0 | python3 radio_log.py
   or:  cat /dev/ttyACM0 | python3 radio_log.py

Reads the RX node's serial output on stdin. Everything is timestamped and
appended to radio_raw.log; STAT lines go to radio_stats.csv, LOSS/RESYNC
to radio_events.csv. On Ctrl-C or EOF, prints a summary.
"""
import sys, re, datetime

STAT_RE = re.compile(r'^STAT,(\d+),(\d+),(\d+),(\d+),(\d+),(-?\d+),(-?\d+),(-?\d+)\s*$')
EVT_RE  = re.compile(r'^(LOSS|RESYNC),(\d+),(\d+),(\d+)(?:,(\d+))?\s*$')

def now():
    return datetime.datetime.now().astimezone().isoformat(timespec='seconds')

raw  = open('radio_raw.log', 'a', buffering=1)
csvS = open('radio_stats.csv', 'a', buffering=1)
csvE = open('radio_events.csv', 'a', buffering=1)
if csvS.tell() == 0:
    csvS.write('wall_time,uptime_ms,rx_total,lost_total,dup_total,last_seq,rssi_min,rssi_avg10,rssi_max\n')
if csvE.tell() == 0:
    csvE.write('wall_time,event,uptime_ms,a,b,gap\n')

start, first_stat, last = now(), None, None
interactive = sys.stdout.isatty()

try:
    for line in sys.stdin:
        line = line.rstrip('\r\n')
        t = now()
        raw.write(f'{t} {line}\n')
        m = STAT_RE.match(line)
        if m:
            s = [int(x) for x in m.groups()]
            if last and s[0] < last[0]:          # uptime went backwards
                csvE.write(f'{t},REBOOT,{s[0]},,,\n')
            first_stat = first_stat or s
            last = s
            csvS.write(t + ',' + ','.join(m.groups()) + '\n')
            if interactive:
                tot = s[1] + s[2]
                pct = 100.0 * s[1] / tot if tot else 100.0
                print(f"\r[{t}] rx={s[1]} lost={s[2]} dup={s[3]} seq={s[4]} "
                      f"rssi={s[6]/10:.1f}dBm delivery={pct:.4f}%   ",
                      end='', flush=True)
            continue
        m = EVT_RE.match(line)
        if m:
            csvE.write(t + ',' + ','.join('' if g is None else g
                                          for g in m.groups()) + '\n')
except KeyboardInterrupt:
    pass
finally:
    print()
    if last:
        tot = last[1] + last[2]
        pct = 100.0 * last[1] / tot if tot else 100.0
        hrs = last[0] / 3_600_000
        print(f"--- summary ({start} .. {now()}) ---")
        print(f"device uptime : {hrs:.2f} h")
        print(f"received      : {last[1]}")
        print(f"lost          : {last[2]}")
        print(f"duplicates    : {last[3]}")
        print(f"delivery      : {pct:.4f}%")
        print(f"RSSI min/avg/max: {last[5]} / {last[6]/10:.1f} / {last[7]} dBm")
    else:
        print("no STAT lines seen — is the RX node sending, and the port right?")
    raw.close(); csvS.close(); csvE.close()
