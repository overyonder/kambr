# GPU profiles

There is currently no GPU compiler, runtime or device artifact verifier for Kambr - we are focusing on the CPU side and C interoperation. This design looks at warps scheduling on hardware and algorithm lane mapping, register temporary storage (if the profiling justifies it) and explicit decisions on memory and synchronisation costs determined by Kambr. The first back-end is for NVIDIA PTX with ahead of time cubin verification.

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

A CPU rack takes one vector register, but a GPU rack will span a specified warp, wave, or subgroup, where each invocation stores the value for one lane (as in NVIDIA's [SIMT model](https://docs.nvidia.com/cuda/cuda-programming-guide/03-advanced/advanced-kernel-programming.html#simt-execution-model)). If you have an implied loop of each element of the rack being handled in each invocation, that breaks the rules for this profile.

| Property | Physical CPU profile | Proposed NVIDIA profile |
| --- | --- | --- |
| Rack | one vector register | one 32-thread warp |
| Lane | a register component | a value held by one thread |
| Uniform | one scalar broadcast into the rack | one value shared by the warp |
| Tine | a vector mask | a predicate for each thread |
| Lane exchange | vector shuffle or reduction | explicit warp collective |
| Physical registers | allocated by Kambr | allocated by NVIDIA, then checked in the cubin |
| Scheduling | Kambr's instruction sequence, executed by the CPU | NVIDIA's instruction schedule and hardware warp scheduling |

While partial masks are legitimate programs, it is not possible for Kambr to force a random input to have all lanes active, but it can recognize uniform versus lane-dependent control and prevent compiler-introduced serialization.

## Matrix products, formats and fused regions

The GPU has two kinds of arithmetic units: CUDA cores, which do normal arithmetic on one value per lane, and tensor cores, which multiply whole tiles of two matrices at once, much faster, but can do nothing else. The arithmetic of an inference workload is mostly matrix multiplication, so where you put your matrix products is what determines your speed. Kambr's vectorisation rule for CPUs is carried over to these units by three tests on the compiled kernel in the GPU profiles.

The tensor cores run a matrix product. If the profile can't lower a matrix product to tensor-core instructions, compilation will fail, and `slow { ... }` blocks are the explicit place to run a matrix product on the CUDA cores, e.g. too-small-to-tile convolutions.

The declared number format is run as such. Tensor-core instructions each operate on different formats, from 4-bit NVFP4 to TF32, and an engine may silently promote a format it doesn't have a kernel for (e.g. run an FP8 product as BF16), or degrade from a fused attention kernel to a slower one. Kambr disallows any format without an instruction in the profile. It issues a warning for any format where a narrower format at the same speed could still exactly represent all values (e.g. BF16 weights declared as TF32).

A fused region is a single kernel. All values between operations are kept in registers and shared memory. Norms, activations, and softmax are bound more by memory bandwidth than arithmetic, so doing the unnecessary work of writing out each value to device memory, and reading it back (the eager framework way of one kernel per operation), is more expensive than the arithmetic operations themselves. The verifier checks the cubin for spills and in-region device memory accesses, and will disallow the kernel if either exists.

## First profile: NVIDIA PTX

`nvidia-ptx-sm120a` is the name of the proposed profile to fix [PTX ISA 8.7](https://docs.nvidia.com/cuda/archive/12.8.1/parallel-thread-execution/index.html), `sm_120a`, 64-bit addressing and a 32-lane rack for now. PTX 8.7 only supports block-scaled and 4- and 6-bit versions of `mma` for the architecture-specific target `sm_120a`, so that's what we use it for. We use [CUDA 12.8.1](https://docs.nvidia.com/cuda/archive/12.8.1/cuda-toolkit-release-notes/index.html#cuda-toolkit-major-component-versions) (binaries pinned by hash). Other architectures and operations need a checked profile extension. The compiler will be able to report the source location of unsupported constructs, which profile, and which failed obligation.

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

All launched warps contain 32 invocations. Pad invocations exist until the necessary collective has been performed (providing neutral operands to the inactive data lanes). Pad invocations never access out-of-bounds records. All participants have identical collectives with identical membership masks. We do not implicitly lockstep threads to get execution. The checker will reject reads from non-existent shuffle sources, and any collective if it cannot determine which lanes participate.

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

Since the final instruction selection, physical register allocation and scheduling are left up to NVIDIA for this virtual profile, Kambr verifies the final product. It examines all reachable instructions and control-flow paths, using NVIDIA's [binary utilities](https://docs.nvidia.com/cuda/cuda-binary-utilities/), and cross-references the data and register flows with the lane, mask, memory and collective rules in the profile. It checks `STACK` and `LOCAL` counts, and rejects unknown instructions, opaque helper paths and unexplained loops. If it can't tell what's going on, it rejects the artifact. Pure regions (when specified) forbid spills, reloads, calls and hidden serial lane loops, and there are separate rules for explicit traversal and address work.

## Artifact identity and runtime boundary

Verifier will tie together cubin/kernel hashes/source/profile/compiler version/PTX hash/toolchain binaries/flags/target SM/verifier version/launch ABI/parameter ABI. Runtime evidence will also contain the driver and device. Anything that changes the runtime or driver will require new compatibility checks, and new runtime evidence. The runtime won't be able to fall back to PTX JIT or recompiling with different flags, it'll just load the verified bytes.

There will be a separate C ABI on the host for loading a verified artifact, and for launching a kernel with an explicit CUDA context, stream, and versioned parameter struct. Column arguments will be device addresses with count and alignment constraints. The caller will have ownership of allocations, lifetime, stream ordering and sync, and will see errors from launching. CUDA will provide the execution interface. Kambr source will compile straight to PTX.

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

More registers per thread can mean fewer resident warps, as NVIDIA's [register and occupancy discussion](https://docs.nvidia.com/cuda/cuda-programming-guide/02-basics/writing-cuda-kernels.html#registers) explains. A very strict no-spill profile will still reject a forbidden spill if a different policy would be faster; and a very relaxed resource policy will get its own profile.

## Verification tests

The lane mapping, mask priority, tails, collectives and FP edge cases (including empty data, partial warps, missing participants, unavailable shuffle sources) will be verified by independent numerical/CPU-based reference tests. Negative fixtures will be used to pass all illegal patterns to the verifier (such as bad address patterns and bogus divergent control) and reject them, even if the resource summary appears to be good. Bytes, architecture, flags and launch metadata will be varied in order to prevent verification from accidentally carrying over to a different kernel.

## Later portable and physical profiles

A later [SPIR-V](https://registry.khronos.org/SPIR-V/specs/unified1/SPIRV.html)/Vulkan profile, such as `vulkan-subgroup32` or `vulkan-subgroup64`, would not have a large `OpTypeVector` within a single invocation, but would have a rack spanning the required [subgroup](https://docs.vulkan.org/guide/latest/subgroups.html) width. They would have their own versions of SPIR-V, Vulkan, memory model, number modes, operations and collective participation. Creating a pipeline would reject incompatible devices. The executable built by the driver is needed to check physical resource availability. Vulkan has an optional [pipeline executable properties extension](https://docs.vulkan.org/refpages/latest/refpages/source/VK_KHR_pipeline_executable_properties.html) that can expose this. Kambr will not certify if there is insufficient final-code evidence, and associates this with the module, pipeline state, device, driver and verifier.

A physical profile for an ISA that is documented well enough (such as an entry in [AMD's architecture documentation](https://gpuopen.com/amd-gpu-architecture-programming-documentation/)) would allow Kambr to own selection, allocation, scheduling, as well as verification.

[Kambr and other languages](COMPARISONS.md#gpu-execution-kambr-ispc-and-bend) compares this to ISPC's gangs and Bend 2's fork–join tasks.
