(* Network.sml — Milestone 2. Shared by seq and par (uses only lib/).

   Loads the files written by scripts/convert_tntp.py:
     data/processed/<Name>.graph   and   data/processed/<Name>.demand

   ---------------------------------------------------------------------
   CSR ("compressed sparse row") layout
   ---------------------------------------------------------------------
   Items (roads, or OD pairs) are stored sorted by a group key (from_node,
   or origin), one array per column. An extra array `offsets` says where
   each group starts:

       the items of group u are positions offsets[u] .. offsets[u+1]-1

   Example: 4 nodes, roads sorted by from_node = [0,0,1,2,2]
       counts per node   = [2,1,2,0]
       offsets           = [0,2,3,5,5]     (exclusive prefix sum + total)
       node 2's roads    = positions 3..4;  node 3 has none (5..4 is empty)

   ---------------------------------------------------------------------
   Word-position rule
   ---------------------------------------------------------------------
   A file is read as one sequence of words (split on any whitespace).
   With H header words and C words per record, column c of record k is
   word  H + C*k + c.  So every record can be read independently (and in
   parallel) with Seq.tabulate.
       .graph : H = 5 (AON_GRAPH N M Z FIRST_THRU), C = 6
                (from_node to_node time capacity b power)
       .demand: H = 3 (AON_DEMAND Z P), C = 3 (origin dest trips)
*)

