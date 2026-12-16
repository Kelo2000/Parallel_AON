(* AonPar.sml — parallel AON, Level 1: origins in parallel. Parallel only.

   Same as AonSeq.aon, but the origins run at the same time. Each origin runs
   its own search on fresh arrays and has its own carry array, so nothing is
   shared except `flow`, which every origin adds to with atomic_add (CAS).
   The search inside each origin is a parameter (Search.search_fn): Dijkstra,
   frontier Bellman–Ford or Δ-stepping.

   With decimal trips the order of the atomic adds changes between runs, so
   the last digits of flow may differ; whole-number trips give the same result
   every run. *)

structure AonPar =
struct

  (* ================================================================== *)
  (* Atomic add on a real array: a[i] += x, safely                       *)
  (* ================================================================== *)
  (* a[i] += x with compare-and-swap; retries if another task changed a[i] first. *)
  fun atomic_add (a: real Array.array, i: int, x: real) : unit =
    let
      val old  = Array.sub (a, i)                                      (* read *)
      val new  = old + x                                               (* compute *)
      val seen = MLton.Parallel.arrayCompareAndSwap (a, i) (old, new)  (* try to swap *)
    in
      if Real.== (seen, old) then ()                                   (* it worked *)
      else atomic_add (a, i, x)                                        (* retry *)
    end


  (* Loads orig's trips path by path, walking back from each destination; it needs
     only pred_link, not the settle order. *)
  fun load_paths_par (g: Network.graph, d: Network.demand, orig: int,
                      pred_link: int Array.array, flow: real Array.array) : unit =
    let
      val n = #num_nodes g
      val (lo, hi) = Network.pairs_of d orig

      (* follow parent roads from v back to the origin, adding q trips to each road;
         steps guards against a broken tree, which would otherwise loop forever *)
      fun walk (v, q, steps) =
        if v = orig then ()
        else if steps > n then raise Fail ("path from origin " ^ Int.toString orig ^ " has a loop")
        else
          let val e = Array.sub (pred_link, v)
          in
            if e = ~1 then raise Fail ("no parent road for node " ^ Int.toString v)
            else ( atomic_add (flow, e, q)
                 ; walk (Seq.nth (#from_node g) e, q, steps + 1) )
          end
    in
      Util.for (lo, hi) (fn k => walk (Seq.nth (#dest d) k, Seq.nth (#trips d) k, 0))
    end

  (* Like aon_par, but each origin loads its trips path by path. *)
  fun aon_par_paths (g: Network.graph, d: Network.demand,
                     tree: Network.graph * int -> real Array.array * int Array.array)
      : real Array.array =
    let
      val flow = Array.array (#num_links g, 0.0)
      fun do_origin orig =
        let val (lo, hi) = Network.pairs_of d orig
        in
          if lo < hi then
            let val (_, pred_link) = tree (g, orig)
            in load_paths_par (g, d, orig, pred_link, flow) end
          else ()
        end
    in
      ForkJoin.parfor 1 (0, #num_zones d) do_origin;
      flow
    end


  (* ================================================================== *)
  (* Load one origin's trips, with atomic flow updates                    *)
  (* ================================================================== *)
  (* Like AonSeq.load_tree, with a private carry array and atomic adds into
     the shared flow. *)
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
  (* The full parallel AON                                               *)
  (* ================================================================== *)
  (* Parallel AON: every origin in parallel (grain 1, each origin is a big task),
     running `search` and then loading its tree. *)
  fun aon_par (g: Network.graph, d: Network.demand, search: Search.search_fn)
      : real Array.array =
    let
      val m = #num_links g
      val z = #num_zones d

      val flow = Array.array (m, 0.0)      (* ONE shared array for all origins *)

      fun do_origin orig =
        let
          val (lo, hi) = Network.pairs_of d orig
        in
          if lo < hi then
            let val (_, pred_link, order, count) = search (g, orig)
            in load_tree_par (g, d, orig, pred_link, order, count, flow)
            end
          else ()
        end
    in
      ForkJoin.parfor 1 (0, z) do_origin;    (* WAS: Util.for (0, z) do_origin *)
      flow
    end

end
