# Parallel All-or-Nothing Traffic Assignment in MaPLe — Project Report

*Programming Parallel Algorithms, NYU, Fall 2026 — Kelo*

---

## 1. Overview

### The problem in simple words

- A city's road network is a **directed graph**: nodes are intersections, links are one-way roads.
  Each road has a fixed **travel time**.
- Some special nodes are **zones** (neighbourhoods). An **OD table** (origin–destination table)
  says how many **trips** go from each zone to each other zone.
- **All-or-nothing (AON) assignment** sends *all* trips of an OD pair on its *one* shortest path
  (nothing on any other path). The output is the **flow** on each road: the total number of trips
  that use it.

**Small example.** Zone A sends 100 trips to zone C. The shortest path is A → B → C.
Then roads A→B and B→C each get flow 100, and every other road gets 0 from this pair.

How AON works:
1. For each origin, compute a **shortest-path tree** (the shortest path from the origin to every node).
2. For each destination of that origin, walk back up the tree and add the trips to every road on the path.
3. Sum over all origins.

AON is the inner step of the classic **Frank–Wolfe** traffic-equilibrium solver, which calls it
many times. Here only the AON kernel is parallelized (Frank–Wolfe is a stretch goal).

### What is parallelized

- **Level 1 — origins in parallel.** Different origins are independent, so each worker handles
  different origins (with sequential Dijkstra inside).
- **Level 2 — parallel shortest paths.** Inside one origin, the search itself runs in parallel:
  **frontier Bellman–Ford** and **Δ-stepping**.
- **Combining.** All origins add into one shared flow array using **atomic compare-and-swap (CAS)**
  additions, so no two workers lose each other's updates.

### The four required parts

| Part | Where |
|---|---|
| Input/output specification | Section 4 (data formats), Section 6 (flow output) |
| Checker | Section 7 (`scripts/check.py`) |
| Efficient sequential baseline | Section 6 (`src/seq/`) |
| Parallel implementation with real speedup | Sections 8–9 (`src/par/`) |

All **timed** code is MaPLe. Python is only used for data conversion, checking and plots, and is never timed.

---

## 2. Repository layout

```
Parallel_AON/
├── CLAUDE.md                 rules and conventions for the coding assistant
├── README.md                 short description + quick-start commands
├── Makefile                  targets: main, test, data, clean
├── main.mlb                  MaPLe compile list for the program
├── test.mlb                  MaPLe compile list for the tests
├── .gitignore
├── lib/                      mpllib from hw6 (course version; never edited)
├── src/
│   ├── common/               shared by seq and par
│   │   ├── Network.sml       graph + demand records, loaders           (M2)
│   │   ├── FlowIO.sml        write the flow array to a file      (placeholder)
│   │   └── SEARCH.sml        search interface                    (placeholder)
│   ├── seq/                  sequential only
│   │   └── AonSeq.sml        ALL sequential AON code for now: min-heap,
│   │                         Dijkstra, tree loading, aon, checks       (M3)
│   ├── par/                  parallel only
│   │   ├── AtomicAdd.sml     CAS add on reals                           (M5)
│   │   ├── AonPar.sml        origins in parallel + CAS combine          (M5)
│   │   ├── FrontierBF.sml    frontier Bellman–Ford search               (M6)
│   │   └── DeltaStepping.sml Δ-stepping search                          (M6)
│   └── main.sml              load → pick version → time AON → write flows
├── tests/
│   ├── test.sml              MaPLe unit tests                           (M3)
│   └── tiny/                 hand-made networks + hand-solved flows
│       ├── guide.graph       A–E example from the tree-loading guide
│       ├── guide.demand
│       └── README.md         expected dist, settle order, flows, total travel time
├── scripts/
│   ├── convert_tntp.py       TNTP → .graph / .demand                    (M1)
│   ├── check.py              checker                                    (M4)
│   ├── run_experiments.sh    networks × workers × versions              (M7)
│   └── plot.py               speedup / memory plots                     (M7)
├── data/
│   ├── raw/                  TNTP files as downloaded (never edited)
│   └── processed/            <Name>.graph, <Name>.demand (generated)
├── results/                  flows/, timings/, plots/ (generated)
├── docs/
│   └── PROJECT_REPORT.md     this report
└── report/                   proposal / final report LaTeX
```

