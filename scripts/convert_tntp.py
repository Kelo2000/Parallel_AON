#!/usr/bin/env python3
"""convert_tntp.py — Milestone 1. Convert one TNTP network to the project's formats.

Usage
-----
    python3 scripts/convert_tntp.py data/raw/SiouxFalls
    make data            # converts every folder in data/raw/

Input
-----
A folder with exactly one ``*_net.tntp`` and one ``*_trips.tntp`` file
(``.tntp.gz`` and ``.tntp.zip`` also accepted; ``_net``/``_trips`` match in any
case, e.g. ``Birmingham_Net.tntp``). Outputs are named after the net file's
prefix in CamelCase without hyphens, e.g.
``Chicago-Sketch/ChicagoSketch_net.tntp`` -> ``ChicagoSketch.graph`` and
``berlin-center_net.tntp`` -> ``BerlinCenter.graph``.
Outputs always go to ``<project>/data/processed/``.

Output formats (plain numbers plus a tag word, no comments)
-----------------------------------------------------------
``<Name>.graph``::

    AON_GRAPH
    N M Z FIRST_THRU
    from_node to_node time capacity b power      (M lines, sorted by from_node)

``<Name>.demand``::

    AON_DEMAND
    Z P
    origin dest trips                            (P lines, sorted by origin, dest)

Conventions
-----------
* All node IDs are 0-based (TNTP node 1 -> node 0).
* Zones are nodes 0 .. Z-1. FIRST_THRU is 0-based: nodes 0 .. FIRST_THRU-1
  are centroids (routes may start/end there but not pass through).
* ``time`` is the TNTP free_flow_time. ``length`` and columns after ``power``
  are dropped.
* OD pairs: duplicates summed; zero-trip and origin == dest pairs dropped.
* Reals are written with repr() (shortest exact form), integers as integers.

Standard library only. This script is never timed.
"""

import gzip
import io
import re
import zipfile
import sys
from pathlib import Path

PROJECT = Path(__file__).resolve().parent.parent
OUT_DIR = PROJECT / "data" / "processed"

META_RE = re.compile(r"^\s*<([^>]+)>\s*(.*)$")
ORIGIN_RE = re.compile(r"Origin\s+(\d+)")
ENTRY_RE = re.compile(r"(\d+)\s*:\s*([-+0-9.eE]+)")


def fail(msg):
    sys.exit(f"ERROR: {msg}")


# ---------------------------------------------------------------- file finding

def find_one(folder, kind):
    """Return the single *_<kind>.tntp(.gz/.zip) file in folder (no subfolders).
    The '_<kind>' part matches in any case."""
    ends = tuple(f"_{kind}.tntp{ext}" for ext in ("", ".gz", ".zip"))
    hits = sorted(p for p in folder.iterdir() if p.is_file() and p.name.lower().endswith(ends))
    if not hits:
        fail(f"no *_{kind}.tntp (or .tntp.gz) file in {folder}")
    if len(hits) > 1:
        names = ", ".join(h.name for h in hits)
        fail(f"several *_{kind}.tntp files in {folder}: {names}")
    return hits[0]


def open_text(path):
    if path.name.endswith(".gz"):
        return gzip.open(path, "rt", encoding="utf-8", errors="replace")
    if path.name.endswith(".zip"):
        z = zipfile.ZipFile(path)
        # skip folders and the macOS metadata folder (__MACOSX/) some zips carry
        members = [i for i in z.infolist()
                   if not i.is_dir() and not i.filename.startswith("__MACOSX/")]
        if len(members) != 1:
            fail(f"{path.name}: expected one file inside the zip, found {len(members)}")
        return io.TextIOWrapper(z.open(members[0]), encoding="utf-8", errors="replace")
    return open(path, "r", encoding="utf-8", errors="replace")


def prefix_of(net_path):
    """'ChicagoSketch_net.tntp(.gz)' -> 'ChicagoSketch';
    'berlin-center_net.tntp' -> 'BerlinCenter' (CamelCase, no hyphens)."""
    name = net_path.name
    prefix = name[: name.lower().rindex("_net.tntp")]
    return "".join(part[:1].upper() + part[1:] for part in prefix.split("-"))


# ---------------------------------------------------------------- parsing

def read_sections(path):
    """Yield ('meta', {key: value}) once, then each cleaned data line.

    Metadata lines look like '<KEY> value' and end at '<END OF METADATA>'.
    Data lines: drop everything after '~', drop ';', keep non-empty lines.
    """
    meta = {}
    in_meta = True
    with open_text(path) as f:
        for raw in f:
            if in_meta:
                m = META_RE.match(raw)
                if m:
                    key = m.group(1).strip().upper()
                    if key == "END OF METADATA":
                        in_meta = False
                        yield ("meta", meta)
                    else:
                        meta[key] = m.group(2).strip()
                    continue
                if not raw.strip():
                    continue
                # Data started without an END OF METADATA tag.
                in_meta = False
                yield ("meta", meta)
            line = raw.split("~", 1)[0].replace(";", " ").strip()
            if line:
                yield ("data", line)
    if in_meta:
        yield ("meta", meta)


def meta_int(meta, key, path, required=True):
    if key not in meta:
        if required:
            fail(f"{path.name}: missing <{key}> in metadata")
        return None
    try:
        return int(float(meta[key].split()[0]))
    except (ValueError, IndexError):
        fail(f"{path.name}: cannot read <{key}> value {meta[key]!r}")


