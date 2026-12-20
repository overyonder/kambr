(** Schedule after allocation. Each stream is already a legal
    schedule, including destructive operands and register reuse.
    Scalar instructions own the GPRs and flags. Rack instructions
    own the SIMD registers. Both may read the same immutable
    address registers. All stores, traps, cross-bank transfers
    and control flow end a window, even for distinct view names
    (views can alias). A merge preserves both original orders,
    so it cannot extend a live range within either register file. *)

type order = Balanced | Source
type stream = Scalar | Vector | Boundary
type instruction = stream * string

let merge put scalar vector =
  let m = List.length scalar and n = List.length vector in
  (* Spread the shorter stream over the longer one. Advance
     whichever stream has completed the smaller fraction. *)
  let rec loop lead a b =
    match a, b with
    | [], rest | rest, [] -> List.iter put rest
    | x :: xs, y :: ys ->
        if lead <= 0 then (put x; loop (lead + n) xs b)
        else (put y; loop (lead - m) a ys) in
  loop 0 scalar vector

let emit order buffer instructions =
  let put line = Buffer.add_string buffer line in
  let mixed = ref 0 in
  let flush scalar vector =
    if scalar <> [] && vector <> [] then incr mixed;
    merge put (List.rev scalar) (List.rev vector) in
  let rec schedule scalar vector = function
    | [] -> flush scalar vector
    | (Scalar, x) :: rest -> schedule (x :: scalar) vector rest
    | (Vector, x) :: rest -> schedule scalar (x :: vector) rest
    | (Boundary, x) :: rest ->
        flush scalar vector;
        put x;
        schedule [] [] rest in
  (match order with
   | Source -> List.iter (fun (_, x) -> put x) instructions
   | Balanced -> schedule [] [] instructions);
  !mixed