### Dependency rule

- **Current simplification:** all sequential AON code lives in **one file, `src/seq/AonSeq.sml`**
  (heap, Dijkstra, tree loading, `aon`, check). It uses only `lib/` and `src/common/Network.sml`.
  It will be split into separate files later, when the parallel searches are added.
- `common/` uses only `lib/`.
- `seq/` uses `common/`.
- `par/` uses `common/` and may call the sequential code (Level 1 runs sequential Dijkstra inside each origin).
- `main.mlb` lists files in this order:
  `lib/.../mpllib/sources.mpl.mlb` → `src/common/*` → `src/seq/AonSeq.sml` → `src/par/*` → `src/main.sml` (or `tests/test.sml`).

This keeps the sequential baseline free of any parallel code, so the baseline is a fair comparison.

---

## 3. Milestones and status

| # | Milestone | Main files | Done when | Status |
|---|---|---|---|---|
| M0 | Project setup | folders, placeholders, CLAUDE.md, report, Makefile, mlb files, .gitignore | structure exists; `lib/` copied | ✅ |
| M1 | Data conversion | `scripts/convert_tntp.py` | every network converts; summaries match the expected numbers | ✅ |
| M2 | MaPLe loader | `src/common/Network.sml`, `src/main.sml` | MaPLe prints the same summary as Python | ✅ code written / awaiting run |
| M3 | Sequential baseline | `SEARCH.sml`, `BinaryHeap.sml`, `Dijkstra.sml`, `AonSeq.sml`, `FlowIO.sml`, `tests/test.sml` | flows written for Sioux Falls | ✅ sequential AON + checks: code written / awaiting run |
| M4 | Checker | `scripts/check.py`, `tests/tiny/` | passes on the hand-solved tiny network and on Sioux Falls | ⏳ |
| M5 | Parallel over origins | `AtomicAdd.sml`, `AonPar.sml` (Dijkstra inside) | matches seq at every worker count; first speedups on Chicago Sketch | ⏳ |
| — | **Checkpoint Nov 30** | M0–M5 | | |
| M6 | Parallel shortest paths | `FrontierBF.sml`, `DeltaStepping.sml` | drop-in through `SEARCH.sml`; checker passes | ⏳ |
| M7 | Experiments | `run_experiments.sh`, `plot.py` | speedup, peak memory, BF vs Δ-stepping, Δ sweep, crossover | ⏳ |
| M8 | Final report | `report/` | due Dec 14 | ⏳ |
| Stretch | Frank–Wolfe loop | — | only if time allows | ⏳ |

---

## 4. Data and conversion (M1)

**In one sentence:** `scripts/convert_tntp.py` reads one network in the TNTP text format and writes
two clean, 0-based, sorted files (`.graph` and `.demand`) that the MaPLe code loads directly.

### 4.1 Data source and raw files

- Networks come from the **Transportation Networks** collection:
  <https://github.com/bstabler/TransportationNetworks>.
- Each network folder goes, unchanged, into `data/raw/<NetworkFolder>/`. Files in `data/raw/` are never edited.
- Networks in `data/raw/`: **SiouxFalls**, **Braess-Example**, **Eastern-Massachusetts**,
  **Chicago-Sketch**, **chicago-regional**.

**TNTP format** (what the converter reads). Each file has a metadata header, then data:

```
<NUMBER OF ZONES> 24
<NUMBER OF NODES> 24
<FIRST THRU NODE> 1
<NUMBER OF LINKS> 76
<END OF METADATA>
~  init_node  term_node  capacity  length  free_flow_time  b  power  speed  toll  link_type  ;
   1          2          25900.2   6       6               0.15  4    0      0     1          ;
```

