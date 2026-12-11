#!/usr/bin/python3
"""Delete the files and folders the human chose, on one Contoso Linux server (run by AAP as root).

DELETE_PATHS (environment): absolute paths, one per line. The protections below are fixed here, not
parameters: system directories, system logs, top-level folders and mount points are refused; symbolic links
are never followed; files still held open by a process are skipped (deleting them would not free space).
Inside a folder, only regular files and then empty folders on the same filesystem are removed.
"""
import os
import posixpath
import subprocess
import sys
import syslog

PROTECTED = (
    '/bin', '/boot', '/dev', '/etc', '/lib', '/lib64', '/proc', '/root', '/run', '/sbin', '/sys', '/usr',
    '/var/lib', '/var/spool', '/var/cache', '/var/log/audit', '/var/log/journal',
)
SYSTEM_LOGS = '/var/log'


def human(n):
    for unit in ('B', 'K', 'M', 'G', 'T'):
        if abs(n) < 1024 or unit == 'T':
            return f'{n:.0f}{unit}' if unit == 'B' else f'{n:.1f}{unit}'
        n /= 1024
    return str(n)


def refusal(path, exists=os.path.lexists, realpath=os.path.realpath, ismount=os.path.ismount):
    """Reason to refuse a path, or None. Pure rules first, then filesystem checks."""
    if not path.startswith('/') or '\x00' in path:
        return 'not an absolute path'
    norm = posixpath.normpath(path)
    if norm == '/':
        return 'top-level folder'
    if norm != path.rstrip('/') or '/..' in path:
        return 'not a normalized path'
    parts = norm.strip('/').split('/')
    if len(parts) < 2:
        return 'top-level folder'
    for prefix in PROTECTED:
        if norm == prefix or norm.startswith(prefix + '/'):
            return f'protected system path ({prefix})'
    if norm.startswith(SYSTEM_LOGS + '/') and len(parts) < 4:
        return 'system log or log folder (only content inside an application log folder may be deleted)'
    if not exists(norm):
        return 'does not exist'
    if realpath(norm) != norm:
        return 'goes through a symbolic link'
    if ismount(norm):
        return 'mount point'
    return None


def open_files():
    held = set()
    for pid in filter(str.isdigit, os.listdir('/proc')):
        try:
            fds = os.listdir(f'/proc/{pid}/fd')
        except OSError:
            continue
        for fd in fds:
            try:
                held.add(os.readlink(f'/proc/{pid}/fd/{fd}'))
            except OSError:
                continue
    return held


def remove_file(path, held, totals):
    if path in held:
        totals['in_use'].append(path)
        return
    size = os.lstat(path).st_size
    os.unlink(path)
    totals['files'] += 1
    totals['bytes'] += size


def remove_tree(path, held, totals):
    dev = os.lstat(path).st_dev
    for root, dirs, names in os.walk(path, topdown=False):
        if os.lstat(root).st_dev != dev:
            continue
        for name in names:
            p = os.path.join(root, name)
            st = os.lstat(p)
            if st.st_dev == dev and os.path.isfile(p) and not os.path.islink(p):
                remove_file(p, held, totals)
        for name in dirs:
            p = os.path.join(root, name)
            if not os.path.islink(p) and not os.path.ismount(p):
                try:
                    os.rmdir(p)
                except OSError:
                    pass
    try:
        os.rmdir(path)
    except OSError:
        pass


def usage(path):
    out = subprocess.run(['df', '-h', '--output=target,size,used,avail,pcent', path], capture_output=True, text=True)
    return out.stdout.strip().splitlines()[-1] if out.returncode == 0 else '(df failed)'


def main():
    raw = os.environ.get('DELETE_PATHS', '')
    paths = [p.strip() for p in raw.replace(',', '\n').splitlines() if p.strip()]
    if not paths:
        sys.exit('Nothing to delete: DELETE_PATHS is empty.')
    syslog.openlog('contoso-disk-delete', 0, syslog.LOG_USER)
    held = open_files()
    deleted_any = False
    for path in paths:
        reason = refusal(path)
        if reason:
            print(f'REFUSED  {path}: {reason}')
            syslog.syslog(syslog.LOG_NOTICE, f'refused {path}: {reason}')
            continue
        before = usage(path)
        totals = {'files': 0, 'bytes': 0, 'in_use': []}
        if os.path.isdir(path):
            remove_tree(path, held, totals)
        else:
            remove_file(path, held, totals)
        deleted_any = deleted_any or totals['files'] > 0
        skipped = f', skipped {len(totals["in_use"])} in use: {", ".join(totals["in_use"][:5])}' if totals['in_use'] else ''
        print(f'DELETED  {path}: {totals["files"]} file(s), {human(totals["bytes"])} freed{skipped}')
        syslog.syslog(syslog.LOG_NOTICE, f'deleted {path}: {totals["files"]} files, {totals["bytes"]} bytes{skipped}')
        parent = path if os.path.exists(path) else os.path.dirname(path)
        print(f'         filesystem before: {before}')
        print(f'         filesystem after:  {usage(parent)}')
    if not deleted_any:
        sys.exit('Nothing was deleted.')


if __name__ == '__main__':
    main()
