const std = @import("std");
const pair = @import("levenshtein.zig").levenshteinDistance(u32);

export fn distances(
    words: [*]const u8,
    off: [*]const u32,
    n: u32,
    out: [*]u32,
    ordered: bool,
) void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    var k: usize = 0;
    for (0..n) |i| {
        const a = words[off[i]..off[i + 1]];
        const first = if (ordered) 0 else i + 1;
        for (first..n) |j| {
            if (i == j) continue;
            const b = words[off[j]..off[j + 1]];
            out[k] = pair(arena.allocator(), &a, &b);
            k += 1;
            _ = arena.reset(.retain_capacity);
        }
    }
}
