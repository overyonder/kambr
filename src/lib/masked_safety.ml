(** What has to happen before an operation can run in a lane that's switched
    off.

    Vector instructions work on every lane, so a floating-point operand in an
    inactive lane is replaced with one of the safe values below first. *)

open Ast

type builtin = Sanitized | Unsupported

let classify_builtin = function
  | "sqrt" | "sin" | "cos" | "tan" | "exp" | "log" | "abs"
  | "floor" | "ceil" | "trunc" | "nearest" | "min" | "max" | "pow" | "atan2" | "select"
  | "to_f32" | "to_i32" | "to_u32" ->
      Sanitized
  | _ -> Unsupported

let supports_binop = function Mod -> false | _ -> true

(** A benign value for an inactive operand of a binary floating-point op.
    Multiplication and division use one so sanitization cannot manufacture
    [0 * infinity].  Other arithmetic and comparisons use zero. *)
let binop_operand op operand_index =
  match op with
  | Mul -> 1.0
  | Div -> if operand_index = 0 then 0.0 else 1.0
  | _ -> 0.0

(** Benign inactive arguments for supported math built-ins. *)
let builtin_operand name operand_index =
  match name with
  | "sqrt" | "log" | "pow" -> 1.0
  | "atan2" -> if operand_index = 0 then 0.0 else 1.0
  | _ -> 0.0

let fma_operand _operand_index = 0.0