structure Network =
struct

  structure DS = DelayedSeq

  (* Road network, CSR by from_node. Link ID = position in the arrays. *)
  type graph =
    { num_nodes  : int,          (* N; nodes are 0 .. N-1 *)
      num_links  : int,          (* M; link IDs are 0 .. M-1 *)
      num_zones  : int,          (* Z; zones are nodes 0 .. Z-1 *)
      first_thru : int,          (* nodes 0 .. first_thru-1 are centroids:
                                    routes may start/end there, not pass through *)
      offsets    : int Seq.t,    (* length N+1; links leaving u are
                                    offsets[u] .. offsets[u+1]-1 *)
      from_node  : int Seq.t,    (* length M; start node of each link (sorted) *)
      to_node    : int Seq.t,    (* length M; end node of each link *)
      time       : real Seq.t,   (* length M; free-flow travel time (edge weight) *)
      capacity   : real Seq.t,   (* length M; not used by AON *)
      b          : real Seq.t,   (* length M; BPR parameter, not used by AON *)
      power      : real Seq.t }  (* length M; BPR parameter, not used by AON *)

  (* OD demand, CSR by origin. The origin column is not stored: it is
     implied by which offsets range a pair falls in. *)
  type demand =
    { num_zones : int,           (* Z; origins and destinations are 0 .. Z-1 *)
      num_pairs : int,           (* P; number of OD pairs *)
      offsets   : int Seq.t,     (* length Z+1; pairs of origin `orig` are
                                    offsets[orig] .. offsets[orig+1]-1 *)
      dest      : int Seq.t,     (* length P; destination zone of each pair *)
      trips     : real Seq.t }   (* length P; number of trips (> 0) *)


  (* ------------------------------------------------------------------ *)
  (* Helpers                                                             *)
  (* ------------------------------------------------------------------ *)

  (* All whitespace-separated words of a file. *)
  fun read_words (filename: string) : char DS.t DS.t =
    ParseFile.tokens Char.isSpace (ReadFile.contentsSeq filename)

  fun word_to_string (w: char DS.t) : string =
    CharVector.tabulate (DS.length w, DS.nth w)

  fun bad_word words i what =
    raise Fail ("word " ^ Int.toString i ^ ": expected " ^ what ^ ", got \""
                ^ word_to_string (DS.nth words i) ^ "\"")

  fun get_int (words: char DS.t DS.t) (i: int) : int =
    case ParseFile.parseInt (DS.nth words i) of
      SOME x => x
    | NONE => bad_word words i "an integer"

  fun get_real (words: char DS.t DS.t) (i: int) : real =
    case ParseFile.parseReal (DS.nth words i) of
      SOME x => x
    | NONE => bad_word words i "a real"

  (* Fail unless the first word of the file is `tag`. *)
  fun check_tag (filename: string) (words: char DS.t DS.t) (tag: string) : unit =
    if DS.length words > 0 andalso ParseFile.eqStr tag (DS.nth words 0) then ()
    else raise Fail (filename ^ ": not a " ^ tag ^ " file (first word must be " ^ tag ^ ")")

  (* Fail unless the file has exactly `expected` words. *)
  fun check_word_count (filename: string) (words: char DS.t DS.t) (expected: int) : unit =
    if DS.length words = expected then ()
    else raise Fail (filename ^ ": expected " ^ Int.toString expected
                     ^ " words, found " ^ Int.toString (DS.length words))

  (* offsets (length num_groups+1) for keys that are sorted by group.
       1. count items per group (sequential loop; checks range and order),
       2. exclusive prefix sum of the counts (Seq.scan),
       3. append the total, so offsets[num_groups] = number of items. *)
  fun offsets_from_sorted_keys (num_groups: int) (keys: int Seq.t) : int Seq.t =
    let
      val n = Seq.length keys
      val counts = Array.array (num_groups, 0)
      val _ = Util.for (0, n) (fn i =>
        let
          val k = Seq.nth keys i
        in
          if k < 0 orelse k >= num_groups then
            raise Fail ("key " ^ Int.toString k ^ " at position " ^ Int.toString i
                        ^ " is outside 0.." ^ Int.toString (num_groups - 1))
          else if i > 0 andalso Seq.nth keys (i - 1) > k then
            raise Fail ("keys not sorted at position " ^ Int.toString i)
          else
            Array.update (counts, k, Array.sub (counts, k) + 1)
        end)
      val (starts, total) =
        Seq.scan op+ 0 (Seq.tabulate (fn u => Array.sub (counts, u)) num_groups)
    in
      Seq.tabulate (fn u => if u < num_groups then Seq.nth starts u else total)
        (num_groups + 1)
    end

  (* Fail if any value is outside 0 .. limit-1. *)
  fun check_range (filename: string) (what: string) (limit: int) (s: int Seq.t) : unit =
    Util.for (0, Seq.length s) (fn i =>
      let val x = Seq.nth s i in
        if x < 0 orelse x >= limit then
          raise Fail (filename ^ ": " ^ what ^ " " ^ Int.toString x ^ " at position "
                      ^ Int.toString i ^ " is outside 0.." ^ Int.toString (limit - 1))
        else ()
      end)


  (* ------------------------------------------------------------------ *)
  (* Loaders                                                             *)
  (* ------------------------------------------------------------------ *)

  (* AON_GRAPH
     N M Z FIRST_THRU
     from_node to_node time capacity b power      (M lines, sorted by from_node) *)
  fun load_graph (filename: string) : graph =
    let
      val words = read_words filename
      val _ = check_tag filename words "AON_GRAPH"
      val _ = if DS.length words >= 5 then ()
              else raise Fail (filename ^ ": header too short")
      val num_nodes = get_int words 1
      val num_links = get_int words 2
      val num_zones = get_int words 3
      val first_thru = get_int words 4
      val _ = check_word_count filename words (5 + 6 * num_links)

      (* column c of link e is word 5 + 6*e + c *)
      fun col_int c = Seq.tabulate (fn e => get_int words (5 + 6 * e + c)) num_links
      fun col_real c = Seq.tabulate (fn e => get_real words (5 + 6 * e + c)) num_links

      val from_node = col_int 0
      val to_node = col_int 1
      val time = col_real 2
      val capacity = col_real 3
      val b = col_real 4
      val power = col_real 5

      val _ = check_range filename "to_node" num_nodes to_node
      val offsets = offsets_from_sorted_keys num_nodes from_node
        handle Fail msg => raise Fail (filename ^ ": from_node " ^ msg)
    in
      { num_nodes = num_nodes, num_links = num_links, num_zones = num_zones,
        first_thru = first_thru, offsets = offsets, from_node = from_node,
        to_node = to_node, time = time, capacity = capacity, b = b, power = power }
    end

  (* AON_DEMAND
     Z P
     origin dest trips                            (P lines, sorted by origin, dest) *)
  fun load_demand (filename: string) : demand =
    let
      val words = read_words filename
      val _ = check_tag filename words "AON_DEMAND"
      val _ = if DS.length words >= 3 then ()
              else raise Fail (filename ^ ": header too short")
      val num_zones = get_int words 1
      val num_pairs = get_int words 2
      val _ = check_word_count filename words (3 + 3 * num_pairs)

      (* column c of pair k is word 3 + 3*k + c *)
      val origin = Seq.tabulate (fn k => get_int words (3 + 3 * k + 0)) num_pairs
      val dest = Seq.tabulate (fn k => get_int words (3 + 3 * k + 1)) num_pairs
      val trips = Seq.tabulate (fn k => get_real words (3 + 3 * k + 2)) num_pairs

      val _ = check_range filename "dest" num_zones dest
      val offsets = offsets_from_sorted_keys num_zones origin
        handle Fail msg => raise Fail (filename ^ ": origin " ^ msg)
    in
      { num_zones = num_zones, num_pairs = num_pairs, offsets = offsets,
        dest = dest, trips = trips }
    end


  (* ------------------------------------------------------------------ *)
  (* Accessors                                                           *)
  (* ------------------------------------------------------------------ *)

  (* Links leaving node u: positions lo .. hi-1. *)
  fun out_links (g: graph) (u: int) : int * int =
    (Seq.nth (#offsets g) u, Seq.nth (#offsets g) (u + 1))

  (* OD pairs of origin `orig`: positions lo .. hi-1. *)
  fun pairs_of (d: demand) (orig: int) : int * int =
    (Seq.nth (#offsets d) orig, Seq.nth (#offsets d) (orig + 1))

end
