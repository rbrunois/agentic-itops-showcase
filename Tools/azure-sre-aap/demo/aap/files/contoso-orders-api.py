#!/usr/bin/python3
"""Contoso Orders API (lab simulation for scenario B).

Writes order events to /var/log/contoso-orders/orders-api.log. The log level comes from
/etc/contoso-orders/orders.conf (LOG_LEVEL=INFO or DEBUG) and is re-read every few seconds, like a dynamic
logging setting. Switching to DEBUG writes a one-time dump of the order cache and then verbose request traces,
one file per minute, under debug/. Switching back to INFO stops the traces and closes their files.

Lab simulation, not product behavior. XFS allocation and Azure Monitor sampling can differ from statvfs.
The dump stops at 94 % locally. Traces add 10 MB a minute, and a guard pauses DEBUG output at 98.5 %.
Validate the actual Azure counter in your environment; the scenario succeeds only after recovery is observed.
"""
import datetime
import os
import random
import signal
import time

ROOT = '/var/log/contoso-orders'
CONF = '/etc/contoso-orders/orders.conf'
MAIN_LOG = os.path.join(ROOT, 'orders-api.log')
DEBUG_DIR = os.path.join(ROOT, 'debug')
TRACE_MB_PER_MIN = 10
DUMP_FILL_TARGET = 0.94
DUMP_MAX_BYTES = 3_000 * 1024 * 1024
GUARD = 0.985

running = True


def stop(_signum, _frame):
    global running
    running = False


def now():
    return datetime.datetime.now(datetime.timezone.utc)


def stamp():
    return now().strftime('%Y-%m-%dT%H:%M:%S.%f')[:-3] + 'Z'


def used_fraction():
    st = os.statvfs(ROOT)
    return 1 - st.f_bavail / st.f_blocks if st.f_blocks else 0.0


def read_level():
    try:
        with open(CONF, encoding='utf-8') as conf:
            for line in conf:
                line = line.strip()
                if line.startswith('LOG_LEVEL='):
                    return line.split('=', 1)[1].strip().upper()
    except OSError:
        pass
    return 'INFO'


class MainLog:
    """Append-only main log that reopens the file if it was rotated or deleted."""

    def __init__(self):
        self.handle = None
        self.inode = None

    def write(self, level, component, message):
        try:
            inode = os.stat(MAIN_LOG).st_ino
        except FileNotFoundError:
            inode = None
        if self.handle is None or inode != self.inode:
            if self.handle:
                self.handle.close()
            self.handle = open(MAIN_LOG, 'a', encoding='utf-8')
            self.inode = os.fstat(self.handle.fileno()).st_ino
        self.handle.write(f'{stamp()} {level:<5} [{component}] {message}\n')
        self.handle.flush()


rng = random.Random()
PAYLOADS = [
    ''.join(rng.choices('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/', k=1400))
    for _ in range(64)
]
next_order = 100000 + int(time.time()) % 50000


def order_line():
    global next_order
    next_order += 1
    total = rng.uniform(9.9, 420.0)
    return (f'order={next_order} status=created customer=C-{rng.randint(10000, 99999)} items={rng.randint(1, 6)} '
            f'total={total:.2f} EUR latency_ms={rng.randint(18, 140)}')


def trace_block(lines):
    out = []
    for _ in range(lines):
        oid = rng.randint(100000, 199999)
        out.append(
            f'{stamp()} DEBUG [payments] order={oid} step={rng.choice(["authorize", "capture", "fraud-check", "3ds"])} '
            f'gateway=contoso-pay latency_ms={rng.randint(30, 900)} '
            f'sql="SELECT * FROM payments WHERE order_id={oid} FOR UPDATE" '
            f'request_body={rng.choice(PAYLOADS)}\n')
    return ''.join(out)


def write_dump(main):
    os.makedirs(DEBUG_DIR, exist_ok=True)
    name = os.path.join(DEBUG_DIR, now().strftime('orders-cache-dump-%Y%m%dT%H%MZ.json'))
    main.write('INFO', 'debug', f'DEBUG enabled: dumping the order cache to {name}')
    written = 0
    with open(name, 'a', encoding='utf-8') as dump:
        while (running and used_fraction() < DUMP_FILL_TARGET and written < DUMP_MAX_BYTES and
               read_level() == 'DEBUG'):
            chunk = ''.join(
                f'{{"order_id": {rng.randint(100000, 199999)}, "customer": "C-{rng.randint(10000, 99999)}", '
                f'"state": "{rng.choice(["created", "paid", "packed", "shipped"])}", "blob": "{rng.choice(PAYLOADS)}"}}\n'
                for _ in range(2500))
            dump.write(chunk)
            dump.flush()
            written += len(chunk)
    main.write('INFO', 'debug', f'Order cache dump complete: {written // (1024 * 1024)} MB')


def main_loop():
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    main = MainLog()
    level = read_level()
    main.write('INFO', 'orders', f'Contoso Orders API started (log level {level})')
    trace = None
    trace_minute = None
    guard_reported = False
    # A restart while DEBUG is already on resumes traces without a second dump.
    dump_done = level == 'DEBUG'
    last_level_check = 0.0
    last_order = 0.0
    lines_per_second = max(1, TRACE_MB_PER_MIN * 1024 * 1024 // 60 // 1650)
    while running:
        tick = time.monotonic()
        if tick - last_level_check >= 3:
            last_level_check = tick
            new_level = read_level()
            if new_level != level:
                main.write('INFO', 'orders', f'Log level changed from {level} to {new_level}')
                if new_level != 'DEBUG' and trace:
                    trace.close()
                    trace = None
                if new_level == 'DEBUG':
                    dump_done = False
                level = new_level
        if tick - last_order >= 2:
            last_order = tick
            main.write('INFO', 'orders', order_line())
        if level == 'DEBUG':
            if used_fraction() >= GUARD:
                if not guard_reported:
                    main.write('WARN', 'orders', 'Lab guard: log volume nearly full, DEBUG output paused')
                    guard_reported = True
                if trace:
                    trace.close()
                    trace = None
            else:
                guard_reported = False
                if not dump_done:
                    write_dump(main)
                    dump_done = True
                minute = now().strftime('%Y%m%d-%H%M')
                if minute != trace_minute or trace is None:
                    if trace:
                        trace.close()
                    os.makedirs(DEBUG_DIR, exist_ok=True)
                    trace = open(os.path.join(DEBUG_DIR, f'orders-debug-{minute}.log'), 'a', encoding='utf-8')
                    trace_minute = minute
                trace.write(trace_block(lines_per_second))
                trace.flush()
        time.sleep(max(0.0, 1.0 - (time.monotonic() - tick)))
    if trace:
        trace.close()
    main.write('INFO', 'orders', 'Contoso Orders API stopped')


if __name__ == '__main__':
    main_loop()
