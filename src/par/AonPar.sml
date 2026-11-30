(* AonPar.sml — Parallel AON, Level 1: origins in parallel.
   ---------------------------------------------------------------------
   The idea
   ---------------------------------------------------------------------
   Same as AonSeq.aon, except the origins run AT THE SAME TIME.
   - Each origin calls AonSeq.dijkstra, which makes its OWN dist,
     pred_link, order and heap  -> private, no sharing.
   - Each origin's load_tree_par makes its OWN carry -> private.
   - The ONLY shared data is `flow`: two origins may add to the same road
     at the same moment. So only flow updates use atomic_add.

   Determinism: with decimal trips, the order of atomic adds changes
   between runs, so the last digits of flow may differ. Whole-number
   trips (e.g. Sioux Falls) give exactly the same result every run.

   Reused from AonSeq (unchanged): heap, dijkstra, and the checks.
*)

structure AonPar =
struct

  (* ================================================================== *)
  (* 0. atomic add on a real array: a[i] += x, safely            *)
  (* ================================================================== *)
  (* Built from compare-and-swap (CAS) + retry:
     1. old  = a[i]
     2. new  = old + x
     3. seen = MLton.Parallel.arrayCompareAndSwap (a, i) (old, new)
              (swaps only if a[i] is still `old`; returns what was there)
     4. if Real.== (seen, old) then done        (the swap happened)
        else go back to 1                        (someone changed a[i]; retry)
     Note: use Real.== to compare reals; plain `=` does not work on reals. *)
  fun atomic_add (a: real Array.array, i: int, x: real) : unit =
    let
      val old  = Array.sub (a, i)                                      (* 1. read *)
      val new  = old + x                                               (* 2. compute *)
      val seen = MLton.Parallel.arrayCompareAndSwap (a, i) (old, new)  (* 3. try to swap *)
    in
      if Real.== (seen, old) then ()                                   (* 4a. it worked *)
      else atomic_add (a, i, x)                                        (* 4b. retry *)
    end


  (* ================================================================== *)
  (* 1. load one origin's trips, with atomic flow updates        *)
  (* ================================================================== *)
  (* Same as AonSeq.load_tree, with ONE change:
       add (flow, r, c)        ->  atomic_add (flow, r, c)     (flow is shared)
       add (carry, parent, c)  ->  unchanged                   (carry is private)
     Steps:
     1. carry = array of num_nodes 0.0
     2. for each OD pair k of orig: carry[dest[k]] += trips[k]
     3. for i = count-1 down to 1:
          v = order[i], r = pred_link[v], c = carry[v]
          atomic_add (flow, r, c)
          carry[from_node[r]] += c                                     *)
  fun load_tree_par (g: Network.graph, d: Network.demand, orig: int,
                     pred_link: int Array.array, order: int Array.array,
                     count: int, flow: real Array.array) : unit =
    let
      val carry = Array.array (#num_nodes g, 0.0)

      (* a[i] += x, normal (not atomic): only for private arrays *)
      fun add (a: real Array.array, i: int, x: real) =
        Array.update (a, i, Array.sub (a, i) + x)

      val (lo, hi) = Network.pairs_of d orig
      val _ = Util.for (lo, hi) (fn k =>
                add (carry, Seq.nth (#dest d) k, Seq.nth (#trips d) k))

      fun back i =
        if i < 1 then ()                               (* reached the origin: stop *)
        else
          let
            val v      = Array.sub (order, i)          (* current node at this step *)
            val r      = Array.sub (pred_link, v)      (* road v arrived on *)
            val c      = Array.sub (carry, v)          (* trips into v *)
            val parent = Seq.nth (#from_node g) r      (* prev node: where that road r starts *)
          in
            atomic_add (flow, r, c);       (* WAS: add (flow, r, c) *)
            add (carry, parent, c);        (* unchanged: carry is private *)
            back (i - 1)
          end
    in
      back (count - 1)
    end


  (* ================================================================== *)
  (* 2. — the full parallel AON                                     *)
  (* ================================================================== *)
  (* Same as AonSeq.aon, with ONE change: the origin loop is parallel.
     Steps:
     1. flow = array of num_links 0.0            (one shared array)
     2. do_origin orig:
          if orig has OD pairs (lo < hi in Network.pairs_of d orig):
            (_, pred_link, order, count) = AonSeq.dijkstra (g, orig)
            load_tree_par (g, d, orig, pred_link, order, count, flow)
     3. PARALLEL for orig = 0 .. num_zones-1: do_origin orig
          (sequential version was: Util.for (0, z) do_origin)
          Use the library's parallel-for; find its exact name with
            grep -rn "fun parfor" lib/
          If it takes a grain size, use 1 (each origin is a big task).
     4. return flow                                                    *)
  fun aon_par (g: Network.graph, d: Network.demand) : real Array.array =
    let
      val m = #num_links g
      val z = #num_zones d

      val flow = Array.array (m, 0.0)      (* ONE shared array for all origins *)

      fun do_origin orig =
        let
          val (lo, hi) = Network.pairs_of d orig
        in
          if lo < hi then
            let val (_, pred_link, order, count) = AonSeq.dijkstra (g, orig)
            in load_tree_par (g, d, orig, pred_link, order, count, flow)
            end
          else ()
        end
    in
      ForkJoin.parfor 1 (0, z) do_origin;    (* WAS: Util.for (0, z) do_origin *)
      flow
    end


    

end
