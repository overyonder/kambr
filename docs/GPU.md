# GPU profiles

Kambr's GPU backend is a proposal. The first target would use NVIDIA PTX and
check the compiled kernel before launch. The design specifies how lanes map to
threads, where intermediate values live and how kernels access memory and
synchronise.

<figure class="diagram diagram-gpu-rack">
<div class="diagram-scroll" tabindex="0" role="region" aria-label="GPU rack diagram, scroll horizontally on a narrow screen">
<svg viewBox="0 0 680 264" role="img" aria-labelledby="gpu-rack-title gpu-rack-description">
<title id="gpu-rack-title">A GPU rack spans a warp</title>
<desc id="gpu-rack-description">A column maps to 32 thread lanes, and a mask disables selected lanes. Hardware schedules the warp, while Kambr defines and verifies the lane mapping.</desc>
<text class="diagram-label" x="18" y="24">Proposed NVIDIA rack: 32 thread lanes</text>
<rect class="diagram-cell diagram-cell-active" x="18" y="40" width="644" height="34" rx="4"/>
<text class="diagram-value" x="340" y="57">Column in memory: values 0 … 31</text>
<path class="diagram-flow" d="M68 80 V104 M176 80 V104 M284 80 V104 M392 80 V104 M500 80 V104 M610 80 V104"/>
<rect class="diagram-cell diagram-cell-active" x="18" y="110" width="100" height="40" rx="4"/>
<rect class="diagram-cell diagram-cell-idle" x="126" y="110" width="100" height="40" rx="4"/>
<rect class="diagram-cell diagram-cell-active" x="234" y="110" width="100" height="40" rx="4"/>
<rect class="diagram-cell diagram-cell-active" x="342" y="110" width="100" height="40" rx="4"/>
<rect class="diagram-cell diagram-cell-idle" x="450" y="110" width="100" height="40" rx="4"/>
<rect class="diagram-cell diagram-cell-active" x="558" y="110" width="104" height="40" rx="4"/>
<text class="diagram-value" x="68" y="130">lane 0</text>
<text class="diagram-value" x="176" y="130">lane 1</text>
<text class="diagram-value" x="284" y="130">lane 2</text>
<text class="diagram-value" x="392" y="130">…</text>
<text class="diagram-value" x="500" y="130">lane 30</text>
<text class="diagram-value" x="610" y="130">lane 31</text>
<rect class="diagram-operation" x="18" y="178" width="644" height="36" rx="4"/>
<text class="diagram-instruction" x="340" y="196">The operation runs in each participating lane.</text>
<text class="diagram-label" x="18" y="249">Kambr checks the mapping. Hardware schedules the warp.</text>
</svg>
</div>
<figcaption>One rack spans a warp. Grey lanes illustrate a programmer-selected mask.</figcaption>
</figure>

## Racks and lanes

