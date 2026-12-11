#!/usr/bin/python3
"""Seed the Contoso Orders log volume with a realistic baseline (scenario B presenter reset).

Run as root on an empty /var/log/contoso-orders. Creates about 1.4 GB (about 40 % of the volume once XFS metadata is counted):
  orders-api.log                        current log, about 100 MB
  orders-api.log-YYYYMMDD (days 1-14)   rotated daily logs within retention, about 18 MB each
  orders-api.log-YYYYMMDD (days 15-60)  rotated logs the misconfigured retention never removed, about 13 MB each
  audit/payments-audit-YYYY-MM.log      payment audit trail for the last three months, about 150 MB each
File modification times match the dates in the names, so age-based policies behave as in production.
"""
import datetime
import os
import random
import sys

ROOT = '/var/log/contoso-orders'
MB = 1024 * 1024
rng = random.Random(4471)


def block(day, kind):
    lines = []
    size = 0
    oid = rng.randint(100000, 150000)
    while size < MB:
        oid += 1
        ts = day.strftime('%Y-%m-%d') + f'T{rng.randint(0, 23):02d}:{rng.randint(0, 59):02d}:{rng.randint(0, 59):02d}.000Z'
        if kind == 'audit':
            line = (f'{ts} AUDIT [payments] order={oid} event={rng.choice(["authorized", "captured", "refunded"])} '
                    f'amount={rng.uniform(9.9, 420):.2f} EUR card=****{rng.randint(1000, 9999)} '
                    f'operator=svc-payments approval=PAY-{rng.randint(1000, 9999)}\n')
        else:
            level = rng.choices(['INFO', 'WARN', 'ERROR'], weights=[96, 3, 1])[0]
            line = (f'{ts} {level:<5} [orders] order={oid} status={rng.choice(["created", "paid", "shipped"])} '
                    f'customer=C-{rng.randint(10000, 99999)} items={rng.randint(1, 6)} '
                    f'total={rng.uniform(9.9, 420):.2f} EUR latency_ms={rng.randint(18, 140)}\n')
        lines.append(line)
        size += len(line)
    return ''.join(lines)


def write(path, megabytes, day, kind, mtime):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    chunk = block(day, kind)
    with open(path, 'w', encoding='utf-8') as out:
        for _ in range(megabytes):
            out.write(chunk)
    os.utime(path, (mtime, mtime))


def main():
    if not os.path.ismount(ROOT):
        sys.exit(f'{ROOT} is not mounted; refusing to seed the OS disk.')
    if os.listdir(ROOT):
        sys.exit(f'{ROOT} is not empty; the baseline playbook empties it first.')
    today = datetime.datetime.now(datetime.timezone.utc).replace(hour=0, minute=0, second=0, microsecond=0)
    for days_ago in range(1, 61):
        day = today - datetime.timedelta(days=days_ago)
        size = 18 if days_ago <= 14 else 13
        end_of_day = (day + datetime.timedelta(hours=23, minutes=59)).timestamp()
        write(os.path.join(ROOT, f'orders-api.log-{day:%Y%m%d}'), size, day, 'orders', end_of_day)
    month = today.replace(day=1)
    for i in range(3):
        start = month
        for _ in range(i):
            start = (start - datetime.timedelta(days=1)).replace(day=1)
        end = (start + datetime.timedelta(days=32)).replace(day=1) - datetime.timedelta(seconds=1)
        mtime = datetime.datetime.now(datetime.timezone.utc).timestamp() if i == 0 else end.timestamp()
        write(os.path.join(ROOT, 'audit', f'payments-audit-{start:%Y-%m}.log'), 150, start, 'audit', mtime)
    now = datetime.datetime.now(datetime.timezone.utc)
    write(os.path.join(ROOT, 'orders-api.log'), 100, today, 'orders', now.timestamp())
    print('seeded: 1 current log, 14 recent and 46 expired rotated logs, 3 audit logs')


if __name__ == '__main__':
    main()
