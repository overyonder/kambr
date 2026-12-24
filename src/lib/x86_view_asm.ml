(** Allocate a counted run without spills, then merge the two
    independent instruction streams. The prologue saves only
    callee-saved integer registers. No stack slots hold values. *)

open X86_view
open X86_schedule

exception Register_pressure of Ast.loc * bank

let dword = Target.x86_dword
let fmt = Printf.sprintf

(* Scalar operations clear the upper half of a register, so an
   index can use all of it. *)
let qword r = List.find (fun q -> dword q = r)
  ("rax" :: Target.x86_callee_saved @ Array.to_list Target.x86_arguments)

let address register a = fmt "[%s%s%s + %d]" a.pointer
  (if a.index then fmt " + r10*%d" a.scale else "")
  (match a.by with
   | Some v -> fmt " + %s*%d" (qword (register v)) a.scale | None -> "")
  (a.scale * a.offset)

let count_uses body outputs =
  let counts = Hashtbl.create 64 in
  let add v = List.iter (fun id ->
    let n = Option.value (Hashtbl.find_opt counts id) ~default:0 in
    Hashtbl.replace counts id (n + 1)) (reads v) in
  List.iter (fun i -> List.iter add i.args) body;
  List.iter add outputs;
  counts

(* SHA256RNDS2 reads its third argument from xmm0. A load
   or shuffle immediately supplying that single use can write
   there directly. A destructive instruction may itself read
   xmm0 implicitly, so leave its destination unconstrained. *)
let fixed_inputs body uses =
  let direct = Hashtbl.create 16 in
  let rec scan = function
    | {op = Load _ | Shuffle _; id; bank = Simd; _} ::
      ({op = Words Sha256_rounds2;
        args = [_; _; Id w]; _} :: _ as rest)
        when id = w && Hashtbl.find uses id = 1 ->
        Hashtbl.add direct id "xmm0";
        scan rest
    | _ :: rest -> scan rest
    | [] -> () in
  scan body;
  direct

(* VEX instructions take an unaligned memory operand. A load whose
   only reader comes straight after it becomes that operand. *)
let rec fold_loads uses = function
  | ({op = Load a; bank = Simd; id; _}) ::
    ({op = Binary ((Wrap_add | Wrap_mul | Min | Max | Bit_and
          | Bit_or | Bit_xor), _) | Equal; args = [x; y]; _} as i) :: rest
      when Hashtbl.find_opt uses id = Some 1 && x <> y
        && (x = Id id || y = Id id) ->
      let other = if x = Id id then y else x in
      {i with args = [other; Memory a]} :: fold_loads uses rest
  | i :: rest -> i :: fold_loads uses rest
  | [] -> []

