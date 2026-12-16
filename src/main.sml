(* main.sml — load a network, benchmark one AON version, check the result.

   Usage:  ./main @mpl procs <P> -- <prefix> [-version seq|dijkstra|bf|delta] [-delta D] [-repeat R]
     <prefix>  file prefix without extension, e.g. data/processed/SiouxFalls
               or tests/tiny/guide (reads <prefix>.graph and <prefix>.demand)
     seq       AonSeq.aon, the sequential AON (one reused workspace), run with P = 1 (default)
     dijkstra  AonPar.aon_par with AonSeq.dijkstra inside each origin
     bf        AonPar.aon_par with FrontierBFSinglePass.bf_search inside each origin
     delta     AonPar.aon_par with DeltaStepping.delta_search D inside each origin
   All versions load trips by walking the tree back from the far end.

   Three phases. Loading is timed for information only. Only the AON call is inside
   the benchmark timer, run R times (default 5). The checks run after the AON and are
   timed separately. They are the per-road total (AonSeq.total_travel_time), the
   per-trip total (AonSeq.total_trip_time) and flow conservation
   (AonSeq.conservation_error). The last line is a machine-readable RESULT line that
   scripts/analysis/parse_logs.py reads. *)

structure N = Network

val usage = "usage: ./main @mpl procs <P> -- <prefix> [-version seq|dijkstra|bf|delta] [-delta D] [-repeat R]"

val prefix =
  case CommandLineArgs.positional () of
    [p] => p
  | _ => Util.die usage

val network = OS.Path.file prefix

val repeat = CommandLineArgs.parseInt "repeat" 5
val _ = if repeat >= 1 then () else Util.die "error: -repeat must be at least 1"

val version = CommandLineArgs.parseString "version" "seq"

(* The delta is kept as typed, so the RESULT line shows exactly what was run. *)
val delta_text = CommandLineArgs.parseString "delta" ""
val delta =
  if version <> "delta" then 0.0
  else
    case Real.fromString delta_text of
      SOME x => if x > 0.0 then x else Util.die "error: -delta must be positive"
    | NONE => Util.die "error: -version delta needs -delta <positive value>"

val run_aon : N.graph * N.demand -> real Array.array =
  case version of
    "seq"      => AonSeq.aon
  | "dijkstra" => (fn (g, d) => AonPar.aon_par (g, d, AonSeq.dijkstra))
  | "bf"       => (fn (g, d) => AonPar.aon_par (g, d, FrontierBFSinglePass.bf_search))
  | "delta"    => (fn (g, d) => AonPar.aon_par (g, d, DeltaStepping.delta_search delta))
  | _ => Util.die ("error: -version must be seq, dijkstra, bf or delta\n" ^ usage)

