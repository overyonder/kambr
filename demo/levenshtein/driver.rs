use levenshtein::levenshtein_distance;
use std::{slice, str};

/// The C driver supplies ASCII words concatenated in data,
/// n + 1 offsets and space for all of the output distances.
#[no_mangle]
pub unsafe extern "C" fn distances(
    data: *const u8,
    indices: *const i32,
    n: i32,
    result: *mut i32,
    ordered: bool,
) {
    let off = slice::from_raw_parts(indices, n as usize + 1);
    let bytes = slice::from_raw_parts(data, off[n as usize] as usize);
    let words = str::from_utf8(bytes).expect("expected UTF-8");
    let at = |i: usize| &words[off[i] as usize..off[i + 1] as usize];
    let mut k = 0;
    for i in 0..n as usize {
        let first = if ordered { 0 } else { i + 1 };
        let a = at(i);
        for j in first..n as usize {
            if i == j {
                continue;
            }
            let d = levenshtein_distance::<u32>(&a, &at(j));
            *result.add(k) = d as i32;
            k += 1;
        }
    }
}
