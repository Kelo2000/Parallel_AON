# Tiny hand-solved networks

## `guide` — the A–E example from the tree-loading guide

Files: `guide.graph`, `guide.demand` (same format as `data/processed/`).
Nodes: A=0, B=1, C=2, D=3, E=4. `FIRST_THRU = 0` (no centroid rule).

### Roads (link ID = line position)

| ID | road | time |
|---|---|---|
| 0 | A → C | 2 |
| 1 | B → C | 1 |
| 2 | B → D | 5 |
| 3 | C → D | 3 |
| 4 | C → E | 6 |
| 5 | D → E | 2 |

### OD demand

| origin | dest | trips |
|---|---|---|
| A (0) | D (3) | 100 |
| A (0) | E (4) | 200 |
| B (1) | C (2) | 50 |
| B (1) | E (4) | 300 |

### Expected results

**Dijkstra from origin 0 (A):**
- dist: A=0, C=2, D=5, E=7 (B unreachable: `posInf`)
- pred_link: C=0, D=3, E=5
- settle order: 0, 2, 3, 4 (count = 4)

**Dijkstra from origin 1 (B):** dist C=1, D=4 (via C, not the direct road of 5), E=6; settle order 1, 2, 3, 4.

**Flows by road ID 0..5:**

| ID | 0 | 1 | 2 | 3 | 4 | 5 |
|---|---|---|---|---|---|---|
| flow | 300 | 350 | 0 | 600 | 0 | 500 |

- From A: 100 + 200 use A→C; both use C→D; 200 use D→E.
- From B: 50 + 300 use B→C; 300 use C→D and D→E.

**Total travel time = 3750**
- by roads: 300·2 + 350·1 + 600·3 + 500·2 = 3750
- by trips: 100·5 + 200·7 + 50·1 + 300·6 = 3750

### Command

```bash
./main @mpl procs 1 -- tests/tiny/guide
```