fun fmt_real (digits: int) (x: real) : string =
  let val s = Real.fmt (StringCvt.FIX (SOME digits)) x
  in String.map (fn #"~" => #"-" | c => c) s end

fun seconds (t: Time.time) : string = fmt_real 4 (Time.toReal t) ^ "s"

fun sum_real n f =
  let val acc = ref 0.0
  in Util.for (0, n) (fn i => acc := !acc + f i); !acc end


(* Phase 1, load (not part of the benchmark). *)

val ((g, d), load_time) =
  Util.getTime (fn () =>
    (N.load_graph (prefix ^ ".graph"), N.load_demand (prefix ^ ".demand")))
  handle Fail msg => Util.die ("error: " ^ msg)
       | e => Util.die ("error reading " ^ prefix ^ ".graph/.demand: " ^ exnMessage e)

val _ =
  if #num_zones (g: N.graph) = #num_zones (d: N.demand) then ()
  else Util.die ("error: graph has " ^ Int.toString (#num_zones g)
                 ^ " zones but demand has " ^ Int.toString (#num_zones d))

val total_trips = sum_real (#num_pairs d) (Seq.nth (#trips d))

val _ = print (prefix ^ "\n")
val _ = print ("load time " ^ seconds load_time ^ "\n")
val _ = print ("  nodes " ^ Int.toString (#num_nodes g)
               ^ "   links " ^ Int.toString (#num_links g)
               ^ "   zones " ^ Int.toString (#num_zones g)
               ^ "   OD pairs " ^ Int.toString (#num_pairs d)
               ^ "   total trips " ^ fmt_real 2 total_trips ^ "\n")


(* Phase 2, the AON (the only benchmarked part). *)

fun bench (i: int) (last: real Array.array option, times: real list) =
  if i > repeat then (last, List.rev times)
  else
    let
      val (flow, t) = Util.getTime (fn () => run_aon (g, d))
      val secs = Time.toReal t
    in
      print ("  run " ^ Int.toString i ^ ": " ^ fmt_real 4 secs ^ "s\n");
      bench (i + 1) (SOME flow, secs :: times)
    end

val delta_label = if version = "delta" then delta_text else "-"

val _ = print ("AON (" ^ version ^ ", procs " ^ Int.toString Concurrency.numberOfProcessors
               ^ ", delta " ^ delta_label ^ "), " ^ Int.toString repeat ^ " run(s):\n")
val (last_flow, times) =
  bench 1 (NONE, [])
  handle Fail msg => Util.die ("error in AON: " ^ msg)
val flow = Option.valOf last_flow

fun insert (x: real, []) = [x]
  | insert (x, y :: ys) = if x <= y then x :: y :: ys else y :: insert (x, ys)

val sorted = List.foldl insert [] times
val r = List.length sorted
val median =
  if r mod 2 = 1 then List.nth (sorted, r div 2)
  else (List.nth (sorted, r div 2 - 1) + List.nth (sorted, r div 2)) / 2.0
val min_time = List.hd sorted
val mean = List.foldl (fn (a, b) => a + b) 0.0 times / Real.fromInt r

val _ = print ("AON median " ^ fmt_real 4 median ^ "s   min "
               ^ fmt_real 4 min_time ^ "s   mean " ^ fmt_real 4 mean ^ "s\n")


(* Phase 3, checks (timed separately, not part of the benchmark). *)

val ((per_road, per_trip, worst_net), check_time) =
  Util.getTime (fn () =>
    ( AonSeq.total_travel_time (g, flow)
    , AonSeq.total_trip_time (g, d)
    , AonSeq.conservation_error (g, d, flow) ))
  handle Fail msg => Util.die ("error in checks: " ^ msg)

fun close (a: real, b: real) : bool =
  Real.isFinite a andalso Real.isFinite b
  andalso Real.abs (a - b) <= 1e~9 * Real.max (1.0, Real.abs b)

val totals_ok = close (per_road, per_trip)
val conservation_ok =
  Real.isFinite worst_net andalso worst_net <= 1e~9 * Real.max (1.0, total_trips)

fun pass (ok: bool) : string = if ok then "PASS" else "FAIL"

val _ = print ("total travel time (per road)  " ^ fmt_real 4 per_road ^ "\n")
val _ = print ("total travel time (per trip)  " ^ fmt_real 4 per_trip ^ "\n")
val _ = print ("  per road = per trip:   " ^ pass totals_ok ^ "\n")
val _ = print ("conservation, worst node     " ^ fmt_real 4 worst_net ^ "\n")
val _ = print ("  conservation:          " ^ pass conservation_ok ^ "\n")
val _ = print ("check time " ^ seconds check_time ^ "\n")

val _ = print ("RESULT network=" ^ network ^ " version=" ^ version
               ^ " delta=" ^ delta_label
               ^ " procs=" ^ Int.toString Concurrency.numberOfProcessors
               ^ " repeat=" ^ Int.toString repeat
               ^ " median_s=" ^ fmt_real 6 median
               ^ " min_s=" ^ fmt_real 6 min_time
               ^ " mean_s=" ^ fmt_real 6 mean
               ^ " runs=" ^ String.concatWith "," (List.map (fmt_real 6) times)
               ^ " load_s=" ^ fmt_real 4 (Time.toReal load_time)
               ^ " check_s=" ^ fmt_real 4 (Time.toReal check_time)
               ^ " per_road=" ^ fmt_real 4 per_road
               ^ " per_trip=" ^ fmt_real 4 per_trip
               ^ " checks=" ^ pass (totals_ok andalso conservation_ok) ^ "\n")

(* Small networks (tiny tests): show the flow on every road. *)
val _ =
  if #num_links g > 20 then ()
  else
    ( print "flow by road (id: from -> to, flow):\n"
    ; Util.for (0, #num_links g) (fn e =>
        print ("  " ^ Int.toString e ^ ": "
               ^ Int.toString (Seq.nth (#from_node g) e) ^ " -> "
               ^ Int.toString (Seq.nth (#to_node g) e) ^ ", "
               ^ fmt_real 4 (Array.sub (flow, e)) ^ "\n")) )