- `*_net.tntp`: one road (link) per line. Node IDs start at 1. `~` starts a comment, `;` ends a line.
- `*_trips.tntp`: blocks that start with `Origin k`, followed by entries `d : q;` (several per line),
  meaning "`q` trips from zone `k` to zone `d`". The header also gives `<TOTAL OD FLOW>`.

### 4.2 What the script does, step by step

| Step | What happens | Why |
|---|---|---|
| 1. Find files | In the given folder, find exactly one `*_net.tntp` and one `*_trips.tntp` (`.tntp.gz` also works). Stop with an error if one is missing or there are several. | Folder names and file prefixes differ (e.g. `Eastern-Massachusetts/EMA_net.tntp`). |
| 2. Name outputs | Use the **file prefix**: `EMA_net.tntp` → `EMA.graph`, `EMA.demand`. | One stable name per network. |
| 3. Read metadata | `NUMBER OF NODES`, `NUMBER OF LINKS`, `NUMBER OF ZONES`, `FIRST THRU NODE`, `TOTAL OD FLOW`. | Needed for the header and for the checks. |
| 4. Read roads | Drop comments and `;`, split on whitespace, keep columns by position: `init_node`, `term_node`, `capacity`, `free_flow_time`, `b`, `power`. Drop `length` and everything after `power`. | Only travel time is used by AON; `capacity`, `b`, `power` are kept for a later Frank–Wolfe step. |
| 5. 0-based IDs | Subtract 1 from every node ID, and from `FIRST THRU NODE`. | SML arrays start at 0, so the MaPLe code never needs a `−1`. |
| 6. Sort roads | If roads are not sorted by `from_node`, stable-sort them (and print a note). | Makes the **CSR** layout possible (Section 5): roads leaving the same node are next to each other. |
| 7. Read trips | Parse `Origin k` blocks and `d : q` entries with a regular expression. | Entries can be several per line, with any spacing. |
| 8. Clean trips | Sum duplicate pairs; drop pairs with **0 trips** and pairs with **origin = destination**; sort by (origin, dest). | Zero trips need no work. A trip from a zone to itself uses no road. Sorting groups trips by origin, which is exactly how AON processes them. |
| 9. Check | Stop with a clear error if: link count ≠ header, a node ID is out of range, a travel time is negative, or an OD zone is outside `0 … Z−1`. Warn if the sum of all trip entries ≠ `TOTAL OD FLOW`. | Catches broken or misread files before any MaPLe code runs. |
| 10. Write + summary | Write both files to `data/processed/` and print a summary. | The MaPLe loader (M2) prints the same summary, so the two can be compared. |

The output folder is found from the script's own location, so the script works from any directory.
It uses only the Python standard library and is **never timed**.

### 4.3 Output file structure

Both files are plain text: one tag word, one header line, then one record per line, separated by
single spaces. There are no comments. Integers are written as integers; reals use Python's
shortest exact form (`repr`), e.g. `6.0`, `0.15`, `1e-08`. (MaPLe's parser may differ from Python in the
last binary digit of a real; see Section 5.4.)

#### `data/processed/<Name>.graph` — the road network

```
AON_GRAPH                                   line 1: tag
N M Z FIRST_THRU                            line 2: header (4 integers)
from_node to_node time capacity b power     lines 3 … M+2: one road per line
```

| Field | Type | Meaning |
|---|---|---|
| `N` | int | number of nodes; node IDs are `0 … N−1` |
| `M` | int | number of roads (links) |
| `Z` | int | number of zones; zones are nodes `0 … Z−1` |
| `FIRST_THRU` | int | nodes `0 … FIRST_THRU−1` are **centroids**: a route may start or end there but not pass through. `0` = no restriction |
| `from_node` | int | road starts here (`0 … N−1`) |
| `to_node` | int | road ends here (`0 … N−1`) |
| `time` | real | free-flow travel time (the edge weight for shortest paths); never negative |
| `capacity` | real | road capacity (not used by AON) |
| `b`, `power` | real | BPR congestion parameters (not used by AON) |

