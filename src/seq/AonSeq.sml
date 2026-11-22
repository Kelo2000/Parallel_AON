(* AonSeq.sml — Milestone 3. Sequential all-or-nothing (AON) assignment.
   SKELETON: every body is `raise Fail "TODO ..."`; Kelo writes the bodies.
   (For now all sequential AON code lives in this one file; it will be split
   into separate files later, when the parallel searches are added.)

   ---------------------------------------------------------------------
   The whole algorithm
   ---------------------------------------------------------------------
   flow = zeros (one entry per link ID)
   for each origin `orig` that has OD pairs:
     1. dijkstra: shortest-path tree from orig
          -> dist[v], pred_link[v] (the road used to reach v),
             order (nodes in the order they were settled), count
     2. load_tree: put each pair's trips on the destination, then walk the
        settle order BACKWARDS, pushing each node's load onto its pred_link
        and on to the node before it.
   total_travel_time(flow) = sum over links of time * flow
                           = sum over OD pairs of trips * dist   (check!)

   ---------------------------------------------------------------------
   Network functions / fields used (see src/common/Network.sml)
   ---------------------------------------------------------------------
   Network.out_links g u   -> (lo, hi): roads leaving u are lo .. hi-1
   Network.pairs_of d orig -> (lo, hi): OD pairs of orig are lo .. hi-1
     (both are curried: `Network.out_links g u`, not `(g, u)`)
   graph  fields: #num_nodes, #num_links, #num_zones, #first_thru,
                  #from_node, #to_node, #time      (Seq.t: use Seq.nth s i)
   demand fields: #dest, #trips                    (Seq.t: use Seq.nth s i)
   Annotate `(g: Network.graph)` / `(d: Network.demand)`: both records have
   fields called num_zones and offsets, so SML needs the type to pick one.
*)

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
  (* Returns (dist, pred_link, order, count):
       dist[v]      shortest travel time from orig to v (posInf if unreachable)
       pred_link[v] ID of the last road on the shortest path to v (~1 if none)
       order[0 .. count-1]  nodes in the order they were settled (order[0] = orig)
       count        number of settled nodes
     Steps:
     1. N = num_nodes, M = num_links
        dist = array of N Real.posInf, pred_link = array of N ~1,
        order = array of N 0, count = ref 0, heap = heap_new (M+1)
     2. dist[orig] := 0.0; push (0.0, orig)
     3. while the heap is not empty:
          pop (k, u)
          if k > dist[u]: skip (an old, outdated entry — "lazy deletion")
          else:
            order[!count] := u; count := !count + 1
            if u < first_thru andalso u <> orig: do not expand
              (centroid rule: routes may not pass through other zones)
            else for each road e in Network.out_links g u:
              v = to_node[e], nd = dist[u] + time[e]
              if nd < dist[v]: dist[v] := nd; pred_link[v] := e; push (nd, v)
     4. return (dist, pred_link, order, !count)
     Hint: a `while` loop can be a recursive function:
       fun loop () = if heap_is_empty h then () else (... ; loop ())
     Later improvement: early stopping once all destinations are settled. *)

  fun dijkstra (g: Network.graph, orig: int) =
    let
      val n = #num_nodes g
      val m = #num_links g
      val dist      = Array.array (n, Real.posInf)
      val pred_link = Array.array (n, ~1)
      val order     = Array.array (n, 0)
      val count     = ref 0
      val h         = heap_new (m + 1)

      (* Try to improve v using road e, which leaves u. *) 
      fun relax (u, e) =
        let
          val v  = Seq.nth (#to_node g) e
          val new_cost = Array.sub (dist, u) + Seq.nth (#time g) e
        in
          if new_cost < Array.sub (dist, v) then
            ( Array.update (dist, v, new_cost)
            ; Array.update (pred_link, v, e)
            ; heap_push (h, new_cost, v) )
          else ()
        end

      (* Relax all roads leaving u*)
      fun expand u =
        let
          val (lo, hi) = Network.out_links g u
          fun loop e =
            if e >= hi then ()
            else (relax (u, e); loop (e + 1))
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
      (dist, pred_link, order, !count)
    end



  (* ================================================================== *)
  (* Piece 3 — load one origin's trips onto the tree                    *)
  (* ================================================================== *)
  (* Adds the trips of all OD pairs of `orig` to `flow`, using the tree
     from dijkstra. carry[v] = trips that must still travel INTO v.
     Steps:
     1. carry = array of num_nodes 0.0
     2. for each OD pair k in Network.pairs_of d orig:
          carry[dest[k]] := carry[dest[k]] + trips[k]
     3. for i = count-1 down to 1 (position 0 is the origin; skip it):
          v = order[i], r = pred_link[v]
          flow[r] := flow[r] + carry[v]
          carry[from_node[r]] := carry[from_node[r]] + carry[v]*)
  fun load_tree (g: Network.graph, d: Network.demand, orig: int,
                 pred_link: int Array.array, order: int Array.array,
                 count: int, flow: real Array.array) : unit =
    let
      val carry = Array.array (#num_nodes g, 0.0)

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
            val parent = Seq.nth (#from_node g) r      (* prev node: where that road r starts *)
          in
            add (flow, r, c);                          (* add flow on the road r *)
            add (carry, parent, c);                    (* pass back the carry on to prev node(parent) *)
            back (i - 1)                               (* next node, closer in *)
          end
    in
      back (count - 1)
    end


  (* ================================================================== *)
  (* Piece 4 — the full sequential AON                                   *)
  (* ================================================================== *)
  (* Steps:
     1. flow = array of num_links 0.0
     2. for orig = 0 .. num_zones-1:
          if orig has OD pairs (lo < hi in Network.pairs_of d orig):
            (dist, pred_link, order, count) = dijkstra (g, orig)
            load_tree (g, d, orig, pred_link, order, count, flow)
     3. return flow *)
  fun aon (g: Network.graph, d: Network.demand) : real Array.array =
    let
      val m = #num_links g      (* M: number of roads  (from .graph header) *)
      val z = #num_zones d      (* Z: number of zones  (from .demand header) *)

      val flow = Array.array (m, 0.0) 

      (* One origin: search + load, only if it sends trips. *)
      fun do_origin orig =
        let
          val (lo, hi) = Network.pairs_of d orig     (* its OD rows: lo .. hi-1 *)
        in
          if lo < hi then
            let val (_, pred_link, order, count) = dijkstra (g, orig)
            in load_tree (g, d, orig, pred_link, order, count, flow)
            end
          else ()
        end
    in
      Util.for (0, z) do_origin;   (* origins 0 .. Z-1, one after another *)
      flow
    end 


  (* ================================================================== *)
  (* Check — total travel time                                           *)
  (* ================================================================== *)
  (* Sum over all links e of time[e] * flow[e].
     It must equal the sum over all OD pairs of trips * dist[dest]
     (every trip pays exactly its shortest-path time).
     Expected: guide example (tests/tiny/guide) 3750.0; Sioux Falls 3176000.0. *)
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

  (* Flow conservation. For every node v we compute

         net[v] = (flow out of v - flow into v) - (trips starting at v - trips ending at v)

     One formula covers all three rules at once:
       - at an origin, the flow going out equals the trips that start there;
       - at a destination, the flow coming in equals the trips that end there;
       - at every other node, flow in = flow out.
     So net[v] should be ~0 everywhere. Returns the largest |net[v] *)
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

  (* Total travel time counted per trip: sum over all OD pairs of
     trips * dist[dest], with dist from a fresh dijkstra per origin.

     Must equal total_travel_time (counted per road). Both totals are the
     same no matter how ties between equal-length paths are broken.
     It uses our own dijkstra, so it catches LOADING bugs (trips put on the
     wrong roads, lost or counted twice), not SHORTEST-PATH bugs. Shortest
     paths are confirmed by comparing the total with known numbers
     (guide 3750.0, Sioux Falls 3176000.0).
     An unreachable destination gives dist = posInf, so the total is
     infinite and the check fails. *)
  fun total_trip_time (g: Network.graph, d: Network.demand) : real =
    let
      val total = ref 0.0
      fun do_origin orig =
        let val (lo, hi) = Network.pairs_of d orig
        in
          if lo < hi then
            let val (dist, _, _, _) = dijkstra (g, orig)
            in
              Util.for (lo, hi) (fn k =>
                total := !total + Seq.nth (#trips d) k
                                  * Array.sub (dist, Seq.nth (#dest d) k))
            end
          else ()
        end
    in
      Util.for (0, #num_zones d) do_origin;
      !total
    end

end
