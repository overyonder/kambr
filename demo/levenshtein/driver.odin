package main

import "base:runtime"

@(export)
distances :: proc "c" (
	data: [^]u8, off: [^]i32, n: i32,
	target: [^]i32, ordered: bool,
) {
	context = runtime.default_context()
	k := 0
	for i in 0..<n {
		a := string(data[off[i]:off[i+1]])
		for j in (ordered ? 0 : i+1)..<n {
			if i == j do continue
			b := string(data[off[j]:off[j+1]])
			target[k] = i32(levenshtein_distance(a,b))
			free_all(context.temp_allocator)
			k += 1
		}
	}
}