- Roads are **sorted by `from_node`**.
- **Link ID = line position**, counting from 0 (line 3 of the file is link 0). Flow output uses the same IDs.

Example — first lines of `SiouxFalls.graph` (TNTP road `1 → 2` became `0 → 1`):
```
AON_GRAPH
24 76 24 0
0 1 6.0 25900.20064 0.15 4.0
0 2 4.0 23403.47319 0.15 4.0
```

#### `data/processed/<Name>.demand` — the OD trip table

```
AON_DEMAND                                  line 1: tag
Z P                                         line 2: header (2 integers)
origin dest trips                           lines 3 … P+2: one OD pair per line
```

| Field | Type | Meaning |
|---|---|---|
| `Z` | int | number of zones (same as in `.graph`) |
| `P` | int | number of OD pairs kept |
| `origin`, `dest` | int | zones, `0 … Z−1`, never equal |
| `trips` | real | number of trips, always > 0 |

- Pairs are **sorted by origin, then by dest**, and each (origin, dest) pair appears once.

Example — first lines of `SiouxFalls.demand`:
```
AON_DEMAND
24 528
0 1 100.0
0 2 100.0
```

### 4.4 Commands

```bash
python3 scripts/convert_tntp.py data/raw/SiouxFalls        # one network
python3 scripts/convert_tntp.py data/raw/Chicago-Sketch
python3 scripts/convert_tntp.py data/raw/chicago-regional  # large: 66 MB trips file
make data                                                  # every folder in data/raw/
```

Printed summary (Sioux Falls):
```
Converting SiouxFalls
  nodes 24   links 76   zones 24   first_thru (0-based) 0
  OD pairs kept 528   total trips 360600.00   (all entries in file: 360600.00)
  sum of free-flow times 314.0000
  wrote data/processed/SiouxFalls.graph
  wrote data/processed/SiouxFalls.demand
```

### 4.5 Results

All five networks in `data/raw/` converted. Every `.graph` file has exactly `M` road lines, sorted
by `from_node`.

| Network (output name) | nodes N | links M | zones Z | first_thru (0-based) | OD pairs kept P | trips kept | trips in file | sum free-flow time |
|---|---|---|---|---|---|---|---|---|
| Braess | 4 | 5 | 2 | 0 | 1 | 6.00 | 6.00 | 110.0000 |
| SiouxFalls | 24 | 76 | 24 | 0 | 528 | 360600.00 | 360600.00 | 314.0000 |
| EMA (Eastern Massachusetts) | 74 | 258 | 74 | 0 | 1113 | 65576.38 | 65576.38 | 44.4144 |
| ChicagoSketch | 933 | 2950 | 387 | 0 | 93135 | 1137493.44 | 1260907.44 | 9978.6400 |
| ChicagoRegional | 12982 | 39018 | 1790 | 1790 | 2296227 | 1315989.74 | 1360427.88 | 37995.1130 |

- **SiouxFalls matches the expected values** (24 / 76 / 24 / 0 / 528 / 360600.00 / 314.0000).
- **"Trips in file"** equals `TOTAL OD FLOW` in the header for every network, so the trip files were read completely.
- **Trips kept < trips in file** for the two Chicago networks. The difference is exactly the
  origin = destination trips that were dropped (Chicago Sketch: 123414.00; Chicago Regional: 44438.14).
- Anaheim (expected: 416 / 914 / 38 / 38 / 1406 / 104694.40 / 806.4710) is not in `data/raw/` yet.

### 4.6 Data quirks to remember

- **Zero travel times.** Some roads have `time = 0.0`, e.g. the zone connectors in both Chicago
  networks (first lines of `ChicagoSketch.graph`: `0 546 0.0 …`). Shortest-path code must handle
  zero-weight edges correctly (they are allowed; only negative times are rejected).
- **`FIRST_THRU`.** Only Chicago Regional has centroids (`FIRST_THRU = 1790`, so zones `0 … 1789`
  cannot be passed through). The other files say `FIRST THRU NODE 1` in TNTP, which gives `0` = no restriction.
