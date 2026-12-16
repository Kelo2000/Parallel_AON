(* Delta-stepping, built on the BF-single-pass round.

   Pending entries (node, distance it was added with) form a pool. Each step drops old
   copies, finds the closest distance bucket (bucket number = floor (distance / delta)),
   runs one parallel BF round on the entries of that bucket only, and puts the new entries
   back into the pool. New entries that fall into the same bucket are picked up by the next
   step, so a bucket is repeated until it is empty. Parents are recorded during the rounds
   exactly as in BF-single-pass; the round counter runs across all buckets, so a parent
   always finishes in an earlier round than its child. Final distances are correct for any
   delta; delta only changes how much repeated work is done. Small delta behaves like
   Dijkstra, a very large delta like Bellman-Ford. *)

structure DeltaStepping =
struct

  (* runs the search; returns distances, parent roads, and the round in which each
     node got its final parent *)
  fun delta_core (delta: real) (g: Network.graph, orig: int)
      : real Array.array * int Array.array * int Array.array =
    let
      val n = #num_nodes g
      val dist      = Array.array (n, Real.posInf)
      val pred_link = Array.array (n, ~1)
      val fin_round = Array.array (n, ~1)
      val _ = Array.update (dist, orig, 0.0)
      val _ = Array.update (fin_round, orig, 0)

      fun bucket x = Real.floor (x / delta)

      (* keep only entries that still hold their node's current distance *)
      fun fresh (nodes, vals) =
        let
          val keep = Seq.filter (fn i => not (Array.sub (dist, Seq.nth nodes i) < Seq.nth vals i))
                                (Seq.tabulate (fn i => i) (Seq.length nodes))
        in
          (Seq.map (Seq.nth nodes) keep, Seq.map (Seq.nth vals) keep)
        end

      fun loop (r, pool_nodes, pool_vals) =
        let
          val (nodes, vals) = fresh (pool_nodes, pool_vals)
        in
          if Seq.length nodes = 0 then ()
          else
            let
              (* the closest non-empty bucket *)
              val b    = bucket (Seq.reduce Real.min Real.posInf vals)
              val idx  = Seq.tabulate (fn i => i) (Seq.length nodes)
              val cur  = Seq.filter (fn i => bucket (Seq.nth vals i) = b) idx
              val rest = Seq.filter (fn i => bucket (Seq.nth vals i) <> b) idx

              (* one parallel round on that bucket only, exactly as in BF-single-pass *)
              val (new_nodes, new_vals) =
                FrontierBFSinglePass.bf_round
                  (g, orig, r, dist, pred_link, fin_round,
                   Seq.map (Seq.nth nodes) cur, Seq.map (Seq.nth vals) cur)
            in
              (* unprocessed entries plus the new ones form the next pool *)
              loop (r + 1,
                    Seq.append (Seq.map (Seq.nth nodes) rest, new_nodes),
                    Seq.append (Seq.map (Seq.nth vals)  rest, new_vals))
            end
        end
    in
      loop (1, Seq.fromList [orig], Seq.fromList [0.0]);
      (dist, pred_link, fin_round)
    end

  (* same shape as dijkstra, for load by tree *)
  fun delta_search (delta: real) (g: Network.graph, orig: int)
      : real Array.array * int Array.array * int Array.array * int =
    let
      val (dist, pred_link, fin_round) = delta_core delta (g, orig)
      val (order, count) = FrontierBFSinglePass.build_order (dist, fin_round)
    in
      (dist, pred_link, order, count)
    end

  (* distances and parent roads only, for load by path *)
  fun delta_tree (delta: real) (g: Network.graph, orig: int)
      : real Array.array * int Array.array =
    let val (dist, pred_link, _) = delta_core delta (g, orig)
    in (dist, pred_link) end

end
