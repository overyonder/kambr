Ordered(
    a: &Arena, words: []str, scalar: bool
): OutOfMemory![]int from a {
    n := words.Len()
    var results := try a.Slice[int](n * (n - 1))
    var scratch := try a.Sub()
    defer scratch.Free()
    var index := 0
    for i, first in words {
        for j, second in words {
            if i == j { continue }
            results[index] = if scalar {
                try Scalar(&scratch, first.AsBytes(),
                           second.AsBytes())
            } else {
                try Distance(&scratch, first, second)
            }
            scratch.Reset()
            index += 1
        }
    }
    return results[..]
}

export Main(sys: &System): OutOfMemory|WriteError!void {
    var arena := try Arena.New(sys.heap)
    defer arena.Free()
    ordered := sys.args[1] == "legacy"
    scalar := sys.args[2] == "scalar"
    words := sys.args[3..]
    for i in 0..4 {
        start := time.Now(sys.io)
        result := if ordered {
            try Ordered(&arena, words, scalar)
        } else {
            try AllPairs(&arena, words, scalar)
        }
        t := time.Now(sys.io).Since(start).Nanos()
        var sum := 0
        for d in result { sum += d }
        try sys.Print("trial {i} {t} {sum}\n", (i, t, sum))
        for d in result { try sys.Print("{d}\n", (d)) }
        arena.Reset()
    }
}
