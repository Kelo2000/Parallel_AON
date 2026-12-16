(* AonSeq.sml — sequential all-or-nothing (AON) assignment. Sequential only.

   For each origin that has trips, Dijkstra builds a shortest-path tree (dist,
   pred_link, and the settle order), then load_tree puts the origin's trips on
   the tree: it walks the settle order backwards and passes each node's trips
   onto the road it was reached by.

   The per-origin arrays (dist, pred_link, order, carry, heap) live in one
   workspace that is allocated once per AON run and reused for every origin.
   A program that never forks keeps everything in MaPLe's root heap, which is
   not collected, so fresh arrays per origin piled up garbage (11.6 GB peak on
   ChicagoRegional, against 0.3 GB with the workspace). The parallel AON runs
   many origins at once and calls `dijkstra`, the same search on fresh arrays.

   The checks are run after the AON and never timed. total_travel_time (per
   road) must equal total_trip_time (per trip); conservation_error must be ~0.
   Known totals: tests/tiny/guide 3750.0, Sioux Falls 3176000.0. *)

structure AonSeq =
struct

  (* ================================================================== *)
  (* Piece 1 — binary min-heap of (distance, node)                       *)
  (* ================================================================== *)
  (* The heap lives in two parallel arrays: keys[i] (distance) and
     nodes[i] (node), for positions 0 .. !size-1. Position 0 is the minimum.
     Position i has children 2i+1 and 2i+2, and parent (i-1) div 2.*)

  type heap = { keys : real Array.array,   (* distance at each heap position *)
                nodes : int Array.array,   (* node at each heap position *)
                size : int ref }           (* number of entries in use *)

  fun heap_new (capacity: int) : heap =
    { keys  = Array.array (capacity, 0.0)
    , nodes = Array.array (capacity, 0)
    , size  = ref 0 }

  fun heap_is_empty (h: heap) : bool =
    !(#size h) = 0

  (* Swap the entries at positions i and j (both keys and nodes)*)
  fun heap_swap (h: heap, i: int, j: int) : unit =
    let
      val keys  = #keys h
      val nodes = #nodes h
      val ki = Array.sub (keys, i)     (* save position i *)
      val ni = Array.sub (nodes, i)
    in
      Array.update (keys, i, Array.sub (keys, j));    (* j -> i *)
      Array.update (nodes, i, Array.sub (nodes, j));
      Array.update (keys, j, ki);                     (* saved -> j *)
      Array.update (nodes, j, ni)
    end

  (* Move the entry at position i up while it is smaller than its parent*)
  fun heap_sift_up (h: heap, i: int) : unit =
    if i = 0 then ()                                 (* at the root: stop *)
    else
      let
        val keys = #keys h
        val p = (i - 1) div 2                        (* parent position *)
      in
        if Array.sub (keys, i) < Array.sub (keys, p) then
          (heap_swap (h, i, p); heap_sift_up (h, p)) (* move up, continue *)
        else ()                                      (* rule holds: stop *)
      end

  (* Move the entry at position i down while a child is smaller *)
  fun heap_sift_down (h: heap, i: int) : unit =
    let
      val keys = #keys h
      val n = !(#size h)
      fun key j = Array.sub (keys, j)
      val l = 2 * i + 1                              (* left child *)
      val r = 2 * i + 2                              (* right child *)
      val s1 = if l < n andalso key l < key i  then l else i
      val s2 = if r < n andalso key r < key s1 then r else s1
    in
      if s2 <> i then
        (heap_swap (h, i, s2); heap_sift_down (h, s2))   (* move down, continue *)
      else ()                                            (* rule holds: stop *)
    end

  (* Add (key, v)*)
  fun heap_push (h: heap, key: real, v: int) : unit =
    let
      val i = !(#size h)                 (* first free position *)
    in
      Array.update (#keys h, i, key);
      Array.update (#nodes h, i, v);
      #size h := i + 1;
      heap_sift_up (h, i)
    end

  (* Remove and return the entry with the smallest key*)
  fun heap_pop_min (h: heap) : real * int =
    if !(#size h) = 0 then raise Fail "heap_pop_min: empty heap"
    else
      let
        val keys  = #keys h
        val nodes = #nodes h
        val k0 = Array.sub (keys, 0)                 
        val n0 = Array.sub (nodes, 0)
        val last = !(#size h) - 1
      in
        Array.update (keys, 0, Array.sub (keys, last));   (* last -> top *)
        Array.update (nodes, 0, Array.sub (nodes, last));
        #size h := last;
        heap_sift_down (h, 0);
        (k0, n0)                                          (* return *)
      end


  (* ================================================================== *)
  (* Piece 2 — Dijkstra from one origin                                  *)
  (* ================================================================== *)
  (* Dijkstra from orig into the given arrays (dist all posInf, heap empty).
     Returns count; order[0 .. count-1] holds the nodes in settle order. *)
  fun dijkstra_into (dist: real Array.array, pred_link: int Array.array,
                     order: int Array.array, h: heap)
                    (g: Network.graph, orig: int) : int =
    let
      val count = ref 0

      (* Try to improve v using road e, which leaves u (du = dist[u]). *)
      fun relax (du, e) =
        let
          val v        = Seq.nth (#to_node g) e
          val new_cost = du + Seq.nth (#time g) e
        in
          if new_cost < Array.sub (dist, v) then
            ( Array.update (dist, v, new_cost)
            ; Array.update (pred_link, v, e)
            ; heap_push (h, new_cost, v) )
          else ()
        end

      (* Relax all roads leaving u. dist[u] is final here, so read it once. *)
      fun expand u =
        let
          val (lo, hi) = Network.out_links g u
          val du = Array.sub (dist, u)
          fun loop e =
            if e >= hi then ()
            else (relax (du, e); loop (e + 1))
        in
          loop lo
        end

      (* u's distance is final: record it, then expand (unless centroid). *)
      fun settle u =
        ( Array.update (order, !count, u)
        ; count := !count + 1
        ; if u < #first_thru g andalso u <> orig then ()
          else expand u )

      (* Main loop: pop the closest node until the heap is empty. *)
      fun loop () =
        if heap_is_empty h then ()
        else
          let
            val (k, u) = heap_pop_min h
          in
            (if k > Array.sub (dist, u) then ()   (* old entry: skip *)
             else settle u);
            loop ()
          end
    in
      Array.update (dist, orig, 0.0);
      heap_push (h, 0.0, orig);
      loop ();
      !count
    end

  (* Dijkstra on fresh arrays, for the parallel AON (each origin has its own). *)
  fun dijkstra (g: Network.graph, orig: int)
      : real Array.array * int Array.array * int Array.array * int =
    let
      val n = #num_nodes g
      val dist      = Array.array (n, Real.posInf)
      val pred_link = Array.array (n, ~1)
      val order     = Array.array (n, 0)
      val h         = heap_new (#num_links g + 1)
      val count     = dijkstra_into (dist, pred_link, order, h) (g, orig)
    in
      (dist, pred_link, order, count)
    end


  (* ================================================================== *)
  (* Piece 3 — the workspace, reused for every origin                    *)
  (* ================================================================== *)

  type workspace =
    { dist      : real Array.array,   (* N; distance from the current origin *)
      pred_link : int Array.array,    (* N; last road on the shortest path *)
      order     : int Array.array,    (* N; settle order, only 0 .. count-1 is read *)
      carry     : real Array.array,   (* N; all zero between origins *)
      heap      : heap }              (* M+1 entries, emptied before each origin *)

  fun new_workspace (g: Network.graph) : workspace =
    let
      val n = #num_nodes g
    in
      { dist      = Array.array (n, Real.posInf)
      , pred_link = Array.array (n, ~1)
      , order     = Array.array (n, 0)
      , carry     = Array.array (n, 0.0)
      , heap      = heap_new (#num_links g + 1) }
    end

  (* Dijkstra into the workspace: reset dist and the heap, then search.
     pred_link needs no reset, since only nodes settled in this search are read. *)
  fun dijkstra_ws (ws: workspace, g: Network.graph, orig: int) : int =
    ( Array.modify (fn _ => Real.posInf) (#dist ws)
    ; #size (#heap ws) := 0
    ; dijkstra_into (#dist ws, #pred_link ws, #order ws, #heap ws) (g, orig) )


  (* ================================================================== *)
  (* Piece 4 — load one origin's trips onto the tree                    *)
  (* ================================================================== *)
  (* Adds orig's trips to flow along the tree in the workspace (carry[v] = trips
     still to travel into v), and leaves carry all zero for the next origin. *)
  fun load_tree (ws: workspace, g: Network.graph, d: Network.demand,
                 orig: int, count: int, flow: real Array.array) : unit =
    let
      val carry     = #carry ws
      val pred_link = #pred_link ws
      val order     = #order ws

      (* a[i] += x *)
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
            val parent = Seq.nth (#from_node g) r      (* where road r starts *)
          in
            add (flow, r, c);                          (* add flow on road r *)
            add (carry, parent, c);                    (* pass the carry back to the parent *)
            Array.update (carry, v, 0.0);              (* v is done: clear it *)
            back (i - 1)                               (* next node, closer in *)
          end
    in
      back (count - 1);
      Array.update (carry, orig, 0.0);
      Util.for (lo, hi) (fn k => Array.update (carry, Seq.nth (#dest d) k, 0.0))
    end


  (* ================================================================== *)
  (* Piece 5 — the full sequential AON                                   *)
  (* ================================================================== *)
  (* Sequential AON: every origin in turn, one workspace for the whole run. *)
  fun aon (g: Network.graph, d: Network.demand) : real Array.array =
    let
      val flow = Array.array (#num_links g, 0.0)
      val ws   = new_workspace g

      (* One origin: search + load, only if it sends trips. *)
      fun do_origin orig =
        let
          val (lo, hi) = Network.pairs_of d orig     (* its OD rows: lo .. hi-1 *)
        in
          if lo < hi then
            let val count = dijkstra_ws (ws, g, orig)
            in load_tree (ws, g, d, orig, count, flow)
            end
          else ()
        end
    in
      Util.for (0, #num_zones d) do_origin;   (* origins 0 .. Z-1, one after another *)
      flow
    end


  (* ================================================================== *)
  (* Check — total travel time                                           *)
  (* ================================================================== *)
  (* Total travel time counted per road: sum of time[e] * flow[e]. *)
  fun total_travel_time (g: Network.graph, flow: real Array.array) : real =
    let
      val total = ref 0.0
    in
      (* add time[e] * flow[e] for every road e = 0 .. M-1 *)
      Util.for (0, #num_links g) (fn e =>
        total := !total + Seq.nth (#time g) e * Array.sub (flow, e));
      !total
    end


  (* ================================================================== *)
  (* Checks — run after AON, never timed                                 *)
  (* ================================================================== *)

  (* Largest |net[v]| over all nodes, where net[v] = (flow out - flow in)
     - (trips starting at v - trips ending at v); it should be ~0. *)
  fun conservation_error (g: Network.graph, d: Network.demand,
                          flow: real Array.array) : real =
    let
      val net = Array.array (#num_nodes g, 0.0)
      fun add (v: int, x: real) = Array.update (net, v, Array.sub (net, v) + x)

      (* roads: flow leaves from_node (+) and enters to_node (-) *)
      val _ = Util.for (0, #num_links g) (fn e =>
        let val f = Array.sub (flow, e)
        in
          add (Seq.nth (#from_node g) e, f);
          add (Seq.nth (#to_node g) e, ~f)
        end)

      (* trips: start at orig (-) and end at dest (+) *)
      val _ = Util.for (0, #num_zones d) (fn orig =>
        let val (lo, hi) = Network.pairs_of d orig
        in
          Util.for (lo, hi) (fn k =>
            let val q = Seq.nth (#trips d) k
            in
              add (orig, ~q);
              add (Seq.nth (#dest d) k, q)
            end)
        end)

      (* largest |net[v]| *)
      val worst = ref 0.0
      val _ = Util.for (0, #num_nodes g) (fn v =>
        worst := Real.max (!worst, Real.abs (Array.sub (net, v))))
    in
      !worst
    end

  (* Total travel time counted per trip: sum of trips * dist[dest]. It catches
     loading bugs; an unreachable destination makes it infinite, so the check fails. *)
  fun total_trip_time (g: Network.graph, d: Network.demand) : real =
    let
      val ws    = new_workspace g
      val total = ref 0.0
      fun do_origin orig =
        let val (lo, hi) = Network.pairs_of d orig
        in
          if lo < hi then
            ( ignore (dijkstra_ws (ws, g, orig))
            ; Util.for (lo, hi) (fn k =>
                total := !total + Seq.nth (#trips d) k
                                  * Array.sub (#dist ws, Seq.nth (#dest d) k)) )
          else ()
        end
    in
      Util.for (0, #num_zones d) do_origin;
      !total
    end

end
