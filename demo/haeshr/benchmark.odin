package main

import "core:crypto/legacy/md5"
import "core:crypto/legacy/sha1"
import "core:crypto/sha2"
import "core:fmt"
import "core:hash"
import "core:os"
import "core:slice"
import linux "core:sys/linux"

Digests :: struct {
	crc32:  [4]u8,
	md5:    [16]u8,
	sha1:   [20]u8,
	sha256: [32]u8,
}

#assert(size_of(Digests) == 72)

Hasher :: proc "c" (p: rawptr, n: i32, out: ^Digests)

foreign import kernels "kernels.a"
foreign kernels {
	source   :: proc "c" (p: rawptr, n: i32, out: ^Digests) ---
	balanced :: proc "c" (p: rawptr, n: i32, out: ^Digests) ---
}

// An optional copy of the Odin package adds a third column.
stock: Hasher

reference :: proc(bytes: []u8) -> (out: Digests) {
	out.crc32 = transmute([4]u8)u32be(hash.crc32(bytes))
	m: md5.Context
	md5.init(&m)
	md5.update(&m, bytes)
	md5.final(&m, out.md5[:])
	s: sha1.Context
	sha1.init(&s)
	sha1.update(&s, bytes)
	sha1.final(&s, out.sha1[:])
	t: sha2.Context_256
	sha2.init_256(&t)
	sha2.update(&t, bytes)
	sha2.final(&t, out.sha256[:])
	return
}

cpu_ns :: proc() -> i64 {
	ts, err := linux.clock_gettime(.THREAD_CPUTIME_ID)
	if err != .NONE do panic("clock_gettime")
	return i64(ts.time_sec)*1e9 + i64(ts.time_nsec)
}

check :: proc(bytes: []u8, variants: []Hasher) {
	expected := reference(bytes)
	for run, i in variants {
		out: Digests
		run(raw_data(bytes), i32(len(bytes)), &out)
		if out != expected {
			fmt.eprintln("variant", i, "length", len(bytes))
			fmt.eprintln("expected", expected, "got", out)
			os.exit(1)
		}
	}
}

// Time small files in batches. Each call gets its own input
// and output so the checks can stay outside the timed region.
measure :: proc(
	data: []u8, n, batch: int, $rounds: int, variants: []Hasher,
) {
	names := [?]string{"source", "balanced", "Odin"}
	expected := reference(data[:n])
	out := make([]Digests, batch)
	defer delete(out)
	times: [len(names)][rounds]i64
	for r in 0..=rounds {
		for _, slot in variants {
			i := (r + slot) % len(variants)
			begin := cpu_ns()
			for &item, j in out {
				variants[i](raw_data(data[j*n:]), i32(n), &item)
			}
			elapsed := cpu_ns() - begin
			for item in out {
				if item != expected do panic("wrong digest")
			}
			if r > 0 do times[i][r-1] = elapsed / i64(batch)
		}
	}
	fmt.printf("%d bytes, %d runs of %d, median thread CPU time per input\n", n, rounds, batch)
	for _, i in variants {
		slice.sort(times[i][:])
		ns := f64(times[i][rounds/2])
		if ns < 1e6 {
			fmt.printf("%-9s %.3f us\n", names[i], ns / 1e3)
		} else {
			fmt.printf("%-9s %.3f ms\n", names[i], ns / 1e6)
		}
	}
}

main :: proc() {
	limit :: 64*1024*1024
	all := [?]Hasher{source, balanced, stock}
	variants := all[:stock == nil ? 2 : 3]
	check_only := len(os.args) == 2 && os.args[1] == "--check"
	from_file := len(os.args) == 2 && os.args[1] == "--stdin"
	size := check_only ? 1024*1024 : limit + int(from_file)
	data := make([]u8, size)
	defer delete(data)
	if from_file {
		n := 0
		for {
			amount, err := linux.read(0, data[n:])
			if err != .NONE do panic("could not read file")
			if amount == 0 do break
			n += amount
			if n > limit do panic("benchmark inputs must fit in 64 MiB")
		}
		batch := min(512, limit / max(1, n))
		for j in 1..<batch {
			copy(data[j*n:][:n], data[:n])
		}
		measure(data, n, batch, 35, variants)
		return
	}
	for &b, i in data {
		b = u8((u32(i)*0x7d54d8c7)>>20)
	}
	for n in 0..<1024 {
		check(data[n%32:][:n], variants)
	}
	for boundary in ([?]int{32768, 65536, 98304}) {
		for delta in -1..=1 {
			check(data[3:][:boundary+delta], variants)
		}
	}
	if check_only {
		fmt.println("all catalogue checksums match Odin core")
		return
	}

	measure(data, len(data), 1, 21, variants)
}