- **Braess** is a tiny 4-node example. It is useful for hand checks. Some of its values are extreme
  (`time = 1e-08`, `b = 1e9`) because they are written for Frank–Wolfe, not AON.

---

## 5. Data structures (M2)

**In one sentence:** `src/common/Network.sml` (structure `Network`) reads the `.graph` and
`.demand` files into two records of flat sequences in **CSR** form, so "all roads leaving node u"
and "all OD pairs of origin o" are each one contiguous range.

### 5.1 CSR (compressed sparse row)

Instead of a list of neighbours per node, CSR stores:
- one flat array per column (all roads, sorted by `from_node`), and
- one extra array **`offsets`**: the items of group `u` are at positions `offsets[u] … offsets[u+1]−1`.

**How `offsets` is built** (`offsets_from_sorted_keys`):
1. **Count** the items per group (a sequential loop into an `Array`).
2. **Exclusive prefix sum** of the counts with `Seq.scan op+ 0`: each entry becomes the sum of all counts before it.
3. **Append the total**, so `offsets` has one more entry than there are groups.

Worked example: 4 nodes, roads sorted by `from_node` = `[0, 0, 1, 2, 2]`.

| | node 0 | node 1 | node 2 | node 3 | end |
|---|---|---|---|---|---|
| counts | 2 | 1 | 2 | 0 | |
| offsets | 0 | 2 | 3 | 5 | 5 |

Node 2's roads are positions 3 … 4. Node 3 has no roads (range 5 … 4 is empty).

**Why CSR:** it is compact (no pointers), cache-friendly, and every node's roads are found in O(1).
It is also easy to build in parallel (the prefix sum is a standard parallel primitive), and read-only
sequences can be shared safely by all workers.

### 5.2 The two records

**`graph`** — the road network, CSR by `from_node`. **Link ID = position** in these sequences.

| Field | Type | Meaning |
|---|---|---|
| `num_nodes`, `num_links`, `num_zones` | int | N, M, Z |
| `first_thru` | int | nodes `0 … first_thru−1` are centroids (start/end only) |
| `offsets` | `int Seq.t` (N+1) | roads leaving `u`: `offsets[u] … offsets[u+1]−1` |
| `from_node`, `to_node` | `int Seq.t` (M) | road endpoints |
| `time` | `real Seq.t` (M) | free-flow travel time (edge weight) |
| `capacity`, `b`, `power` | `real Seq.t` (M) | kept for Frank–Wolfe; unused by AON |

**`demand`** — the OD table, CSR by origin.

| Field | Type | Meaning |
|---|---|---|
| `num_zones`, `num_pairs` | int | Z, P |
| `offsets` | `int Seq.t` (Z+1) | pairs of origin `orig`: `offsets[orig] … offsets[orig+1]−1` |
| `dest` | `int Seq.t` (P) | destination zone |
| `trips` | `real Seq.t` (P) | number of trips |

The origin column is read only to build `offsets` and is then dropped (the range a pair is in tells its origin).

**Accessors:** `Network.out_links g u` returns `(lo, hi)` for node `u`'s roads, and
`Network.pairs_of d orig` returns `(lo, hi)` for origin `orig`'s pairs (positions `lo … hi−1`).

Read-only inputs are `Seq.t`. Per-search working memory (distances, predecessors, heap) will be
mutable `Array`s, added in M3.

### 5.3 How the loader reads a file

1. **Read all words.** `ReadFile.contentsSeq` reads the file; `ParseFile.tokens Char.isSpace`
   splits it into words.
2. **Word-position rule.** With H header words and C words per record, column `c` of record `k`
   is word **`H + C·k + c`**. So each column can be built with one `Seq.tabulate`, every
   record independently (in parallel).

   | File | H (header words) | C (words per record) | Example |
   |---|---|---|---|
   | `.graph` | 5: `AON_GRAPH N M Z FIRST_THRU` | 6: `from to time capacity b power` | `time` of link e = word `5 + 6e + 2` |
   | `.demand` | 3: `AON_DEMAND Z P` | 3: `origin dest trips` | `trips` of pair k = word `3 + 3k + 2` |