A CPU rack is one vector register. A GPU rack will be spread across a warp,
wave or subgroup, with one lane in each invocation, like NVIDIA's
[SIMT model](https://docs.nvidia.com/cuda/cuda-programming-guide/03-advanced/advanced-kernel-programming.html#simt-execution-model).
Looping over the whole rack inside one invocation will break the profile's
rules.

| Property | Physical CPU profile | Proposed NVIDIA profile |
| --- | --- | --- |
| Rack | one vector register | one 32-thread warp |
| Lane | a register component | a value held by one thread |
| Uniform | one scalar broadcast into the rack | one value shared by the warp |
| Tine | a vector mask | a predicate for each thread |
| Lane exchange | vector shuffle or reduction | explicit warp collective |
| Physical registers | allocated by Kambr | allocated by NVIDIA, then checked in the cubin |
| Scheduling | Kambr's instruction sequence, executed by the CPU | NVIDIA's instruction schedule and hardware warp scheduling |

A program can leave lanes inactive. The proposed verifier would distinguish
uniform control flow from lane-dependent choices and reject serial loops
introduced by the compiler.

## Matrix products, formats and fused regions

An NVIDIA chip has two kinds of core that can multiply matrices. Tensor cores
do it a tile at a time and that's all they're for. CUDA cores do general
arithmetic, one number in each lane. The same product can run on either and
give you an answer, so if a program that's mostly matrix multiplication ends
up on the CUDA cores, the only sign is that it's slow. The proposed profile
would check three things in each compiled kernel.

**Matrix products use tensor cores.** The compiler would reject a product
without a matching tensor-core instruction. You could explicitly choose CUDA
cores with `slow { ... }` for work such as a convolution too small to tile.

**The kernel preserves the declared number format.** If you ask for FP8, you
don't want to find out later that you've been given a BF16 product. The
compiler would never swap one for the other, and it would reject a format that
the hardware doesn't support. It would also warn you if a narrower format ran
at the same speed and could hold all the values exactly.

**A fused region runs in one kernel.** If every step were a kernel of its own,
each result would have to go out to device memory and be read back in for the
next one. That's a slow trip. In a fused region the results in between stay in
registers or shared memory, and the verifier would reject a kernel that
spilled them or sent them out to device memory.

## First profile: NVIDIA PTX

We'd start with one GPU, `sm_120a`, and call the profile `nvidia-ptx-sm120a`.
We picked it because nothing else in
[PTX ISA 8.7](https://docs.nvidia.com/cuda/archive/12.8.1/parallel-thread-execution/index.html)
can do the block-scaled, 4-bit and 6-bit kinds of `mma`. You'd get 32 lanes to
a rack and 64-bit addresses, and you'd need
[CUDA 12.8.1](https://docs.nvidia.com/cuda/archive/12.8.1/cuda-toolkit-release-notes/index.html#cuda-toolkit-major-component-versions).
We'd pin its programs by their hashes, so that everybody has the same ones.
Another GPU, or an operation that isn't in the table below, would need a
checked profile of its own. If you wrote something that the profile couldn't
do, the error would give you the line it's on, the profile and the rule that
it broke.

| Area | Initial support |
| --- | --- |
| Values | `f32` lane values and predicates, 32-bit integer indices and 64-bit device addresses. Uniformity is tracked separately |
| Arithmetic | binary32 add, subtract, multiply, divide, square root, explicit FMA, ordered comparisons and selection. Divide and square root require correctly rounded forms |
| Floating point | round to nearest, ties to even, with subnormals preserved. Explicit FMA has one rounding. Fused regions may contract under published rules. No implicit fast-math |
| Masks | source through/sweep priority, no inactive memory effects, safe operands or verified predication for partial arithmetic |
| Collectives | broadcast, static shuffle, ballot and ordered float reductions/scans through published warp-shuffle sequences. Participation and reduction order are explicit |
| Memory | typed structure-of-arrays global loads/stores, with alignment, count and lane-to-address mapping. Tails suppress out-of-bounds accesses |
| Control | uniform bounds and source traversal control are permitted. Pure fused regions forbid calls and hidden lane loops |
| Matrix products | warp-level `mma` in each form `sm_120a` provides: block-scaled NVFP4 and MXFP4 (`kind::mxf4nvf4`), FP4, FP6 and FP8 in any pairing (`kind::mxf8f6f4`), INT8, FP16, BF16 and TF32, with FP32 accumulation |
| Initial exclusions | shared-memory collectives, atomics, dynamic allocation, recursion, device callbacks, scatter and unsupported numerical functions |

Say you've got 40 numbers. Every warp has 32 threads in it, so you'd need two
warps, and 24 of the 64 threads would have no number to work on. They couldn't
just go home. When a warp adds up its lanes or shuffles them, all of its
threads have to take part, and they all have to agree on the mask. So the
spare threads would stay until that was finished and put in something
harmless, such as a 0 in a sum. They'd never touch memory past the end of your
numbers.

You can't count on the threads keeping in step with each other either, because
nothing says that they have to. If a shuffle read from a lane that wasn't
there, the checker would reject it. It would also reject a collective if it
couldn't work out who was taking part.

## Compilation and final-code verification

```text
Kambr source and GPU lane contract
  -> checked IR: uniformity, masks and memory effects
  -> inspectable PTX 8.7 for sm_120a
  -> pinned ptxas: ahead-of-time cubin
  -> nvdisasm and cuobjdump: instructions, control flow and resources
  -> Kambr's sm_120a artifact verifier
  -> exact verified cubin loaded by the runtime
```

NVIDIA's tools pick the final instructions, registers and schedule on this
profile, so Kambr will check the result. It'll use NVIDIA's
[binary utilities](https://docs.nvidia.com/cuda/cuda-binary-utilities/) to go
through every instruction and path that can run, and compare them with the
profile's rules for lanes, masks, memory and collectives. It'll also check the
`STACK` and `LOCAL` counts. Unknown instructions, calls it can't see into and
loops it can't explain are all rejected. A pure region can't spill, reload,
call or loop over lanes. Address calculations and traversal have their own
rules.

## Artifact identity and runtime boundary

A kernel would be checked once, and then only those exact bytes would be
allowed to run. If you wanted different flags you'd have to build it and have
it checked again. The driver wouldn't get to compile the PTX itself, either.
To be sure which bytes they were and where they'd come from, the verifier
would keep the hashes of the source, the PTX and the cubin, along with the
profile, the target, both ABIs and the versions of everything that built them.
Running the kernel would add the driver and the device to that. If you changed
the driver we'd have to run it again.

The caller would look after the memory. That means allocating it, keeping it
alive for as long as the kernel needs it, putting work on the stream in the
right order and synchronising, and dealing with any errors from the launch.
Kambr's side would be a separate C ABI that loads a checked kernel and
launches it. You'd give it a CUDA context, a stream and a versioned struct of
parameters, where each column is a device address with a count and an
alignment. Kambr would compile straight to PTX, with no CUDA C++ in between.

## Guarantees and measurements

| Compilation or artifact verification | Execution and measurement |
| --- | --- |
| lanes map to threads, without a hidden serial lane loop | enough independent warps to use the device |
| matrix products on tensor-core instructions, in their declared formats | how fully the tensor cores are kept busy |
| one kernel per fused region, with its intermediate values kept on chip | memory bandwidth achieved between regions |
| permitted predicates, control flow and collective participation | input-dependent inactive lanes |
| no forbidden spills, reloads or helpers in checked regions | achieved occupancy and whether another register policy is faster |
| parameter layout and lane-to-address pattern | memory transactions, caches and transfer overhead |
| numerical semantics and explicit synchronisation scopes | elapsed time and application throughput |

The more registers each thread uses, the fewer warps fit on the chip at once,
and NVIDIA has some
[notes on that](https://docs.nvidia.com/cuda/cuda-programming-guide/02-basics/writing-cuda-kernels.html#registers).
Sometimes a program would run faster if it spilled a few registers and made
room for more warps. The strict profile would still say no. We'd make a looser
one for people who want that.

## Verification tests

First we'd check the answers. The same work would be done separately on a CPU
and the two compared, for the lane mapping, mask priority, tails, collectives
and the awkward corners of floating point. That would include having no data
at all, a warp that's only part full, threads that don't turn up and a shuffle
from a lane that isn't there.

Then we'd write broken kernels on purpose, to see whether the verifier catches
them. One might work out its addresses in the wrong pattern. Another might
have a branch that some lanes take and others don't, where they should all
have gone the same way. We'd also take a kernel that had passed and change its
bytes, its architecture, its flags or its launch data, to be sure that the
pass didn't go with it.

## Later portable and physical profiles

A later
[SPIR-V](https://registry.khronos.org/SPIR-V/specs/unified1/SPIRV.html)
profile for Vulkan, such as `vulkan-subgroup32` or `vulkan-subgroup64`, would
spread a rack across a
[subgroup](https://docs.vulkan.org/guide/latest/subgroups.html) of that size,
instead of putting a big `OpTypeVector` in one invocation. Each would fix its
own SPIR-V and Vulkan versions, memory model, number modes, operations and
collectives. A device that doesn't match would fail when you create the
pipeline. To check registers we'd need the code the driver generates, which
Vulkan's optional
[pipeline executable properties extension](https://docs.vulkan.org/refpages/latest/refpages/source/VK_KHR_pipeline_executable_properties.html)
might give us. Without it, Kambr won't say the kernel is verified. With it,
we'd write down the module, the pipeline state, the device, the driver and the
verifier that it was checked with.

Some GPUs are documented well enough for Kambr to do the instruction
selection, register allocation and scheduling itself.
[AMD publishes its architectures](https://gpuopen.com/amd-gpu-architecture-programming-documentation/),
for example.

[Kambr and other languages](COMPARISONS.md#gpu-execution-kambr-ispc-and-bend)
compares this with ISPC's gangs and Bend 2's fork and join.
