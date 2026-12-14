"""Serialize native cache updates across worktrees and retire superseded entries."""
from contextlib import contextmanager
import os
from pathlib import Path
import re
import shutil
import tempfile


@contextmanager
def cache_lock(root):
    root.mkdir(parents=True, exist_ok=True)
    with (root / ".cache.lock").open("a+b") as lock:
        if os.name == "nt":
            import msvcrt
            import time
            # LK_LOCK times out after ten seconds. SDK builds can take minutes.
            lock.seek(0)
            while True:
                try:
                    msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
                    break
                except PermissionError:
                    time.sleep(0.5)
        else:
            import fcntl
            fcntl.flock(lock, fcntl.LOCK_EX)
        yield


def publish(directory, populate, valid):
    """Only replace a generated directory after verifying the staged copy."""
    directory.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=directory.parent, prefix=".staging-") as temp:
        staged = Path(temp) / "new"
        populate(staged)
        if not valid(staged):
            raise RuntimeError(f"Native cache verification failed: {directory}")
        if directory.is_symlink():
            raise RuntimeError(f"Refusing to replace symlink: {directory}")
        old = Path(temp) / "old"
        if directory.exists():
            directory.rename(old)
        try:
            staged.rename(directory)
        except OSError:
            if old.exists():
                old.rename(directory)
            raise


def prune(current, prefix, owned):
    """Caller holds the cache lock and has already verified the current entry."""
    for entry in current.parent.iterdir():
        if entry == current or entry.is_symlink() or not entry.is_dir():
            continue
        if not re.fullmatch(re.escape(prefix) + r"[0-9a-f]{64}", entry.name):
            continue
        if owned(entry):
            shutil.rmtree(entry)
            print(f"Removed superseded native cache: {entry.name}", flush=True)
