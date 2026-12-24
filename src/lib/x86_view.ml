(** Selection for counted x86 runs over views. Each assignment
    gets a new value. Loop parameters describe the simultaneous
    transfers on the back edge. No scalar operation reads a rack. *)

open Tier_ir

exception Unsupported of Ast.loc * string
let reject loc fmt = Printf.ksprintf
  (fun text -> raise (Unsupported (loc, text))) fmt

type bank = Gpr | Simd
type address = {
  pointer : string;
  index : bool;
  offset : int;
  scale : int;
  step : int;  (* bytes the pointer itself moves on each iteration *)
  by : value option;  (* an index that isn't the loop's own *)
}
and value =
  | Id of int
  | Immediate of int64
  | Argument of string
  | Memory of address

type op =
  | Load of address
  | Store of address
  | Check of address * string * int
  | Binary of binary * bool  (* signed checked arithmetic *)
  | Complement
  | Copy
  | Splat
  | Shuffle of int list
  | Equal
  | Lookup
  | Popcount
  | Bits  (* one bit for each lane of one or two masks *)
  | Words of Word_group.t
  | Fence
  | Loop of loop
and instruction = {
  id : int;
  loc : Ast.loc;
  bank : bank;
  op : op;
  args : value list;
}
and loop = {
  start : int;
  stride : int;
  limit : value;
  steps : (string * int) list;  (* pointers that move, in bytes *)
  body : instruction list;
  carried : (int * value) list;
}

(* The values that an operand reads *)
let rec reads = function
  | Id id -> [id]
  | Memory {by = Some v; _} -> reads v
  | _ -> []

let index_of a = Option.to_list a.by

(* Forward a scalar store to the next iteration's first read.
   Leave the store in place. A later read from another view can
   still observe it. Any possibly overlapping store kills the
   correspondence, including one through a different view.
   Restrict first reads to the non-trapping prefix so preloading
   them after the trip check is safe. *)
let forwardable lanes body =
  let rec initial acc = function
    | {op = Load ({index = false; step = 0; by = None; _} as a); bank = Gpr;
       id; _} :: rest -> initial ((id, a) :: acc) rest
    | {op = Check _ | Store _ | Loop _ | Fence
          | Binary ((Add | Sub), _); _} :: _ -> List.rev acc
    | _ :: rest -> initial acc rest
    | [] -> List.rev acc in
  let rec last_write a = function
    | [] -> None
    | {op = Store b; bank; args; _} :: rest ->
        let width = if bank = Gpr then 1 else lanes in
        if b.pointer <> a.pointer || b.index || b.by <> None then None
        else if b.offset + width <= a.offset ||
                b.offset > a.offset then last_write a rest
        else (match bank, args with
          | Gpr, [Id _ as src] -> Some src
          | _ -> None)
    | _ :: rest -> last_write a rest in
  let rev = List.rev body in
  List.filter_map (fun (id, a) ->
    Option.map (fun src -> id, a, src) (last_write a rev))
    (initial [] body)

type counter = {
  name : string;
  first : int;
  by : int;
  last : int;
}

