#!/usr/bin/env python3
"""Boot-source tweak for OpenHarmony musl (idempotent).

boost/core/detail/sp_thread_sleep.hpp calls pthread_setcancelstate() unless __ANDROID__ is
defined; OpenHarmony's musl pthread.h defines the PTHREAD_CANCEL_* constants but does not
declare pthread_setcancelstate(). Guard those calls out on __OHOS__ as well.

Usage: patch_boost.py <boost_src_dir>
"""
import sys
from pathlib import Path


def main():
    root = Path(sys.argv[1])
    p = root / "libs/core/include/boost/core/detail/sp_thread_sleep.hpp"
    if not p.is_file():
        print(f"patch_boost: {p} not found (skipping)")
        return 0
    s = p.read_text()
    if "__OHOS__" in s:
        print("patch_boost: already patched")
        return 0
    old = "!defined(__ANDROID__)"
    new = "!defined(__ANDROID__) && !defined(__OHOS__)"
    n = s.count(old)
    s = s.replace(old, new)
    p.write_text(s)
    print(f"patch_boost: guarded pthread_setcancelstate for OHOS ({n} occurrences)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
