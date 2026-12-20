# The slow tier and whole programs

Slow code is a Kambr program's scalar orchestration: records, arrays, module
state, embedded data, control flow and calls to C. It's marked `slow` so that
nobody mistakes it for vector code. A whole scalar function is declared
`slow name(...)`, and a `slow { ... }` block is a lexical escape inside a run,
like Rust's `unsafe { ... }`, while the rack work around it stays vector code.

A program with any slow, run, record, union, state, embed, const or extern
definition is a whole program. On `wasm-simd128` and `wasm-simd128-relaxed` it
compiles to one C translation unit with a C entry point, the form required
by a C-only judge. On x86-64 and AArch64, Kambr emits native C and objects
that combine slow orchestration with register kernels, and SSE2, AVX2,
AVX-512 and NEON also compile [stack runs](02_packs_and_run.md#stack-runs).
The x86 profiles also compile
[integer view runs](02_packs_and_run.md#x86-view-runs).

## Native kernel calls

A native register kernel called from slow code takes uniform `f32`, `bool`,
`i32` or `u32` parameters and returns one of those types. Kambr selects the
kernel's instructions and checks them in the final object, while the platform
C compiler lowers the slow caller. Other native scalar kernel boundaries
remain work in progress.

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
scratch carry(<value: f32>) -> f32:
  <value>

slow main() -> i32:
  return i32(carry(<3.5>))
```

Where the selected profile supports it, a kernel may also broadcast its
uniforms and reduce a rack, including to a Boolean, which reaches slow code as
C `bool`:

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
scratch all_positive(<value: f32>) -> bool:
  all(<value> > <0.0>)

slow main() -> i32:
  if all_positive(<3.5>):
    return 1
  return 0
```

## Process arguments

`slow main` takes either no parameters, or an argument count and a pointer to
the strings:

<!-- kambr-check: run 1 -->
```kambr
slow main(argc: i32, argv: ptr ptr u8) -> i32:
  if is_null(argv[unchecked argc]):
    return argc
  return 255
```

`argc` includes the program name in `argv[0]`. Each string ends in a zero
byte, and `argv[argc]` is a null pointer. A UTF-8 character can take several
bytes. Pointer indexing is `unchecked`, so you have to stay inside the
argument count and the ends of the strings.

This compiles to C's `int main(int argc, char **argv)`, so it needs the
platform's C runtime, or WASI libc on WebAssembly. `main` gets a copy of the
pointer array that's freed when it returns, so don't keep its address. With
`kambrc --interpret`, `argv[0]` is the path of the source file. In the browser
it's `program`, and there are no other arguments.

## An example

<!-- kambr-check: run 33 -->
```kambr
pack Samples {
  f32: value;
  u8: quality;
}

run weigh(samples: stack Samples, <scale: f32>) -> stack Samples:
  let quality = to_f32(widen(samples.quality))
  samples with { value: samples.value * <scale> + quality }

run running_sum(x: []f32, out: mut []f32, <n: i32>):
  total := <0.0>
  for <i: i32> from <0> up to <n> by <4>:
    total <- total + x[<i>]
    out[<i>] <- total

state calls: i32 := 0

slow main() -> i32:
  values: [8]f32 := [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0]
  qualities: [8]u8 := [0, 1, 0, 1, 0, 1, 0, 1]
  let weighed = weigh(stack Samples { value: values, quality: qualities }, <0.5>)
  sums: [8]f32 := [0.0; 8]
  running_sum(weighed.value, sums, <8>)
  calls <- calls + 1
  return i32(sums[7] * 4.0) + calls
```

## Slow blocks

`slow {` starts scalar code and `}` goes back to whatever's around it. Inside,
you can use loops, calls, records, arrays and module state. The last
expression is the block's value. If the block ends in a semicolon or has no
last expression, it has no value.

<!-- kambr-check: run 22 -->
```kambr
run shift(values: []i32, out: mut []i32, <steps: i32>):
  let rack = values[<0>]
  let <offset: i32> = slow {
    total: i32 := 0
    for index from 0 up to steps:
      total <- total + index
    total
  }
  out[<0>] <- rack + <offset>

slow main() -> i32:
  values: [4]i32 := [1, 2, 3, 4]
  shifted: [4]i32 := [0; 4]
  shift(values, shifted, <3>)
  return shifted[0] + shifted[1] + shifted[2] + shifted[3]
```

Inside the block, `steps` is a plain scalar. Outside it, `<offset>` broadcasts
the result.

Blocks can be nested. Names declared in a block end at its `}`. They can't
reuse a name from around the block, but two blocks side by side can use the
same one. A block in a slow function can change that function's variables. A
block in a run can read the run's uniforms and scalar views, and write to a
mutable view. It can't touch a rack, a mask, a rack array or a stack column.
Its value is always a scalar or nothing, so a local array, record or view
can't get out.

Use semicolons to put several statements on one line.
`slow { let x = 2; x + 1 }` gives 3. Longer blocks are indented like any other
Kambr body, and `slow {}` is empty. In a slow function, `return` inside a
block returns from the function. A run can't return early, and `break` and
`continue` in one of its blocks only affect loops in that block.

A slow block can't appear in a scratch, comb or fused region. In an x86 view
run the compiler can place independent rack instructions between the
instructions of a straight-line scalar block. Stores and checks that can trap
still happen in order. Try both schedules in
[lesson 13](../PLAYGROUND.md#13-scalar-and-vector-instructions).

## Definitions

| Definition | Meaning |
| --- | --- |
| `slow name(parameters) -> T:` | a scalar function, with or without `-> T` |
| `extern slow name(parameters) -> T from "header.h"` | a C function |
| `record Name { T: field, field; }` | a record with Kambr's layout |
| `record Name from "header.h" { T: field; }` | a C struct |
| `union Name from "header.h" { T: field; }` | a C union |
| `state name: T := constant`, `state name: T` | module state |
| `embed name from "file"` | a file's bytes |
| `const name: T = constant` | a compile-time constant |

`slow main() -> i32` is the program's entry point. A value-returning slow
function needs a return on every path. Slow functions may call each other in
any order and recurse.

A record declared with a header is a C struct with C's layout. The unit
includes the header, and each declared scalar, pointer or scalar-array field
gets a `_Static_assert` that its C size matches. Function-pointer fields are
also checked. Other records have Kambr's layout. A record can't contain
itself, directly or through other records.

`state` is a C static that keeps its value for the life of the process,
starting from a constant or zero. `embed` makes a file's bytes a read-only
`[]u8`, a 16-byte-aligned static. `const` binds a compile-time value computed
from literals, and vector code may use an integer or float constant as a
literal.

`extern slow` declares a C function from a header. Its parameters are
scalars, pointers, records passed by value and typed function pointers.

### Opaque C pointer types

An empty header-backed declaration preserves a C API's opaque typedef:

<!-- kambr-check: frontend -->
```kambr
record wasm_trap_t from "wasmtime.h" {}
record wasmtime_caller_t from "wasmtime.h" {}

extern slow inspect(caller: ptr wasmtime_caller_t) -> ptr wasm_trap_t from "wasmtime.h"
```

The header alone defines the type's layout. These types are used through
pointers, including exact pointee types in callback signatures, and by-value
use, record construction and empty Kambr-owned records are rejected.

### C unions

A header-backed union's members all overlap the same storage, and C
determines its size, alignment and ABI. An ordinary slow parameter borrows a
union as it borrows a record, while an imported C parameter passes it by
value.

<!-- kambr-check: frontend -->
```kambr
union foreign_value_t from "values.h" {
  i32: i32;
  i64: i64;
  f64: f64;
  [16]u8: v128;
}

slow integer_value(value: i64) -> foreign_value_t:
  return foreign_value_t { i64: value }
```

A union literal selects exactly one member, and a field assignment changes the
active member. Kambr adds no hidden tag and doesn't define reading an inactive
member, so read the member selected by the C API's protocol, such as a
neighbouring tag, and use a numeric `bitcast` for an equal-width bit
conversion. Reading the wrong member, or keeping a pointer after its storage
ends, is the caller's responsibility.

Aggregate identifiers may keep a C typedef's lowercase spelling, and members
may use primitive spellings such as `i32`, as in `value.i32`. The generated C
checks that the header declares a union whose declared members overlap at
offset zero with matching sizes. The interpreter rejects C union storage,
which has no platform C layout, and Kambr-owned union layouts remain work in
progress.

## Types

| Type | Meaning |
| --- | --- |
| `i8` … `u64`, `f32`, `f64`, `bool` | scalars |
| `[N]T` | an array of `N >= 1` elements held by value |
| `[]T` | a view: a borrowed run of elements with an `i32` count |
| `ptr T` | a C pointer, for extern interoperation |
| `ptr const T` | a C pointer through which the pointed-to object is read-only |
| `ptr ()` | an opaque C `void *` |
| `slow(T, ...) -> U` | a typed C function pointer |
| `Name` | a record |
| `stack Name` | a stack: its count and a view of each column |
| `mut T` | in a parameter list: a view, array or record writable by the callee |

Arrays and records are values, so binding or assigning one copies it, while
views and pointers refer to existing storage. A slow parameter of array or
record type is passed by reference and is read-only unless declared `mut`, in
which case its argument needs to be a writable location in the caller. A view
parameter is passed by value and is writable through when declared `mut []T`.

Slow code holds individual packs as ordinary records and has no rack or mask
values. It builds a stack from writable views or arrays, one for each of the
pack's fields, as in `stack Samples { value: values, quality: qualities }`,
and [moves and copies](02_packs_and_run.md#moves-and-copies) defines its
count, columns, moves and copies. Slow functions can't take or return stacks.

## Statements

| Form | Meaning |
| --- | --- |
| `let name = e`, `let name: T = e` | immutable binding |
| `name := e`, `name: T := e` | mutable binding |
| `place <- e` | assign a variable, state, field or element |
| `if c:` … `else if c:` … `else:` | conditional |
| `while c:` | loop |
| `for i from a up to b:`, `... by s:` | counted loop over `a <= i < b` |
| `break`, `continue` | inside a loop |
| `return`, `return e` | leave the function |
| `e` | a call evaluated for its effect |

Once you've used a name you can't use it again in the same scope, or in a
block inside it, even for a module definition. Loops count in `i32` unless you
give the index another type. The step has to be positive. The loop stops when
it reaches the bound and doesn't take another step past it, so counting up to
the biggest `i32` won't overflow.

## Expressions

Operands of an arithmetic or comparison operator have one type, because there
are no implicit conversions. A literal takes the type of the operand beside it
or the type expected in its position, and otherwise has type `i32` and needs
to fit its range.

Integer `+`, `-`, `*`, `/`, `%` and negation are checked: overflow, division
by zero and the most negative value divided by `-1` trap. `%` is integer
remainder, truncating as C does. `wrap_add`, `wrap_sub` and `wrap_mul` wrap
explicitly. Float arithmetic is IEEE 754 in the operand's precision.

| Form | Meaning |
| --- | --- |
| `T(x)` | a checked conversion, which traps unless the value fits `T`. A float converts to an integer toward zero, and an integer to a float to nearest |
| `wrap(T, x)` | the low bits of an integer, as integer type `T` |
| `bitcast(T, x)` | the same bits as a numeric type of the same width |
| `if c then a else b` | evaluates `c`, then only the chosen branch |
| `a[i]` | checked element: traps unless `0 <= i < count` |
| `a[unchecked i]` | element at `i`, with bounds checked by the caller |
| `r.field`, `p.field` | a record's field, directly or through a pointer |
| `Name { field: e, ... }` | a record literal specifying every field |
| `[a, b, c]`, `[e; n]` | array literals |
| `"text"` | a string literal, only as an extern's `ptr const u8` or `ptr const i8` argument |

Slow code's built-in functions:

| Functions | Meaning |
| --- | --- |
| `sqrt` `exp` `log` `log2` `tanh` `floor` `ceil` | of floats |
| `abs` `min` `max` | of any number |
| `bit_not` `bit_and` `bit_or` `bit_xor` `bit_andnot` | of integers |
| `shift_bits_left` `shift_bits_right` `shift_bits_right_signed` `rotate_bits_left` `rotate_bits_right` | the count taken modulo the operand's bits |
| `count_leading_zeros` `count_trailing_zeros` `popcount` | of integers |
| `wrap_add` `wrap_sub` `wrap_mul` | integer arithmetic that wraps |
| `count(v)` | the elements of a view or array |
| `slice(a, start, count)` | a checked subview |
| `unchecked_view(p, count)` | a view of a pointer's elements |
| `addr(place)`, `is_null(p)` | a pointer to a location, and a test for null |

A pointer carries no bounds, so it's always indexed `p[unchecked i]`.

`exp`, `log`, `log2` and `tanh` are fixed sequences of binary32 operations
(Cephes' single-precision polynomials), the same in slow code, in racks and in
the interpreter, so every target agrees bit for bit. Float `min` and `max` of
a NaN give a NaN. Of two zeros, `min` gives negative zero if either is, and
`max` positive zero if either is.

### Read-only pointers

`ptr const T` corresponds to `const T *`. It prevents writes through that
pointer, although another writable alias may still change the same object,
and an immutable `let` binding separately prevents replacing the pointer
itself.

`addr(place)` produces a writable pointer when the location is writable and a
read-only pointer otherwise. Taking the address of a checked element checks
its bounds immediately. A writable pointer may be borrowed as `ptr const T`,
but nested pointer types need to match exactly at every deeper level, so a
pointer to writable pointers can't implicitly become a pointer to read-only
pointers.

`unchecked_view` and erasure through `ptr ()` or `ptr const ()` preserve a
pointer's access, so a view formed from `ptr const T` is `[]T`. A writable
view may be borrowed as `[]T`. The caller is responsible for a pointer's
lifetime, bounds and alignment.

<!-- kambr-check: run 11 -->
```kambr
slow read(value: ptr const i32) -> i32:
  return value[unchecked 0]

slow main() -> i32:
  value: i32 := 7
  let borrowed: ptr const i32 = addr(value)
  value <- 11
  return read(borrowed)
```

## Function pointers and callbacks

`slow(i32) -> i32` is a C function pointer to a function taking an `i32` and
returning an `i32`, and `-> ()` declares a callback returning C `void`.
Function-pointer arguments and results use the platform C ABI and may be
scalars, data pointers, other function pointers or C aggregates passed by
value.

`addr(function)` takes the address of a slow function or an imported C
function. A callback carries no captured variables, so its context is passed
explicitly. For an opaque C context, `ptr ()` corresponds to `void *` and
`ptr const ()` to `const void *`, and callback signatures keep these
qualifiers in imported and exported C declarations.
`bitcast(ptr (), pointer)` erases a data pointer's type, and
`bitcast(ptr Context, opaque)` restores it. When accessed, the context needs
to remain alive and have the restored type and alignment.

<!-- kambr-check: run 12 -->
```kambr
record Context {
  i32: total;
}

slow add(opaque: ptr (), value: i32) -> i32:
  let context = bitcast(ptr Context, opaque)
  context.total <- context.total + value
  return context.total

slow apply(callback: slow(ptr (), i32) -> i32, context: ptr ()) -> i32:
  return callback(context, 8)

slow main() -> i32:
  context: Context := Context { total: 4 }
  return apply(addr(add), bitcast(ptr (), addr(context)))
```

Function pointers can be stored in records, arrays and module state, returned
from functions and passed between C and Kambr. A binding is called as
`callback(arguments)`, and a record field is bound first, as in
`let callback = hooks.callback`. A zero-initialised function pointer is null,
so `is_null(callback)` detects it, and calling it traps.

Ordinary slow aggregate parameters borrow through Kambr's own convention, so a
slow callback that accepts a record or array needs an explicit `ptr T`
parameter. `addr(main)` is rejected because the process entry has a
compiler-generated startup adapter. Function pointers can't be converted to
data pointers, and slow code has no closures or lambdas.

## Calling vector code

Slow code calls a stack run as an expression returning its result's stack, a
general run as a statement, and a scratch or comb as an expression:

<!-- kambr-check: run 7 -->
```kambr
scratch score(<x: f32>, <y: f32>) -> f32:
  extract(<x> * <y> + <1.0>, 0)

slow main() -> i32:
  let a = 2.0
  let b = 3.0
  let best = score(<a>, <b>)
  return i32(best)
```

Views and stacks are passed bare, and an array passed where a view is
expected lends all its elements. Every scalar argument is marked `<...>`, as
in `<name>`, `<3>`, `<record.field>` or `<view[index]>`, because it becomes a
rack in the callee. Slow code can call a scratch or comb only when all its
parameters are uniform and its result is a scalar.

## The explicitness rules

- You can't have a rack, a mask or a rack array in slow code at all. That goes
  for arguments and results too.
- To do vector work from slow code, call a run. You can also call a scratch or
  a comb if all its parameters are uniform. Put `<...>` around each number
  that turns into a rack. That's the only place slow code can use them.
- It doesn't work the other way round. Vector code can't call slow code or an
  extern, or read module state, unless it's inside a slow block.
- In vector code you mark a uniform twice, once where you declare it and again
  where you use it. That way you can always see a broadcast. If a calculation
  won't fit in the target's racks, Kambr rejects it.
- If you had a rack before a slow block, you've still got it afterwards. The
  block can't touch it.
- You can't put slow code in a fused binding.
- An `if` in slow code is an ordinary branch. It can decide whether to call a
  run, and it can't choose between lanes. You need a tine for that, or an `if`
  on a mask.

Your vector code comes out the same either way. If you move a scratch from its
own file into a big program, it still gets the same compiler and the same
checks. The slow code is ordinary C, in the same file.

## Executable semantics

`kambrc --interpret` defines what a whole program means, independently of its
C. It runs slow code over values, copying records and arrays and aliasing
views and pointers. It traps where the C traps: checked arithmetic,
conversions, indexing, slices and the counts at run calls, and only the frame
stack's limit is missing. The interpreter evaluates a run's rack
expressions in the same reference semantics as scratches. An extern has no
implementation there, so programs that call C are tested through C.

## The C unit

You can call a slow function from C by its name, on WebAssembly as well. A
`main` with no parameters comes out as `int main(void)`. Records, arrays and
views turn into structs, and module state and embedded files into statics. A
run is an external `void` function, and it's never inlined. If one of your
checks fails while the program is running, it calls `__builtin_trap`.

On a native target the arguments go the way your platform's C compiler would
send them. Numbers and pointers are passed by value. For an array or a record
it's a pointer, and the caller still owns what it points to. If a record came
from a header it keeps the layout it had in C, padding and all. There's only
one copy of the module state for the whole process, so if two threads are
going to use it you'll need a lock.

On WebAssembly, a run calls a separate scalar helper for each slow
block. The helper receives uniforms by value and views as pointer and
count pairs. In an x86 view run the compiler selects the instructions
for the block directly. Ordinary slow functions still use the C ABI.

All the arrays and records in a slow function share one frame. If that's 256
bytes or less, it goes on the normal stack. Anything bigger goes in an arena
that belongs to Kambr. We did that because of WebAssembly, where wasm-ld gives
you a 64 KiB stack and puts it right after the static data. If a big array ran
off the end of it, it would write over your data and carry on, and nothing
would trap. On a native target every thread has an arena of its own.

The arena is 4 MiB. You can change that by defining `KAMBR_FRAME_BYTES` when
you compile the C, and remember that padding counts. When a function returns,
its result is copied out and its frame is free again. If the arena is full the
program traps, and it does the same if there wasn't enough memory for the
arena to begin with. Don't use `longjmp` to jump out over a Kambr function
that's still running, because its frame would never be freed.

## Verification

For a native mixed program, `--emit-obj` and `--verify-native` both check each
embedded register kernel, stack run and x86 view run in the final object. The
ordinary slow functions keep the platform compiler's C semantics and aren't
held to these instruction checks. A slow-only unit uses `--emit-obj`.

On WebAssembly, `kambrc --verify-native` compiles and disassembles the unit.
Every scratch and comb needs to use only locals, constants and register SIMD.
A run may call only the scalar helpers for its explicit slow blocks, matched
by each call's relocation, and the verifier rejects every other call,
indirect or tail calls, and `global.get` or `global.set`. A run therefore has
no C stack frame, and no rack passes through unnamed memory. Each SIMD
instruction needs to come from instruction selection for its source
operations or be one of Clang's documented substitutions:

- constants folded into `v128.const`
- splats of loads turned into splatting loads
- zero- and sign-extending loads
- a signed or unsigned twin
- a reversed or complemented comparison
- an add for a subtraction of a constant or a doubling
- scalar float arithmetic computed in a vector lane

A run also may have no more lane extractions and replacements, and no more
loops, than its source states. Slow code is scalar and exempt from these
rules, so Clang may use SIMD moves to copy its aggregates.
