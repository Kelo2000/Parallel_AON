(* main.sml — load a network, benchmark sequential AON, check the result.

   Usage:  ./main @mpl procs <P> -- <prefix> [-version seq|par] [-repeat R]
     <prefix>  file prefix without extension, e.g. data/processed/SiouxFalls
               or tests/tiny/guide (reads <prefix>.graph and <prefix>.demand)
     -version  seq = AonSeq.aon (sequential baseline, default)
               par = AonPar.aon_par (Level 1: origins in parallel)
     -repeat R number of timed AON runs (default 5)

   Three phases, each timed SEPARATELY with Util.getTime:
     1. Load    — read the files.                  (timed for information only)
     2. AON     — the chosen version, R times.     THE ONLY BENCHMARKED PART
     3. Checks  — total travel time two ways,      (timed for information only)
                  flow conservation.
   Only phase 2 is the benchmark; loading and checks are never part of the
   AON time. *)

structure N = Network

val usage = "usage: ./main @mpl procs <P> -- <prefix> [-version seq|par] [-repeat R]"

val prefix =
  case CommandLineArgs.positional () of
    [p] => p
  | _ => Util.die usage

val repeat = CommandLineArgs.parseInt "repeat" 5

(* Which AON to benchmark. Both return the flow array (one entry per link ID). *)
val version = CommandLineArgs.parseString "version" "seq"
val run_aon : N.graph * N.demand -> real Array.array =
  case version of
    "seq" => AonSeq.aon
  | "par" => AonPar.aon_par
  | _ => Util.die ("error: -version must be seq or par\n" ^ usage)
val _ = if repeat >= 1 then () else Util.die "error: -repeat must be at least 1"

fun fmt_real (digits: int) (x: real) : string =
  Real.fmt (StringCvt.FIX (SOME digits)) x

fun seconds (t: Time.time) : string = fmt_real 4 (Time.toReal t) ^ "s"

(* sum of f i over i = 0 .. n-1, left to right *)
fun sum_real n f =
  let val acc = ref 0.0
  in Util.for (0, n) (fn i => acc := !acc + f i); !acc end


(* ===================================================================== *)
(* Phase 1 — load (not part of the benchmark)                            *)
(* ===================================================================== *)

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


(* ===================================================================== *)
(* Phase 2 — benchmark AON (the ONLY benchmarked part)                    *)
(* ===================================================================== *)

(* Run AON `repeat` times; the timer wraps the aon call only.
   Returns the flow of the last run and the list of times (seconds). *)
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

val _ = print ("AON (" ^ version ^ ", procs " ^ Int.toString Concurrency.numberOfProcessors ^ "), "
               ^ Int.toString repeat ^ " run(s):\n")
val (last_flow, times) =
  bench 1 (NONE, [])
  handle Fail msg => Util.die ("error in AON: " ^ msg)
val flow = Option.valOf last_flow

(* insertion sort, fine for a handful of times *)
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


(* ===================================================================== *)
(* Phase 3 — checks (timed separately, not part of the benchmark)        *)
(* ===================================================================== *)

val ((per_road, per_trip, worst_net), check_time) =
  Util.getTime (fn () =>
    ( AonSeq.total_travel_time (g, flow)
    , AonSeq.total_trip_time (g, d)
    , AonSeq.conservation_error (g, d, flow) ))
  handle Fail msg => Util.die ("error in checks: " ^ msg)

(* a and b agree up to a relative tolerance; infinite / NaN never agree *)
fun close (a: real, b: real) : bool =
  Real.isFinite a andalso Real.isFinite b
  andalso Real.abs (a - b) <= 1e~9 * Real.max (1.0, Real.abs b)

(* relative to the total trips, so it also works on big networks *)
val conservation_ok =
  Real.isFinite worst_net andalso worst_net <= 1e~9 * Real.max (1.0, total_trips)

fun pass (ok: bool) : string = if ok then "PASS" else "FAIL"

val _ = print ("total travel time (per road)  " ^ fmt_real 4 per_road ^ "\n")
val _ = print ("total travel time (per trip)  " ^ fmt_real 4 per_trip ^ "\n")
val _ = print ("  per road = per trip:   " ^ pass (close (per_road, per_trip)) ^ "\n")
val _ = print ("conservation, worst node     " ^ fmt_real 4 worst_net ^ "\n")
val _ = print ("  conservation:          " ^ pass conservation_ok ^ "\n")
val _ = print ("check time " ^ seconds check_time ^ "\n")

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