type scope = {
  lanes : int;
  item_size : int;
  views : (string, string * string) Hashtbl.t;
  values : (string, value) Hashtbl.t;
  hoist : bool;
  counter : counter option;
  moved : (string, unit) Hashtbl.t;  (* pointers that a loop has used up *)
  splats : (value, value) Hashtbl.t;
  outer : scope option;  (* where a loop's invariant broadcasts go *)
  next : int ref;
  mutable code : instruction list;
}

let emit s loc bank op args =
  let id = !(s.next) in
  incr s.next;
  s.code <- { id; loc; bank; op; args } :: s.code;
  Id id

let issue s loc bank op args = ignore (emit s loc bank op args)
let bind s = Hashtbl.replace s.values
let get s loc n = match Hashtbl.find_opt s.values n with
  | Some v -> v
  | None -> reject loc "unavailable value '%s' in view run" n

let view s (e : expr) =
  match e.k with
  | Var n when Hashtbl.mem s.views n -> Hashtbl.find s.views n
  | _ -> reject e.loc "native loads and stores use a view parameter"

let word loc = function
  | Types.SInt | SUint -> ()
  | _ -> reject loc "native scalar work requires i32 or u32"

let rack_size loc = function
  | Types.SInt8 | SUint8 -> 1
  | Types.SInt16 | SUint16 -> 2
  | SInt | SUint -> 4
  | _ -> reject loc "native views require 8-, 16- or 32-bit integers"

let rec folded (e : expr) = match e.k with
  | Int n when n >= 0L && n <= 0x7fffffffL -> Some (Int64.to_int n)
  | Binary ((Add | Mul) as op, a, b) ->
      (match folded a, folded b with
       | Some x, Some y ->
           let n = if op = Add then x + y else x * y in
           if n <= 0x7fffffff then Some n else None
       | _ -> None)
  | _ -> None

let constant e = match folded e with
  | Some n -> n
  | None -> reject e.loc "expected a nonnegative i32 constant"

(* Prove that an affine index can't overflow its source type.
   For example a loop starting at 0 by 16 can always add 15,
   even at the largest possible signed i32 upper bound.

   An index divided by a constant advances more slowly than any
   x86 address scale can say, as with one word of bits for 32
   elements. The view's own pointer moves along instead. *)
let rec address s base (i : expr) checked width scale =
  let pointer, count = view s base in
  if Hashtbl.mem s.moved pointer then
    reject i.loc "a loop with a divided index has used up this view";
  let affine name delta =
    match s.counter with
    | Some c when c.name = name && delta <= 0x7fffffff - c.last ->
        true, delta, 0
    | _ -> reject i.loc
        "view index must be a loop index plus a provably safe offset" in
  let divided name d delta =
    match s.counter with
    | Some c when c.name = name && d > 0
        && c.first mod d = 0 && c.by mod d = 0 ->
        if checked then reject i.loc
          "a divided view index needs an unchecked access";
        false, c.first / d + delta, c.by / d * scale
    | _ -> reject i.loc
        "a view index divides a loop index whose start and stride are \
         multiples of the divisor" in
  let counter name = match s.counter with
    | Some c -> c.name = name | None -> false in
  let index, offset, step = match i.k with
    | Var name when counter name -> affine name 0
    | Binary (Div, {k = Var name; _}, d) -> divided name (constant d) 0
    | Binary ((Add | Wrap_add),
        {k = Binary (Div, {k = Var name; _}, d); _}, delta) ->
        divided name (constant d) (constant delta)
    | Binary ((Add | Wrap_add), {k = Var name; _}, d) when counter name ->
        affine name (constant d)
    | _ -> false, Option.value (folded i) ~default:0, 0 in
  let by =
    if index || step > 0 || folded i <> None then None
    else if checked then reject i.loc
      "a checked view index is a constant or a loop index plus one"
    else match scalar s i with
      | Id _ as v -> Some v
      | v -> Some (emit s i.loc Gpr Copy [v]) in
  if offset > 0x7fffffff / scale then
    reject i.loc "view offset exceeds a signed x86 displacement";
  let addr = {pointer; index; offset; scale; step; by} in
  if checked then issue s i.loc Gpr (Check (addr, count, width)) [];
  addr

and signed_word (e : expr) =
  match e.ty with
  | Sc (SInt | SUint as a) -> a = SInt
  | _ -> reject e.loc "native scalar arithmetic requires i32 or u32"

and scalar s (e : expr) =
  let loc = e.loc in
  match e.k with
  | Int n -> ignore (signed_word e); Immediate n
  | Var n -> get s loc n
  | Length v -> Argument (snd (view s v))
  | Elem (v, i, checked) ->
      ignore (signed_word e);
      let src = address s v i checked 1 4 in
      emit s loc Gpr (Load src) (index_of src)
  | Count_bits (Popcnt, x) ->
      ignore (signed_word e);
      emit s loc Gpr Popcount [scalar s x]
  | Unary (Bit_not, x) ->
      emit s loc Gpr Complement [scalar s x]
  | Binary (op, x, y) ->
      let signed = signed_word e in
      let a = scalar s x in
      let b = match op, y.k with
        | (Add | Sub | Wrap_add | Wrap_sub | Wrap_mul
          | Bit_xor | Bit_or | Bit_and), Elem (v, i, checked) ->
            Memory (address s v i checked 1 4)
        | _ -> scalar s y in
      emit s loc Gpr (Binary (op, signed)) [a; b]
  | Block (body, tail) ->
      let locals = ref [] in
      List.iter (fun stmt -> match stmt.s with
        | Decl (n, Sc (SInt | SUint), Some x, _) ->
            bind s n (scalar s x);
            locals := n :: !locals
        | Assign ({k = Var n; _}, x) -> bind s n (scalar s x)
        | Assign ({k = Elem (v, i, checked); _}, x) ->
            ignore (signed_word x);
            let src = scalar s x in
            let dst = address s v i checked 1 4 in
            issue s stmt.sloc Gpr (Store dst) (src :: index_of dst)
        | Eval x -> ignore (scalar s x)
        | _ -> reject stmt.sloc
            "native slow blocks require straight-line i32/u32 code"
      ) body;
      let v = match tail with
        | Some x -> scalar s x | None -> Immediate 0L in
      List.iter (Hashtbl.remove s.values) !locals;
      v
  | _ -> reject loc "unsupported operation in a native scalar block"

(* A broadcast of a value from outside the loop runs once, ahead
   of it. A value from inside has to be broadcast where it is. *)
let splat s loc v =
  let invariant = match v with
    | Immediate _ -> true
    | Argument r -> r <> "r10"
    | Id id -> not (List.exists (fun i -> i.id = id) s.code)
    | Memory _ -> false in
  match s.outer with
  | Some outer when invariant ->
      (match Hashtbl.find_opt outer.splats v with
       | Some r -> r
       | None ->
           let r = emit outer loc Simd Splat [v] in
           Hashtbl.add outer.splats v r;
           r)
  | _ -> emit s loc Simd Splat [v]

let rec rack s signed (e : Ast.expr) =
  let loc = e.loc in
  let lower = rack s signed in
  let make op args = emit s loc Simd op args in
  let binary op x y =
    let a = lower x in
    let b = lower y in
    make (Binary (op, signed)) [a; b] in
  match e.v with
  | EVar n -> get s loc n
  | EScalarVar n | EBroadcast {v = EScalarVar n; _} -> splat s loc (get s loc n)
  | EInt n | EBroadcast {v = EInt n; _} ->
      splat s loc (Immediate n)
  | EBinop (x, Add, y) -> binary Wrap_add x y
  | EBinop (x, Sub, y) -> binary Wrap_sub x y
  | EBinop (x, Mul, y) -> binary Wrap_mul x y
  | EBinop (x, Eq, y) -> make Equal [lower x; lower y]
  | EConvert (Convert_bitcast, {v = TRack prim; _}, x) ->
      if rack_size loc (Types.of_prim prim) <> s.item_size then
        reject loc "a view bitcast must preserve the lane width";
      (match x.v with
       | EVar _ | EBinop ({v = EVar _; _}, Eq, {v = EVar _; _}) ->
           lower x
       | _ -> reject loc "bind the operand of a view bitcast with let")
  | ECall ("min", [x; y]) -> binary Min x y
  | ECall ("max", [x; y]) -> binary Max x y
  | ECall ("bit_and", [x; y]) -> binary Bit_and x y
  | ECall ("bit_or", [x; y]) -> binary Bit_or x y
  | ECall ("bit_xor", [x; y]) -> binary Bit_xor x y
  | ECall ("bit_andnot", [x; y]) -> binary Bit_andnot x y
  | ECall (("shift_bits_left" | "shift_bits_right"
           | "shift_bits_right_signed") as n,
           [x; {v = EInt amount | EBroadcast {v = EInt amount; _}; _}]) ->
      let op = match n with
        | "shift_bits_left" -> Shl | "shift_bits_right" -> Shr
        | _ -> Shr_signed in
      let shifted = make (Binary (op, false)) [lower x; Immediate amount] in
      if s.item_size > 1 then shifted
      else
        (* x86 shifts words, so take out what came from the other byte. *)
        let n = Int64.to_int amount in
        let keep = if op = Shl then 0xff lsl n land 0xff else 0xff lsr n in
        make (Binary (Bit_and, false))
          [shifted; splat s loc (Immediate (Int64.of_int keep))]
  | ECall ("lookup_bytes", [entries; indices]) ->
      let entries = lower entries in
      make Lookup [entries; lower indices]
  | EShuffle ({v = ETuple xs; _}, indices) ->
      make (Shuffle indices) (List.map lower xs)
  | EShuffle (x, indices) -> make (Shuffle indices) [lower x]
  | _ -> reject loc "unsupported native view expression %s"
      (string_of_ast e)

let rec assigned body =
  List.concat_map (fun st -> match st.r with
    | R_set (n, _) -> [n]
    | R_block block -> assigned block
    | _ -> []) body

(* A successful checked subtraction of a positive constant
   tightens the maximum signed bound. Wrapping arithmetic
   provides no such guarantee. *)
let upper_bound s = function
  | Immediate n -> Int64.to_int n
  | Id id ->
      (match List.find_opt (fun i -> i.id = id) s.code with
       | Some {op = Binary (Sub, true);
               args = [_; Immediate n]; _} when n > 0L ->
           0x7fffffff - Int64.to_int n
       | _ -> 0x7fffffff)
  | _ -> 0x7fffffff

let rec statements s body =
  List.iter (fun st ->
    let loc = st.rloc in
    let lookup = get s loc in
    let set n = bind s n in
    let fence () = issue s loc Simd Fence [] in
    match st.r with
    | R_slow e -> ignore (scalar s e)
    | R_uniform (n, e) -> set n (scalar s e)
    | R_pure (n, Sc SUint, {v = ECall ("bitmask", masks); _}, _) ->
        if s.lanes * List.length masks > 32 then
          reject loc "bitmask returns at most 32 lanes";
        set n (emit s loc Gpr Bits (List.map (rack s false) masks))
    | R_pure (n, (Rack el | Mask el), e, fused) ->
        if rack_size loc el <> s.item_size then
          reject loc "native view runs use a single element width";
        if fused then fence ();
        set n (rack s (is_signed el) e);
        if fused then fence ()
    | R_words (n, op, args) ->
        if s.item_size <> 4 then
          reject loc "word groups require u32 views";
        set n (emit s loc Simd (Words op) (List.map lookup args))
    | R_load (n, elem, base, idx, checked) ->
        if rack_size loc elem <> s.item_size then
          reject loc "view load changes element width";
        let src = address s base idx checked s.lanes s.item_size in
        set n (emit s loc Simd (Load src) (index_of src))
    | R_store (base, idx, n, checked) ->
        let dst = address s base idx checked s.lanes s.item_size in
        issue s loc Simd (Store dst) (lookup n :: index_of dst)
    | R_location (n, _, initial) | R_set (n, initial) ->
        set n (lookup initial)
    | R_block block ->
        let inner = {s with values = Hashtbl.copy s.values} in
        statements inner block;
        s.code <- inner.code;
        List.iter (fun n ->
          if Hashtbl.mem s.values n then set n (get inner loc n))
          (assigned block)
    | R_for (n, first, upto, by, body) ->
        loop s loc n first upto by body
    | _ -> reject loc
        "expected a counted loop over integer racks in a view run"
  ) body

and loop s loc name first upto by body =
  if s.counter <> None then
    reject loc "nested native view loops require an unrolled repeat";
  if first.ty <> Sc SInt then
    reject loc "native view loop indices must be i32";
  let start = constant first in
  let stride = Option.fold ~none:1 ~some:constant by in
  if stride < 1 then reject loc "a loop steps forward";
  let limit = scalar s upto in
  let stop = upper_bound s limit in
  let last = if stop <= start then 0
    else start + (stop - 1 - start) / stride * stride in
  (* A location can share its initial value with any number of
     immutable bindings. Split it here, before the first write. *)
  let headers = assigned body |> List.sort_uniq String.compare
    |> List.filter_map (fun n ->
      if not (Hashtbl.mem s.values n) then None else
      let v = emit s loc Simd Copy [get s loc n] in
      bind s n v;
      match v with Id id -> Some (n, id) | _ -> assert false) in
  let inner = {s with
    counter = Some {name; first = start; by = stride; last};
    outer = if s.hoist then Some s else None;
    values = Hashtbl.copy s.values; code = []} in
  bind inner name (Argument "r10");
  statements inner body;
  let local = Hashtbl.create 64 in
  List.iter (fun i -> Hashtbl.replace local i.id ()) inner.code;
  let carried = List.map (fun (n, id) ->
    id, get inner loc n) headers in
  let inputs = List.concat_map (fun i ->
      List.concat_map (fun v -> List.map (fun n -> Id n) (reads v)) i.args)
      inner.code
    @ List.map (fun (_, id) -> Id id) headers
    @ List.map snd carried @ [limit]
    |> List.filter (function
         | Id id -> not (Hashtbl.mem local id) | _ -> false)
    |> List.sort_uniq compare in
  let addresses = List.concat_map (fun i ->
    (match i.op with Load a | Store a -> [a] | _ -> [])
    @ List.filter_map (function Memory a -> Some a | _ -> None) i.args)
    inner.code in
  let moving = List.filter (fun a -> a.step > 0) addresses in
  List.iter (fun a ->
    if List.exists (fun b ->
      b.pointer = a.pointer && b.step <> a.step) addresses then
      reject loc "every index into a view has to be divided alike";
    Hashtbl.replace s.moved a.pointer ()) moving;
  let op = Loop {start; stride; limit;
    steps = List.map (fun a -> a.pointer, a.step) moving
      |> List.sort_uniq compare;
    body = List.rev inner.code; carried} in
  issue s loc Gpr op inputs

let select ~profile ~hoist (run : run) =
  (* Racks have one element width in a run. A 32-bit view beside
     narrower ones takes scalar loads and stores. *)
  let item_size = List.filter_map (function
    | Run_view (_, elem, _) -> Some (rack_size run.run_loc elem)
    | _ -> None) run.run_params |> List.fold_left min 4 in
  if item_size < 4 && profile = Target.X86_avx512 then
    reject run.run_loc "AVX-512F has no %d-bit integer arithmetic"
      (item_size * 8);
  let lanes = (Target.info profile).f32_lanes * 4 / item_size in
  let s = {lanes; item_size; hoist;
    views = Hashtbl.create 4; values = Hashtbl.create 32;
    moved = Hashtbl.create 4; splats = Hashtbl.create 8; outer = None;
    counter = None; next = ref 0; code = []} in
  let next = ref 0 in
  let argument () =
    if !next >= Array.length Target.x86_arguments then
      reject run.run_loc
        "native view arguments exceed the six System V registers";
    let r = Target.x86_arguments.(!next) in
    incr next;
    r in
  List.iter (function
    | Run_uniform (n, elem) ->
        ignore (rack_size run.run_loc elem);
        bind s n (Argument (argument ()))
    | Run_view (n, elem, _) ->
        let size = rack_size run.run_loc elem in
        if size <> item_size && size <> 4 then
          reject run.run_loc
            "racks use a single element width in a native view run";
        let ptr = argument () in
        Hashtbl.add s.views n (ptr, argument ())
    | _ -> reject run.run_loc "expected a view or uniform argument"
  ) run.run_params;
  statements s run.run_body;
  List.rev s.code, !next, item_size
