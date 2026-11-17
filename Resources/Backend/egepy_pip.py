"""Runs pip for EgePy's package manager.

Usage: python3 -I -B -u egepy_pip.py SITE_PACKAGES <pip arguments...>

Packages never go into the (code-signed) app bundle: installs use
``--prefix`` so they land in the user's EgePy site-packages directory, and
that directory is added to sys.path here so pip sees what is already
installed there (dependency resolution, ``list``, ``show``, ``uninstall``).
"""
import os
import runpy
import site
import sys


def main():
    if len(sys.argv) < 3:
        sys.stderr.write("usage: egepy_pip.py SITE_PACKAGES pip-args...\n")
        return 2
    site_dir = os.path.abspath(sys.argv[1])
    os.makedirs(site_dir, exist_ok=True)
    site.addsitedir(site_dir)
    # Our directory must win over the bundled site-packages when pip looks
    # for an installed distribution (e.g. a newer user-installed copy).
    if site_dir in sys.path:
        sys.path.remove(site_dir)
        sys.path.insert(0, site_dir)
    sys.argv = ["pip"] + sys.argv[2:]
    runpy.run_module("pip", run_name="__main__", alter_sys=True)


if __name__ == "__main__":
    sys.exit(main())
