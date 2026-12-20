(** Cross-lane operations on four unsigned words. Lanes are
    numbered in increasing address order. The group is one
    whole rack, including for the two 64-bit polynomial inputs. *)

type t =
  | Reverse_bytes
  | Carryless_mul of int * int
  | Sha1_message1 | Sha1_message2 | Sha1_next_e
  | Sha1_rounds4 of int
  | Sha256_message1 | Sha256_message2 | Sha256_rounds2

let name = function
  | Reverse_bytes -> "reverse_bytes"
  | Carryless_mul _ -> "carryless_mul"
  | Sha1_message1 -> "sha1_message1"
  | Sha1_message2 -> "sha1_message2"
  | Sha1_next_e -> "sha1_next_e"
  | Sha1_rounds4 _ -> "sha1_rounds4"
  | Sha256_message1 -> "sha256_message1"
  | Sha256_message2 -> "sha256_message2"
  | Sha256_rounds2 -> "sha256_rounds2"

let signatures =
  [ Reverse_bytes, 1, [];
    Carryless_mul (0, 0), 2, [1; 1];
    Sha1_message1, 2, []; Sha1_message2, 2, [];
    Sha1_next_e, 2, []; Sha1_rounds4 0, 2, [3];
    Sha256_message1, 2, []; Sha256_message2, 2, [];
    Sha256_rounds2, 3, [] ]

let signature n =
  List.find_opt (fun (op, _, _) -> name op = n) signatures

let controls = function
  | Carryless_mul (a, b) -> [a; b]
  | Sha1_rounds4 phase -> [phase]
  | _ -> []

let select op args =
  match op, args with
  | Carryless_mul _, [a; b] -> Carryless_mul (a, b)
  | Sha1_rounds4 _, [phase] -> Sha1_rounds4 phase
  | _, [] -> op
  | _ -> invalid_arg "word group controls"

(* Executable semantics for the interpreter, independent of
   instruction selection. A SHA-1 group starts at lane three,
   a SHA-256 message at lane zero. *)
let evaluate op args =
  let open Int32 in
  let ( +: ) = add and ( ^: ) = logxor in
  let rol x n = logor (shift_left x n)
    (shift_right_logical x (32 - n)) in
  let ror x n = rol x (32 - n) in
  let choose x y z = z ^: logand x (y ^: z) in
  let majority x y z =
    logor (logand x y) (logand (x ^: y) z) in
  let apply = function
    | Reverse_bytes, [a] ->
        Array.map (fun x ->
          logor (logand (rol x 8) 0x00ff00ffl)
            (logand (ror x 8) 0xff00ff00l)) a
    | Carryless_mul (i, j), [a; b] ->
        let bit v base k =
          logand (shift_right_logical
            v.(2 * base + k / 32) (k mod 32)) 1l in
        let out = Array.make 4 0l in
        for x = 0 to 63 do
          if bit a i x <> 0l then
            for y = 0 to 63 do
              let k = x + y in
              out.(k / 32) <- out.(k / 32) ^:
                shift_left (bit b j y) (k mod 32)
            done
        done;
        out
    | Sha1_message1, [a; b] ->
        [|a.(0) ^: b.(2); a.(1) ^: b.(3);
          a.(2) ^: a.(0); a.(3) ^: a.(1)|]
    | Sha1_message2, [a; b] ->
        let w = rol (a.(3) ^: b.(2)) 1 in
        [|rol (a.(0) ^: w) 1; rol (a.(1) ^: b.(0)) 1;
          rol (a.(2) ^: b.(1)) 1; w|]
    | Sha1_next_e, [a; b] ->
        [|b.(0); b.(1); b.(2); b.(3) +: rol a.(3) 30|]
    | Sha1_rounds4 phase, [s; w] ->
        let f, k = match phase with
          | 0 -> choose, 0x5a827999l
          | 2 -> majority, 0x8f1bbcdcl
          | _ ->
              (fun x y z -> x ^: y ^: z),
              (if phase = 1 then 0x6ed9eba1l else 0xca62c1d6l) in
        let rec round i a b c d e =
          if i < 0 then [|d; c; b; a|]
          else
            let t = rol a 5 +: f b c d +: e +: w.(i) +: k in
            round (i - 1) t a (rol b 30) c d in
        round 3 s.(3) s.(2) s.(1) s.(0) 0l
    | Sha256_message1, [a; b] ->
        let sigma x =
          ror x 7 ^: ror x 18 ^: shift_right_logical x 3 in
        Array.mapi (fun i x ->
          x +: sigma (if i = 3 then b.(0) else a.(i+1))) a
    | Sha256_message2, [a; b] ->
        let sigma x =
          ror x 17 ^: ror x 19 ^: shift_right_logical x 10 in
        let x = a.(0) +: sigma b.(2)
        and y = a.(1) +: sigma b.(3) in
        [|x; y; a.(2) +: sigma x; a.(3) +: sigma y|]
    | Sha256_rounds2, [u; v; w] ->
        let rec round i a b c d e f g h =
          if i = 2 then [|f; e; b; a|]
          else
            let s1 = ror e 6 ^: ror e 11 ^: ror e 25
            and s0 = ror a 2 ^: ror a 13 ^: ror a 22 in
            let t = h +: s1 +: choose e f g +: w.(i) in
            round (i+1) (t +: s0 +: majority a b c)
              a b c (d +: t) e f g in
        round 0 v.(3) v.(2) u.(3) u.(2)
          v.(1) v.(0) u.(1) u.(0)
    | _ -> invalid_arg "word group operands" in
  let result = apply (op, List.map (Array.map Int64.to_int32) args) in
  Array.map (fun x -> Int64.logand (Int64.of_int32 x)
    0xffffffffL) result