3. **Build `offsets`** from `from_node` (N groups) or the origin column (Z groups).

### 5.4 Error checks

The loader stops with a message naming the file if:
- the first word is not the tag (`AON_GRAPH` / `AON_DEMAND`);
- the number of words is not exactly `5 + 6·M` (graph) or `3 + 3·P` (demand);
- a word is not a valid integer / real (the message gives the word index and the bad word);
- a `from_node` / origin is out of range or **not sorted**;
- a `to_node` / `dest` is out of range;
- the graph and demand files disagree on the number of zones (checked in `main.sml`).

**Note on reals.** mpllib's `ParseFile.parseReal` builds a number digit by digit, so it can differ
from Python's value in the last binary digit (about 1e-16 relative). This does not affect the
printed summaries, but the checker (M4) must compare flows **with a tolerance**, not exactly.

### 5.5 Program and output

`src/main.sml` takes the file prefix, loads both files (timing the load), and prints a summary
that matches the converter's. AON itself is added in M3/M5; loading is never part of the AON timing.

```bash
make main
./main @mpl procs 1 -- data/processed/SiouxFalls
```

Expected output (the load time will vary):
```
Loaded data/processed/SiouxFalls in 0.00XXs
  nodes 24   links 76   zones 24   first_thru (0-based) 0
  OD pairs 528   total trips 360600.00
  sum of free-flow times 314.0000
  max out-degree 5   origins with trips 24
  links leaving node 0 (id: from -> to, time):
    0: 0 -> 1, 6.0000
    1: 0 -> 2, 4.0000
```

### 5.6 Expected results

| Network | nodes | links | zones | first_thru | OD pairs | total trips | sum time | max out-deg | origins w/ trips |
|---|---|---|---|---|---|---|---|---|---|
| SiouxFalls | 24 | 76 | 24 | 0 | 528 | 360600.00 | 314.0000 | 5 | 24 |
| Anaheim | 416 | 914 | 38 | 38 | 1406 | 104694.40 | 806.4710 | 6 | 38 |

Links leaving node 0: SiouxFalls `0 -> 1 (6)`, `0 -> 2 (4)`; Anaheim `0 -> 116 (1.0905)`.

The first seven columns must equal the converter's summary for the same network (Section 4.5).
Anaheim is not in `data/raw/` yet.

---

## 6. Sequential baseline (M3)

**In one sentence:** `src/seq/AonSeq.sml` runs all-or-nothing assignment one origin at a time
(Dijkstra, then tree loading), and `src/main.sml` benchmarks it and checks the result.
Everything here is **sequential**.

### 6.1 The program in three phases

`./main` runs three phases. Each one is timed **separately** with `Util.getTime`.

| Phase | What it does | Part of the benchmark? |
|---|---|---|
| 1. Load | Reads `<prefix>.graph` and `<prefix>.demand`; prints the load time and a one-line summary. | No (timed for information only) |
| 2. AON | Runs `AonSeq.aon (g, d)` **R times** (`-repeat R`, default 5). The timer wraps only the `aon` call. Prints each run, then the **median**, **min** and **mean**. | **Yes — the only benchmarked part** |
| 3. Checks | Computes the total travel time two ways and the flow-conservation error; prints PASS/FAIL. | No (timed for information only) |

- **Why repeat and report the median:** a single run can be slowed down by things outside the
  program (other jobs, the first run warming up caches). The median of several runs is a more
  stable number; min and mean are printed alongside it.
- The flow array from the **last** run is the one that is checked.
- For networks with at most 20 roads (the tiny tests), the flow on every road is also printed.

### 6.2 The checks

All checks are sequential and never part of the AON time.

