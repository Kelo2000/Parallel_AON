(* Search.sml — the type of a shortest-path search from one origin. Parallel side.

   AonPar.aon_par takes any search of this type: AonSeq.dijkstra,
   FrontierBFSinglePass.bf_search or DeltaStepping.delta_search.
   (graph, origin) -> (dist, pred_link, order, count), where
     dist      : real Array.array   dist[v] = shortest time orig -> v (posInf if unreached)
     pred_link : int Array.array    road on which v is reached (~1 for orig / unreached)
     order     : int Array.array    reached nodes, parents before children; order[0] = orig
     count     : int                number of reached nodes (valid part of order) *)

structure Search =
struct

  type search_fn =
    Network.graph * int
    -> real Array.array * int Array.array * int Array.array * int

end
