#!/usr/bin/python3
"""Read-only disk inspection for one path on a Contoso Linux server (run by AAP as root).

INSPECT_PATH (environment, default /) may be a directory or a file. Prints filesystem usage, and for a
directory the largest sub-folders and files, recent changes and files held open by processes; for a file its
details, the processes holding it and its first and last lines. Changes nothing.
"""
import datetime
import os
import subprocess
import sys

TOP = 20
MAX_FILES = 300_000
RECENT_MINUTES = 120


def human(n):
    for unit in ('B', 'K', 'M', 'G', 'T'):
        if abs(n) < 1024 or unit == 'T':
            return f'{n:.0f}{unit}' if unit == 'B' else f'{n:.1f}{unit}'
        n /= 1024
    return str(n)


def when(ts):
    return datetime.datetime.fromtimestamp(ts, datetime.timezone.utc).strftime('%Y-%m-%d %H:%M UTC')


def run(cmd):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=120).stdout.rstrip()
    except (OSError, subprocess.TimeoutExpired) as exc:
        return f'({" ".join(cmd)} failed: {exc})'


def open_files():
    """Map of open file path -> list of 'process(pid)' (deleted files keep their ' (deleted)' suffix)."""
    held = {}
    for pid in filter(str.isdigit, os.listdir('/proc')):
        try:
            with open(f'/proc/{pid}/comm', encoding='utf-8') as comm:
                name = comm.read().strip()
            fds = os.listdir(f'/proc/{pid}/fd')
        except OSError:
            continue
        for fd in fds:
            try:
                target = os.readlink(f'/proc/{pid}/fd/{fd}')
            except OSError:
                continue
            if target.startswith('/'):
                held.setdefault(target, set()).add(f'{name}({pid})')
    return held


def owner(st):
    try:
        import pwd
        return pwd.getpwuid(st.st_uid).pw_name
    except (KeyError, ImportError):
        return str(st.st_uid)


def section(title):
    print(f'== {title} ==')


def inspect_dir(path, held):
    section(f'Largest folders under {path} (2 levels, same filesystem)')
    du = run(['du', '-x', '-B1', '--max-depth=2', path])
    rows = []
    for line in du.splitlines():
        size, _, name = line.partition('\t')
        if size.isdigit():
            rows.append((int(size), name))
    for size, name in sorted(rows, reverse=True)[:TOP]:
        print(f'{human(size):>8}  {name}')
    dev = os.stat(path).st_dev
    files, scanned = [], 0

    def same_fs_dir(p):
        try:
            return not os.path.islink(p) and os.lstat(p).st_dev == dev
        except OSError:
            return False

    for root, dirs, names in os.walk(path):
        dirs[:] = [d for d in dirs if same_fs_dir(os.path.join(root, d))]
        for n in names:
            p = os.path.join(root, n)
            try:
                st = os.lstat(p)
            except OSError:
                continue
            if os.path.isfile(p) and not os.path.islink(p):
                files.append((st.st_size, st.st_mtime, p, st))
            scanned += 1
            if scanned >= MAX_FILES:
                break
        if scanned >= MAX_FILES:
            print(f'(stopped after {MAX_FILES} files)')
            break
    section(f'Largest files under {path}')
    for size, mtime, p, st in sorted(files, reverse=True)[:TOP]:
        mark = '  [open]' if p in held else ''
        print(f'{human(size):>8}  modified {when(mtime)}  {owner(st):<12} {p}{mark}')
    cutoff = datetime.datetime.now(datetime.timezone.utc).timestamp() - RECENT_MINUTES * 60
    recent = [f for f in files if f[1] >= cutoff]
    section(f'Changed in the last {RECENT_MINUTES} minutes: {len(recent)} files, {human(sum(f[0] for f in recent))}')
    for size, mtime, p, _ in sorted(recent, reverse=True)[:TOP]:
        print(f'{human(size):>8}  modified {when(mtime)}  {p}')
    section(f'Files under {path} held open by a process')
    prefix = path.rstrip('/') + '/'
    shown = 0
    for p, procs in sorted(held.items()):
        if (p.startswith(prefix) or p == path) and not p.endswith(' (deleted)'):
            print(f'{p}  <- {", ".join(sorted(procs))}')
            shown += 1
    if not shown:
        print('(none)')


def inspect_file(path, held):
    st = os.lstat(path)
    section(f'File {path}')
    print(f'size {human(st.st_size)} ({st.st_size} bytes), modified {when(st.st_mtime)}, owner {owner(st)}, '
          f'mode {oct(st.st_mode & 0o7777)}')
    print(f'held open by: {", ".join(sorted(held.get(path, []))) or "no process"}')
    try:
        with open(path, 'rb') as handle:
            head = handle.read(4096).decode('utf-8', 'replace').splitlines()[:5]
            handle.seek(max(0, st.st_size - 16384))
            tail = handle.read().decode('utf-8', 'replace').splitlines()[-20:]
    except OSError as exc:
        print(f'cannot read: {exc}')
        return
    section('First lines')
    for line in head:
        print(line[:300])
    section('Last lines')
    for line in tail:
        print(line[:300])


def main():
    path = os.path.normpath(os.environ.get('INSPECT_PATH', '/').strip() or '/')
    host = os.uname().nodename.split('.')[0]
    print(f'host={host} path={path} time={datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S UTC")}')
    if not path.startswith('/') or path.startswith(('/proc', '/sys', '/dev')):
        sys.exit(f'Refused: give an absolute path outside /proc, /sys and /dev (got {path}).')
    section('Filesystems')
    print(run(['df', '-hT', '-x', 'tmpfs', '-x', 'devtmpfs', '-x', 'squashfs']))
    if not os.path.lexists(path):
        print(f'{path} does not exist')
        return
    section(f'Filesystem holding {path}')
    print(run(['df', '-h', '--output=target,size,used,avail,pcent,ipcent', path]))
    held = open_files()
    if os.path.isdir(path) and not os.path.islink(path):
        inspect_dir(path, held)
    else:
        inspect_file(path, held)
    deleted = {p: procs for p, procs in held.items() if p.endswith(' (deleted)')}
    section('Deleted files still held open (their space is not freed until the process closes them)')
    for p, procs in sorted(deleted.items())[:TOP]:
        print(f'{p}  <- {", ".join(sorted(procs))}')
    if not deleted:
        print('(none)')


if __name__ == '__main__':
    main()