def to_node_id(text, path, lineno):
    """TNTP node ID (1-based, maybe written '12.0') -> int."""
    v = float(text)
    if v != int(v):
        fail(f"{path.name} line {lineno}: node ID {text!r} is not an integer")
    return int(v)


def parse_net(path):
    sections = read_sections(path)
    _, meta = next(sections)
    n = meta_int(meta, "NUMBER OF NODES", path)
    m = meta_int(meta, "NUMBER OF LINKS", path)
    z = meta_int(meta, "NUMBER OF ZONES", path)
    ft = meta_int(meta, "FIRST THRU NODE", path)

    # Columns: init term capacity length free_flow_time b power ...
    links = []
    for lineno, (_, line) in enumerate(sections, 1):
        cols = line.split()
        if len(cols) < 7:
            fail(f"{path.name} data line {lineno}: expected >= 7 columns, got {cols}")
        u = to_node_id(cols[0], path, lineno) - 1
        v = to_node_id(cols[1], path, lineno) - 1
        cap, time, b, power = float(cols[2]), float(cols[4]), float(cols[5]), float(cols[6])
        links.append((u, v, time, cap, b, power))
    return n, m, z, ft, links


def parse_trips(path):
    sections = read_sections(path)
    _, meta = next(sections)
    z = meta_int(meta, "NUMBER OF ZONES", path)
    total_flow = None
    if "TOTAL OD FLOW" in meta:
        total_flow = float(meta["TOTAL OD FLOW"].split()[0])

    demand = {}          # (orig, dest) 0-based -> summed trips
    total_all = 0.0      # sum of every entry in the file
    orig = None
    for _, line in sections:
        om = ORIGIN_RE.match(line)
        if om:
            orig = int(om.group(1)) - 1
            line = line[om.end():]
        for em in ENTRY_RE.finditer(line):
            if orig is None:
                fail(f"{path.name}: trip entry before any 'Origin' line")
            dest = int(em.group(1)) - 1
            q = float(em.group(2))
            total_all += q
            demand[(orig, dest)] = demand.get((orig, dest), 0.0) + q
    return z, total_flow, total_all, demand


# ---------------------------------------------------------------- main

def convert(folder):
    folder = Path(folder)
    if not folder.is_dir():
        fail(f"{folder} is not a folder")
    net_path = find_one(folder, "net")
    trips_path = find_one(folder, "trips")
    name = prefix_of(net_path)
    print(f"Converting {name}")

    # ---- links
    n, m, z, ft_tntp, links = parse_net(net_path)
    first_thru = ft_tntp - 1
    if len(links) != m:
        fail(f"{net_path.name}: header says {m} links, found {len(links)}")
    for i, (u, v, time, *_rest) in enumerate(links):
        if not (0 <= u < n and 0 <= v < n):
            fail(f"{net_path.name}: link {i} has node out of range 1..{n} "
                 f"(TNTP {u + 1} -> {v + 1})")
        if time < 0:
            fail(f"{net_path.name}: link {i} has negative free-flow time {time}")
    if any(links[i][0] > links[i + 1][0] for i in range(m - 1)):
        print("  note: links were not sorted by from_node; stable-sorted them")
        links.sort(key=lambda link: link[0])      # Python's sort is stable

    # ---- demand
    z_trips, total_flow, total_all, demand = parse_trips(trips_path)
    if z_trips != z:
        fail(f"zones differ: net file says {z}, trips file says {z_trips}")
    for (orig, dest) in demand:
        if not (0 <= orig < z and 0 <= dest < z):
            fail(f"{trips_path.name}: OD pair (TNTP {orig + 1} -> {dest + 1}) "
                 f"outside zones 1..{z}")
    if total_flow is None:
        print("  WARNING: no <TOTAL OD FLOW> in trips file; cannot cross-check")
    elif abs(total_all - total_flow) > 1e-6 * max(1.0, abs(total_flow)):
        print(f"  WARNING: sum of trip entries {total_all!r} != "
              f"<TOTAL OD FLOW> {total_flow!r}")

    pairs = sorted((o, d, q) for (o, d), q in demand.items() if o != d and q != 0.0)
    total_kept = sum(q for _, _, q in pairs)

    # ---- write
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    graph_path = OUT_DIR / f"{name}.graph"
    demand_path = OUT_DIR / f"{name}.demand"
    with open(graph_path, "w") as f:
        f.write("AON_GRAPH\n")
        f.write(f"{n} {m} {z} {first_thru}\n")
        for u, v, time, cap, b, power in links:
            f.write(f"{u} {v} {time!r} {cap!r} {b!r} {power!r}\n")
    with open(demand_path, "w") as f:
        f.write("AON_DEMAND\n")
        f.write(f"{z} {len(pairs)}\n")
        for o, d, q in pairs:
            f.write(f"{o} {d} {q!r}\n")

    # ---- summary (the MaPLe loader in M2 prints the same numbers)
    sum_time = sum(link[2] for link in links)
    print(f"  nodes {n}   links {m}   zones {z}   first_thru (0-based) {first_thru}")
    print(f"  OD pairs kept {len(pairs)}   total trips {total_kept:.2f}   "
          f"(all entries in file: {total_all:.2f})")
    print(f"  sum of free-flow times {sum_time:.4f}")
    print(f"  wrote {graph_path.relative_to(PROJECT)}")
    print(f"  wrote {demand_path.relative_to(PROJECT)}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: python3 scripts/convert_tntp.py <folder with *_net.tntp and *_trips.tntp>")
    convert(sys.argv[1])
