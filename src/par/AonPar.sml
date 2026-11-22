(* AonPar.sml — Milestone 5 (Level 1). Parallel only.
   Runs origins in parallel; each origin uses a SEARCH (sequential Dijkstra
   at first) and adds its flows into one shared array with AtomicAdd.
   Must give the same flows as AonSeq at every worker count. TODO. *)