let emit ~profile ~features ~order ~forward ~hoist buffer (run : Tier_ir.run) =
  let instructions, parameters, item_size = select ~profile ~hoist run in
  let half = item_size = 2 and byte = item_size = 1 in
  let sse = profile = Target.X86_sse2 in
  let wide = profile = Target.X86_avx512 in
  let prefix = if sse then "" else "v" in
  let move = if wide then "vmovdqa32" else prefix ^ "movdqa" in
  let unaligned =
    if wide then "vmovdqu32" else prefix ^ "movdqu" in
  let vector = X86_simd_asm.vector_register profile in
  let lanes = (Target.info profile).f32_lanes * 4 / item_size in
  let label suffix = ".Lkambr_view_" ^ run.run_name ^ "_" ^ suffix in
  let require loc feature =
    if not (List.mem feature features) then
      let n = List.find (fun (_, f) -> f = feature)
          Target.x86_features |> fst in
      reject loc "operation requires --x86-features %s" n in
  (* r10 is the counter, r11 is reserved for bounds checks.
     Register zero is the implicit SHA operand and the scratch
     for cycles of simultaneous assignments at the back edge. *)
  let gprs =
    let free = Array.length Target.x86_arguments - parameters in
    let args = List.init free (fun i -> Target.x86_arguments.(parameters + i)) in
    List.map dword ("rax" :: args @ Target.x86_callee_saved) in
  let vectors = List.init (Target.x86_register_count profile - 1)
    (fun i -> vector (1 + i)) in
  let saved = ref [] and code = ref [] in
  let line stream format = Printf.ksprintf (fun text ->
    code := (stream, "    " ^ text ^ "\n") :: !code) format in
  let boundary format = line Boundary format in
  let fence () = code := (Boundary, "") :: !code in
  let mark name = code := (Boundary, name ^ ":\n") :: !code in
  let scalar format = line Scalar format
  and simd format = line Vector format in
  let needs_swap = ref false and traps = ref false in
  let trap branch =
    traps := true;
    boundary "%s %s" branch (label "trap") in
  let constant n = Int32.to_string (Int64.to_int32 n) in
  let copy dst src =
    if dst <> src then simd "%s %s, %s" move dst src in
  let rec parallel scratch transfer = function
    | [] -> ()
    | (first, _) :: _ as pending ->
        let ready, rest = List.partition (fun (dst, _) ->
          not (List.exists (fun (_, src) -> dst = src) pending))
          pending in
        if ready <> [] then (
          List.iter (fun (dst, src) -> transfer dst src) ready;
          parallel scratch transfer rest)
        else (
          transfer scratch first;
          parallel scratch transfer (List.map (fun (dst, src) ->
            dst, if src = first then scratch else src) pending)) in
  let rec region regs body outputs targets =
    let body = if sse then body
      else fold_loads (count_uses body outputs) body in
    let uses = count_uses body outputs in
    let implicit = fixed_inputs body uses in
    let live id = match Hashtbl.find_opt uses id with
      | Some n -> n > 0 | None -> false in
    let use v = List.iter (fun n ->
      Hashtbl.replace uses n (Hashtbl.find uses n - 1)) (reads v) in
    let rec operand = function
      | Id id -> Hashtbl.find regs id
      | Immediate n -> constant n
      | Argument r -> dword r
      | Memory a -> "DWORD PTR " ^ address operand a in
    let address = address operand in
    let rack_operand = function
      | Memory a ->
          (if wide then "ZMMWORD PTR " else "YMMWORD PTR ") ^ address a
      | x -> operand x in
    let allocate loc bank =
      let free r = not (Hashtbl.fold (fun _ held found ->
        found || held = r) regs false) in
      let pool = if bank = Gpr then gprs else vectors in
      match List.find_opt free pool with
      | None -> raise (Register_pressure (loc, bank))
      | Some r ->
          if bank = Gpr && not (List.mem r !saved) then
            saved := r :: !saved;
          r in
    List.iter (fun i ->
      let loc = i.loc in
      List.iter use i.args;
      let dies = function Id n -> not (live n) | _ -> false in
      let dst ?reuse ?(flexible = false) () =
        (* Three-operand instructions can write straight into the
           next iteration's register if its last read is here. *)
        let available r = Hashtbl.fold (fun id held ok ->
          ok && (held <> r || not (live id))) regs true in
        let home = match Hashtbl.find_opt implicit i.id with
          | Some _ as fixed -> fixed
          | None when flexible -> List.assoc_opt (Id i.id) targets
          | None -> None in
        let r = match home, reuse with
          | Some r, _ when available r -> r
          | _, Some v when dies v -> operand v
          | _ -> allocate loc i.bank in
        if live i.id then Hashtbl.add regs i.id r;
        r in
      let pair swap x y =
        if swap && dies y && not (dies x) then y, x else x, y in
      let destructive x =
        let src = operand x in
        let d = dst ~reuse:x () in
        if i.bank = Simd then copy d src
        else if src <> d then scalar "mov %s, %s" d src;
        d in
      let two name x y =
        let d = destructive x in
        simd "%s %s, %s" name d (operand y) in
      let immediate = function
        | Immediate n -> Int64.to_int n land 31
        | _ -> reject loc "this shift or rotation needs a constant" in
      let gp_binary op signed x y =
        let x, y = pair (match op with
          | Tier_ir.Add | Wrap_add | Wrap_mul | Bit_and | Bit_or
          | Bit_xor -> true | _ -> false) x y in
        match op with
        | Rotl | Rotr | Shl | Shr | Shr_signed ->
            let name = match op with
              | Rotl -> "rol" | Rotr -> "ror" | Shl -> "shl"
              | Shr -> "shr" | _ -> "sar" in
            let d = destructive x in
            scalar "%s %s, %d" name d (immediate y)
        | Bit_andnot when x = y ->
            let d = dst ~reuse:x () in
            scalar "xor %s, %s" d d
        | Bit_andnot when List.mem Target.Bmi1 features
            && (match x,y with
                | (Id _ | Argument _), (Id _ | Argument _) -> true
                | _ -> false) ->
            let d = dst ~reuse:(if dies y then y else x) () in
            scalar "andn %s, %s, %s" d (operand y) (operand x)
        | Bit_andnot ->
            let d = destructive y in
            scalar "not %s" d;
            scalar "and %s, %s" d (operand x)
        | _ ->
            let name = match op with
              | Add | Wrap_add -> "add" | Sub | Wrap_sub -> "sub"
              | Wrap_mul -> "imul" | Bit_and -> "and"
              | Bit_or -> "or" | Bit_xor -> "xor"
              | _ -> reject loc "unsupported native scalar arithmetic" in
            let d = destructive x in
            scalar "%s %s, %s" name d (operand y);
            if op = Add || op = Sub then
              trap (if signed then "jo" else "jc") in
      let rack_binary op signed x y =
        let x, y = if op = Tier_ir.Bit_andnot then y, x
          else pair (op <> Wrap_sub) x y in
        let name = match op with
          | Wrap_add when byte -> "paddb"
          | Wrap_sub when byte -> "psubb"
          | Min when byte && not signed -> "pminub"
          | Max when byte && not signed -> "pmaxub"
          | Min when byte && not sse -> "pminsb"
          | Max when byte && not sse -> "pmaxsb"
          | Shl when byte -> "psllw"
          | Shr when byte -> "psrlw"
          | Wrap_mul | Min | Max | Shr_signed when byte ->
              reject loc "x86 has no such operation on bytes"
          | Wrap_add -> if half then "paddw" else "paddd"
          | Wrap_sub -> if half then "psubw" else "psubd"
          | Wrap_mul when half -> "pmullw"
          | Wrap_mul when not sse -> "pmulld"
          | Min when half && signed -> "pminsw"
          | Max when half && signed -> "pmaxsw"
          | Min when half && not sse -> "pminuw"
          | Max when half && not sse -> "pmaxuw"
          | Min when not sse -> if signed then "pminsd" else "pminud"
          | Max when not sse -> if signed then "pmaxsd" else "pmaxud"
          | Bit_or -> if wide then "pord" else "por"
          | Bit_and -> if wide then "pandd" else "pand"
          | Bit_andnot -> if wide then "pandnd" else "pandn"
          | Bit_xor -> if wide then "pxord" else "pxor"
          | Shl -> if half then "psllw" else "pslld"
          | Shr -> if half then "psrlw" else "psrld"
          | Shr_signed -> if half then "psraw" else "psrad"
          | _ -> reject loc "rack operation unavailable on %s"
              (Target.profile_name profile) in
        let y = match op with
          | Shl | Shr | Shr_signed ->
              Immediate (Int64.of_int (immediate y mod (item_size*8)))
          | _ -> y in
        if sse then two name x y else
          let d = dst ~flexible:true ~reuse:(if dies x then x else y) () in
          simd "v%s %s, %s, %s" name d (operand x) (rack_operand y) in
      let bits args =
        let shift = lanes in
        let mask d x =
          if byte then boundary "%spmovmskb %s, %s" prefix d (operand x)
          else if half then (
            if sse then (
              copy "xmm0" (operand x);
              simd "packsswb xmm0, xmm0";
              boundary "pmovmskb %s, xmm0" d;
              boundary "and %s, 255" d)
            else (
              simd "vpacksswb ymm0, %s, %s" (operand x) (operand x);
              simd "vpermq ymm0, ymm0, 216";
              boundary "vpmovmskb %s, xmm0" d))
          else if wide then (
            simd "vptestmd k1, %s, %s" (operand x) (operand x);
            boundary "kmovw %s, k1" d)
          else boundary "%smovmskps %s, %s" prefix d (operand x) in
        let d = dst () in
        match args with
        | [x] -> mask d x
        | [x; y] when half ->
            if sse then (
              copy "xmm0" (operand x);
              simd "packsswb xmm0, %s" (operand y);
              boundary "pmovmskb %s, xmm0" d)
            else (
              simd "vpacksswb ymm0, %s, %s" (operand x) (operand y);
              simd "vpermq ymm0, ymm0, 216";
              boundary "vpmovmskb %s, ymm0" d)
        | [x; y] ->
            mask d x;
            mask "r11d" y;
            boundary "shl r11d, %d" shift;
            boundary "or %s, r11d" d
        | _ -> assert false in
      let words op args =
        if not sse then reject loc
          "%s requires one 128-bit rack" (Word_group.name op);
        let open Word_group in
        match op, args with
        | Reverse_bytes, [x] ->
            require loc Target.Ssse3;
            needs_swap := true;
            let d = destructive x in
            simd "pshufb %s, XMMWORD PTR [rip + %s]"
              d (label "swap")
        | Carryless_mul (i, j), [x; y] ->
            require loc Target.Pclmul;
            let d = destructive x in
            simd "pclmulqdq %s, %s, %d" d (operand y) (i+16*j)
        | Sha256_rounds2, [x; y; w] ->
            require loc Target.Sha;
            copy "xmm0" (operand w);
            two "sha256rnds2" x y
        | Sha1_rounds4 phase, [x; y] ->
            require loc Target.Sha;
            let d = destructive x in
            simd "sha1rnds4 %s, %s, %d" d (operand y) phase
        | _, [x; y] ->
            require loc Target.Sha;
            let name = match op with
              | Sha1_message1 -> "sha1msg1"
              | Sha1_message2 -> "sha1msg2"
              | Sha1_next_e -> "sha1nexte"
              | Sha256_message1 -> "sha256msg1"
              | Sha256_message2 -> "sha256msg2"
              | _ -> assert false in
            two name x y
        | _ -> assert false in
      let shuffle indices args =
        if List.length indices <> lanes then
          reject loc "view shuffle requires %d lanes" lanes;
        let valid upper = List.for_all (fun n ->
          n >= 0 && n < upper) indices in
        match args with
        | [x] when sse && not half && valid 4 ->
            let control = List.fold_right (fun i acc ->
              (acc lsl 2) lor i) indices 0 in
            let d = dst ~reuse:x () in
            simd "pshufd %s, %s, %d" d (operand x) control
        | [lo; hi] when valid (lanes * 2) &&
            indices = List.init lanes ((+) (List.hd indices)) ->
            let offset = List.hd indices in
            if offset = 0 then ignore (destructive lo)
            else if offset = lanes then ignore (destructive hi)
            else if sse then (
              require loc Target.Ssse3;
              let d = destructive hi in
              simd "palignr %s, %s, %d" d (operand lo)
                (offset * item_size))
            else (
              let d = dst ~flexible:true
                ~reuse:(if dies lo then lo else hi) () in
              let a = operand lo and b = operand hi in
              if wide then
                simd "valignd %s, %s, %s, %d" d b a offset
              else if offset = lanes / 2 then
                simd "vperm2i128 %s, %s, %s, 33" d a b
              else (
                simd "vperm2i128 ymm0, %s, %s, 33" a b;
                let x, y = if offset < lanes / 2 then "ymm0", a
                  else b, "ymm0" in
                simd "vpalignr %s, %s, %s, %d"
                  d x y (offset * item_size mod 16)))
        | _ -> reject loc
            "view shuffle needs consecutive lanes from two racks" in
      (match i.op, i.args with
       | Fence, _ -> fence ()
       | Check (a, count, width), _ ->
           let last = a.offset + width in
           if a.index then (
             boundary "lea r11d, [r10 + %d]" last;
             boundary "cmp %s, r11d" (dword count))
           else boundary "cmp %s, %d" (dword count) last;
           trap "jb"
       | Store a, x :: _ ->
           if i.bank = Gpr then
             boundary "mov DWORD PTR %s, %s" (address a) (operand x)
           else boundary "%s %s, %s"
             unaligned (address a) (operand x)
       | Load a, _ ->
           let d = dst () in
           if i.bank = Gpr then
             scalar "mov %s, DWORD PTR %s" d (address a)
           else simd "%s %s, %s" unaligned d (address a)
       | Copy, [x] -> ignore (destructive x)
       | Complement, [x] ->
           let d = destructive x in
           scalar "not %s" d
       | Splat, [x] ->
           let d = dst () in
           let low = "xmm" ^ String.sub d 3 (String.length d - 3) in
           let src = match x with
             | Immediate n ->
                 boundary "mov r11d, %s" (constant n);
                 "r11d"
             | _ -> operand x in
           boundary "%smovd %s, %s" prefix low src;
           if sse then (
             if byte then simd "punpcklbw %s, %s" d d;
             if half || byte then simd "pshuflw %s, %s, 0" d d;
             simd "pshufd %s, %s, 0" d d)
           else if byte then simd "vpbroadcastb %s, %s" d low
           else if half then simd "vpbroadcastw %s, %s" d low
           else simd "vpbroadcastd %s, %s" d low
       | Binary (op, signed), [x; y] ->
           if i.bank = Gpr then gp_binary op signed x y
           else rack_binary op signed x y
       | Equal, [x; y] ->
           let x, y = pair true x y in
           let cmp = if byte then "pcmpeqb"
             else if half then "pcmpeqw" else "pcmpeqd" in
           if sse then two cmp x y
           else (
             let d = dst ~reuse:x () in
             if wide then (
               simd "vpcmpeqd k1, %s, %s" (operand x) (rack_operand y);
               simd "vpternlogd %s{k1}{z}, %s, %s, 255" d d d)
             else simd "v%s %s, %s, %s" cmp d (operand x) (rack_operand y))
       | Bits, args -> bits args
       | Lookup, [entries; x] ->
           if sse then (
             require loc Target.Ssse3;
             two "pshufb" entries x)
           else
             let d = dst ~flexible:true ~reuse:(if dies x then x else entries) () in
             simd "vpshufb %s, %s, %s" d (operand entries) (operand x)
       | Popcount, [x] ->
           if sse then reject loc "SSE2 has no population count";
           let d = dst ~reuse:x () in
           scalar "popcnt %s, %s" d (operand x)
       | Words op, args -> words op args
       | Shuffle indices, args -> shuffle indices args
       | Loop loop, _ ->
           let suffix = string_of_int i.id in
           let top = label ("loop" ^ suffix)
           and finish = label ("finish" ^ suffix) in
           let limit = operand loop.limit in
           (match loop.limit with
            | Id _ | Argument _ when loop.start = 0 ->
                boundary "xor r10d, r10d";
                boundary "test %s, %s" limit limit;
                boundary "jle %s" finish
            | _ ->
                boundary "mov r10d, %d" loop.start;
                boundary "cmp r10d, %s" limit;
                boundary "jge %s" finish);
           let reads = if forward && item_size = 4 then
             forwardable lanes loop.body
             else [] in
           let forwarded = List.map (fun (id, a, src) ->
             let r = allocate loc Gpr in
             Hashtbl.add regs id r;
             boundary "mov %s, DWORD PTR %s" r (address a);
             id, src) reads in
           let body = List.filter (fun st ->
             not (List.mem_assoc st.id forwarded)) loop.body in
           boundary ".p2align 4";
           mark top;
           (* Keep every invariant resident across the back edge.
              Only the incoming carried registers can be reused. *)
           let inner = Hashtbl.copy regs in
           let carried = forwarded @ loop.carried in
           let keep = Hashtbl.fold (fun n _ acc ->
             if List.mem_assoc n carried then acc
             else Id n :: acc) regs [] in
           let targets = List.map (fun (id, src) ->
             src, Hashtbl.find regs id) carried in
           region inner body (List.map snd carried @ keep) targets;
           let moves pairs = List.filter_map (fun (id, src) ->
             let d = Hashtbl.find regs id in
             let r = match src with
               | Id id -> Hashtbl.find inner id
               | _ -> assert false in
             if d = r then None else Some (d, r)) pairs in
           parallel (vector 0) copy (moves loop.carried);
           parallel "r11d" (fun d r -> scalar "mov %s, %s" d r)
             (moves forwarded);
           List.iter (fun (id, _) -> Hashtbl.remove regs id) forwarded;
           (* Both bounds and stride are nonnegative signed i32.
              The last increment fits unsigned i32. *)
           List.iter (fun (pointer, step) ->
             boundary "add %s, %d" pointer step) loop.steps;
           boundary "add r10d, %d" loop.stride;
           boundary "cmp r10d, %s" limit;
           boundary "jb %s" top;
           mark finish
       | _ -> assert false);
      List.iter (fun v -> List.iter (fun n ->
        if not (live n) then Hashtbl.remove regs n) (reads v)) i.args
    ) body in
  region (Hashtbl.create 32) instructions [] [];
  let saved = List.filter (fun r -> List.mem (dword r) !saved)
    Target.x86_callee_saved in
  let p format = Printf.bprintf buffer format in
  let name = run.run_name in
  p ".intel_syntax noprefix\n.text\n.p2align 4\n";
  p ".globl %s\n.type %s, @function\n%s:\n" name name name;
  List.iter (p "    push %s\n") saved;
  let windows = X86_schedule.emit order buffer (List.rev !code) in
  if not sse then p "    vzeroupper\n";
  List.iter (p "    pop %s\n") (List.rev saved);
  p "    ret\n";
  if !traps then p "%s:\n    ud2\n" (label "trap");
  if !needs_swap then (
    p ".p2align 4\n%s:\n" (label "swap");
    p "    .byte 3,2,1,0,7,6,5,4,11,10,9,8,15,14,13,12\n");
  p ".size %s, .-%s\n" name name;
  [fmt "%d lanes of %d bits over views" lanes (8 * item_size);
   (match order with
    | Source -> "schedule: source order"
    | Balanced -> fmt "schedule: %d mixed region%s" windows
        (if windows = 1 then "" else "s"))]

let compile ~profile ~features ~order buffer run =
  let attempt hoist forward =
    emit ~profile ~features ~order ~forward ~hoist buffer run in
  let forwarded hoist =
    try attempt hoist true with
    | Register_pressure (_, Gpr) -> attempt hoist false in
  try
    try forwarded true with
    | Register_pressure (_, Simd) -> forwarded false
  with Register_pressure (loc, bank) ->
    reject loc
      "native view run needs more %s registers, spilling is forbidden"
      (if bank = Gpr then "integer" else "rack")