**1. Total travel time, two ways (`total_travel_time` vs `total_trip_time`)**
- **Per road:** sum over all roads of `time × flow`.
- **Per trip:** sum over all OD pairs of `trips × dist[dest]`, where `dist` comes from a fresh Dijkstra run.
- Every trip pays exactly its shortest-path time, so the two totals must be equal
  (relative tolerance 1e-9). Both totals are the same **however ties are broken** (when two
  paths are equally short, either is correct).
- **What it catches:** **loading bugs**: trips put on the wrong roads, lost, or counted twice.
- **What it does not catch:** **shortest-path bugs**. The per-trip side uses our own Dijkstra,
  so a wrong Dijkstra makes both sides wrong in the same way. Shortest paths are confirmed by
  comparing the total with **known numbers** (table below).

**2. Flow conservation (`conservation_error`)**
- At every node `v`: `net[v] = (flow out − flow in) − (trips starting at v − trips ending at v)`.
- One formula covers three rules: trips leave their origins, trips arrive at their destinations,
  and at every other node flow in = flow out. So `net[v]` must be about 0 everywhere.
- The largest `|net[v]|` must be at most `1e-9 × max(1, total trips)`. The tolerance is relative,
  so it also works on large networks with decimal trip counts.
- It is kept sequential on purpose: many roads share a node, so a parallel loop updating
  `net[v]` would race.

**What is not compared: road-by-road flows.** When two paths are equally short, two correct
programs may pick different ones, and then the flows on individual roads differ. Sioux Falls has
**23 tied (origin, node) pairs**, so road-by-road flows are only compared on the tiny tests, where
there are no ties.

### 6.3 Commands

```bash
make main
./main @mpl procs 1 -- tests/tiny/guide -repeat 1
./main @mpl procs 1 -- data/processed/SiouxFalls -repeat 5
./main @mpl procs 1 -- data/processed/Anaheim -repeat 5
```

### 6.4 Expected results

| Network | Per road = per trip | Conservation | Flows |
|---|---|---|---|
| tests/tiny/guide | 3750.0 | PASS (0.0) | 300, 350, 0, 600, 0, 500 |
| SiouxFalls | 3176000.0 | PASS | — |
| Anaheim | (no reference yet; per road must equal per trip) | PASS | — |

See `tests/tiny/README.md` for the hand-solved guide example.

---

## 7. Checker (M4)

*To be completed in Milestone 4.*

---

## 8. Parallel AON (M5–M6)

*To be completed in Milestones 5 and 6.*

---

## 9. Experiments and results (M7)

*To be completed in Milestone 7.*

---

## 10. How to build and run

```bash
cd /scratch/ltl2113/Parallel_Algo/Parallel_AON
cp -r ../hw6/lib .                                   # only if lib/ is missing
make data                                            # TNTP -> data/processed/
make main                                            # build ./main
make MPL=../bin/mpl main                             # same, if mpl is not on PATH

# Load, benchmark sequential AON R times (default 5), check
./main @mpl procs 1 -- <prefix> [-repeat R]
./main @mpl procs 1 -- tests/tiny/guide -repeat 1
./main @mpl procs 1 -- data/processed/SiouxFalls -repeat 5
./main @mpl procs 1 -- data/processed/Anaheim -repeat 5   # after converting Anaheim

make test                                            # build ./test (tests later)
```

`<prefix>` is the path without extension; the program reads `<prefix>.graph` and `<prefix>.demand`.

Expected load summary:

| Network | nodes | links | zones | OD pairs | total trips |
|---|---|---|---|---|---|
| SiouxFalls | 24 | 76 | 24 | 528 | 360600.00 |
| Anaheim | 416 | 914 | 38 | 1406 | 104694.40 |

Expected AON checks:

| Network | Per road = per trip | Conservation | Flows |
|---|---|---|---|
| tests/tiny/guide | 3750.0 | PASS (0.0) | 300, 350, 0, 600, 0, 500 |
| SiouxFalls | 3176000.0 | PASS | — |
| Anaheim | (no reference yet; per road must equal per trip) | PASS | — |
