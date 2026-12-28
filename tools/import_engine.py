#!/usr/bin/env python3
"""Imports Shortest Path Forever's planner and trip logic (GPL-3.0-or-later) from one pinned commit.

Everything it writes is generated: never edit it by hand, change this script and run it again.
"""

import argparse
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = "https://github.com/cjber/shortest-path-forever"
PIN = "7f1ae769716c79d08562c2b92cdee5d31dec1212"

ENGINE = "Navi/Engine/spf"
MAPS = "Navi_Maps"

CORE = ("Objectives", "Core", "Distance", "PortalProviders", "PlanContext", "Progress")
JOURNEY = ("JourneySteps", "Hazards", "JourneySearch", "JourneyWalks", "JourneyStopArea", "JourneyBearing",
           "Journey", "AvoidTransport", "Resume")
LEFT_DATA = ("RoadEdges", "Services", "Credits")

# Order matters: the second rule acts on the result of the first.
RENAMES = (
    ("ShortestPathForever", "NaviEngine"),
    ("NaviEnginePathData", "NaviPathData"),
    ("ForeverCore", "NaviHost"),
)
# The engine keeps a table of its own, apart from the addon's.
NAMESPACE = re.compile(r"^local (?:ns = select\(2, \.\.\.\)|_, ns = \.\.\.)$", re.MULTILINE)


def git(source, *args):
    return subprocess.run(["git", "-C", str(source), *args], check=True, capture_output=True).stdout


def takes(path):
    """Whether this upstream file goes into the main addon."""
    folder, _, name = path.partition("/")
    stem, dot, suffix = name.rpartition(".")
    if not dot or suffix != "lua" or "/" in name:
        return False
    if folder == "Locales":
        return stem == "enUS"
    if folder == "Core":
        return stem in CORE
    if folder == "Data":
        return stem not in LEFT_DATA
    if folder == "Journey":
        return stem in JOURNEY
    return folder in ("Routing", "Transport")


def convert(data):
    text = data.decode("utf-8")
    for old, new in RENAMES:
        text = text.replace(old, new)
    return NAMESPACE.sub("local ns = NaviPathData.ns", text).encode("utf-8")


def write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)


def toc_block(toc, files):
    lines = ["Engine\\Host.lua"]
    lines += ["Engine\\spf\\" + f.replace("/", "\\") for f in files]
    lines += ["Engine\\Ready.lua"]
    block = "# engine\n" + "".join(line + "\n" for line in lines) + "# /engine\n"
    text, count = re.subn(r"^# engine\n.*?^# /engine\n", lambda _: block, toc, flags=re.MULTILINE | re.DOTALL)
    if count != 1:
        sys.exit("Navi.toc needs one '# engine' ... '# /engine' block")
    return text


def run(source, out):
    head = git(source, "rev-parse", "HEAD").decode().strip()
    if head != PIN:
        sys.exit(f"{source} is at {head}, not the pinned {PIN}")

    def read(path):
        return git(source, "show", f"{PIN}:{path}")

    tree = set(git(source, "ls-tree", "-r", "--name-only", PIN).decode().splitlines())
    listed = read("ShortestPathForever.toc").decode().splitlines()
    order = [line.strip().replace("\\", "/") for line in listed if line.strip() and not line.startswith("#")]
    files = [f for f in order if takes(f)]
    missed = sorted(f for f in tree if takes(f) and f not in files)
    if missed:
        sys.exit(f"wanted files absent from the upstream TOC: {missed}")

    for generated in (out / ENGINE, out / MAPS / "Nav"):
        shutil.rmtree(generated, ignore_errors=True)
    for f in files:
        write(out / ENGINE / f, convert(read(f)))
    nav = sorted(f for f in tree if f.startswith("Nav/"))
    for f in nav:
        write(out / MAPS / f, convert(read(f)))
    write(out / MAPS / "RoadEdges.lua", convert(read("Data/RoadEdges.lua")))

    toc = out / "Navi/Navi.toc"
    write(toc, toc_block(toc.read_text(encoding="utf-8"), files).encode("utf-8"))
    print(f"imported {len(files)} engine files and {len(nav) + 1} map files")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, help="a checkout of the pinned commit (default: clone it)")
    parser.add_argument("--out", type=Path, default=Path(__file__).resolve().parent.parent,
                        help="repository to write into (default: this one)")
    args = parser.parse_args()
    if args.source:
        run(args.source.expanduser(), args.out)
        return
    with tempfile.TemporaryDirectory() as folder:
        subprocess.run(["git", "clone", "--quiet", "--no-checkout", REPO, folder], check=True)
        git(folder, "checkout", "--quiet", PIN)
        run(Path(folder), args.out)


if __name__ == "__main__":
    main()
