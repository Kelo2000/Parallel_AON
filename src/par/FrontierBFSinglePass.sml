(* FrontierBFSinglePass.sml — frontier Bellman–Ford from one origin. Parallel only.

   The search runs in parallel rounds over the frontier, the nodes whose
   distance just improved. The frontier is two arrays, frontier_nodes and
   frontier_vals (the distance a node had when it was added). A node may be in
   it more than once; an old copy (dist[u] < its value) is skipped.

   Each round gives every frontier entry one output slot per road leaving its
   node, reserved with an exclusive prefix sum of the out-degrees, so no two
   tasks write the same slot. dist is only lowered through write_min (CAS).
   Zones other than the origin are reached but not expanded (centroid rule).

   Parents are recorded during the rounds ("single pass"): after a round, the
   one slot whose value equals dist[v] sets pred_link[v] and fin_round[v]. A
   parent always gets its final distance in an earlier round than its child,
   so sorting the reached nodes by distance, then by fin_round, puts parents
   first. bf_search returns the same shape as AonSeq.dijkstra
   (Search.search_fn); bf_tree returns only (dist, pred_link). *)

structure FrontierBFSinglePass =
struct

  (* ------------------------------------------------------------------ *)
  (* write_min: dist[v] := min (dist[v], nd), atomically                *)
  (* ------------------------------------------------------------------ *)
  (* Lowers dist[v] to nd with CAS if nd is smaller; true if this call lowered it. *)
  fun write_min (dist: real Array.array, v: int, nd: real) : bool =
    let
      val old = Array.sub (dist, v)
    in
      if nd >= old then false
      else
        let
          val seen = MLton.Parallel.arrayCompareAndSwap (dist, v) (old, nd)
        in
          if Real.== (seen, old) then true
          else write_min (dist, v, nd)
        end
    end


  (* ------------------------------------------------------------------ *)
  (* bf_round: one parallel round, frontier -> next frontier            *)
  (* ------------------------------------------------------------------ *)
  (* One parallel round: relaxes every frontier entry, records parents, and
     returns the next frontier (nodes, values). *)
  fun bf_round (g: Network.graph, orig: int, r: int, dist: real Array.array,
                pred_link: int Array.array, fin_round: int Array.array,
                frontier_nodes: int Seq.t, frontier_vals: real Seq.t)
      : int Seq.t * real Seq.t =
    let
      (* one output slot per road of the frontier *)
      fun degree u = let val (lo, hi) = Network.out_links g u in hi - lo end
      val (start, total) = Seq.scan op+ 0 (Seq.map degree frontier_nodes)
      val out_nodes = Array.array (total, ~1)            (* ~1 means empty slot *)
      val out_vals  = Array.array (total, Real.posInf)
      val out_roads = Array.array (total, ~1)            (* road that made the improvement *)

      (* relax frontier entry i: try all roads of its node *)
      fun relax i =
        let
          val u  = Seq.nth frontier_nodes i
          val du = Array.sub (dist, u)                    (* read once, used for every road *)
          val (lo, hi) = Network.out_links g u
          fun loop e =
            if e >= hi then ()
            else
              let
                val v    = Seq.nth (#to_node g) e
                val nd   = du + Seq.nth (#time g) e
                val slot = Seq.nth start i + (e - lo)    (* this road's own slot *)
              in
                (if write_min (dist, v, nd) then
                   ( Array.update (out_nodes, slot, v)
                   ; Array.update (out_vals,  slot, nd)
                   ; Array.update (out_roads, slot, e) )
                 else ());
                loop (e + 1)
              end
        in
          if du < Seq.nth frontier_vals i then ()                (* old copy: skip *)
          else if u < #first_thru g andalso u <> orig then ()    (* other zone: skip *)
          else loop lo
        end

      (* all frontier entries at the same time *)
      val _ = ForkJoin.parfor 1 (0, Seq.length frontier_nodes) relax

      (* slots that got a node *)
      val filled = Seq.filter (fn k => Array.sub (out_nodes, k) <> ~1)
                              (Seq.tabulate (fn k => k) total)

      (* the round is over and dist no longer changes; for each improved node, the slot
         whose value equals its distance tells us the road it arrived on *)
      val _ = ForkJoin.parfor 1 (0, Seq.length filled) (fn j =>
                let
                  val k = Seq.nth filled j
                  val v = Array.sub (out_nodes, k)
                in
                  if Real.== (Array.sub (out_vals, k), Array.sub (dist, v)) then
                    ( Array.update (pred_link, v, Array.sub (out_roads, k))
                    ; Array.update (fin_round, v, r) )
                  else ()
                end)
    in
      ( Seq.map (fn k => Array.sub (out_nodes, k)) filled,
        Seq.map (fn k => Array.sub (out_vals,  k)) filled )
    end


  (* ------------------------------------------------------------------ *)
  (* build_order: reached nodes, parents before children                *)
  (* ------------------------------------------------------------------ *)
  (* Reached nodes sorted by distance, then by fin_round, so parents come before
     children; returns (order, count). *)
  fun build_order (dist: real Array.array, fin_round: int Array.array)
      : int Array.array * int =
    let
      val n = Array.length dist
      val reached = Seq.filter (fn v => Array.sub (dist, v) < Real.posInf)
                               (Seq.tabulate (fn v => v) n)
      (* closer first; on a tie, the earlier round first *)
      fun cmp (a, b) =
        case Real.compare (Array.sub (dist, a), Array.sub (dist, b)) of
          EQUAL => Int.compare (Array.sub (fin_round, a), Array.sub (fin_round, b))
        | other => other
      val sorted = Mergesort.sort cmp reached
      val count  = Seq.length sorted
    in
      (Array.tabulate (count, fn i => Seq.nth sorted i), count)
    end


  (* ------------------------------------------------------------------ *)
  (* bf_rounds: the rounds alone, shared by bf_tree and bf_search       *)
  (* ------------------------------------------------------------------ *)
  (* Runs rounds from the origin until the frontier is empty; returns
     (dist, pred_link, fin_round). *)
  fun bf_rounds (g: Network.graph, orig: int)
      : real Array.array * int Array.array * int Array.array =
    let
      val n = #num_nodes g

      (* every node starts unreached, except the origin at distance 0 *)
      val dist      = Array.array (n, Real.posInf)
      val pred_link = Array.array (n, ~1)
      val fin_round = Array.array (n, ~1)
      val _ = Array.update (dist, orig, 0.0)
      val _ = Array.update (fin_round, orig, 0)

      (* keep running rounds until a round finds nothing new to improve *)
      fun rounds (r, frontier_nodes, frontier_vals) =
        if Seq.length frontier_nodes = 0 then ()
        else
          let val (next_nodes, next_vals) =
                bf_round (g, orig, r, dist, pred_link, fin_round,
                          frontier_nodes, frontier_vals)
          in rounds (r + 1, next_nodes, next_vals) end

      (* the first frontier is just the origin *)
      val _ = rounds (1, Seq.fromList [orig], Seq.fromList [0.0])
    in
      (dist, pred_link, fin_round)
    end


  (* ------------------------------------------------------------------ *)
  (* bf_tree: the search alone, for path-by-path loading                *)
  (* ------------------------------------------------------------------ *)
  (* the search alone: distances and parent roads, without the walking order *)
  fun bf_tree (g: Network.graph, orig: int) : real Array.array * int Array.array =
    let val (dist, pred_link, _) = bf_rounds (g, orig)
    in (dist, pred_link) end


  (* ------------------------------------------------------------------ *)
  (* bf_search: the full search, same shape as dijkstra                 *)
  (* ------------------------------------------------------------------ *)
  (* search plus walking order, same shape as dijkstra (used by tree loading) *)
  fun bf_search (g: Network.graph, orig: int)
      : real Array.array * int Array.array * int Array.array * int =
    let
      val (dist, pred_link, fin_round) = bf_rounds (g, orig)
      val (order, count) = build_order (dist, fin_round)
    in
      (dist, pred_link, order, count)
    end

end
