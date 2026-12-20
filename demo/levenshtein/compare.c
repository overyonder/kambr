#define _POSIX_C_SOURCE 200809L
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

// Link the benchmark's original C distance function.
int levenshtein_distance(const char *, const char *);
void distances(const uint8_t *, const int32_t *, int32_t,
               int32_t *, bool);

static uint64_t now(void) {
    struct timespec t;
    int rc = clock_gettime(CLOCK_MONOTONIC, &t);
    if (rc) abort();
    return t.tv_sec * 1000000000ULL + t.tv_nsec;
}

int main(int argc, char **argv) {
    assert(argc >= 5);
    bool ordered = !strcmp(argv[1], "legacy");
    bool c = !strcmp(argv[2], "c");
    int n = argc - 3;
    char **words = argv + 3;
    int pairs = n * (n-1) / (ordered ? 1 : 2);
    int32_t *off = calloc(n+1, sizeof *off);
    assert(off && n == (ordered ? 88 : 72));
    for (int i = 0; i < n; ++i)
        off[i+1] = off[i] + (int)strlen(words[i]);
    uint8_t *data = malloc(off[n]);
    assert(data);
    for (int i = 0; i < n; ++i)
        memcpy(data + off[i], words[i], strlen(words[i]));
    for (int trial = 0; trial < 4; ++trial) {
        uint64_t start = now();
        int32_t *out = malloc(pairs * sizeof *out);
        if (!out) abort();
        if (c) {
            int k = 0;
            for (int i = 0; i < n; ++i) {
                int begin = ordered ? 0 : i+1;
                for (int j = begin; j < n; ++j) {
                    if (i != j)
                        out[k++] = levenshtein_distance(
                            words[i], words[j]);
                }
            }
        } else {
            distances(data, off, n, out, ordered);
        }
        uint64_t elapsed = now() - start;
        int sum = 0;
        for (int i = 0; i < pairs; ++i)
            sum += out[i];
        assert(sum == (ordered ? 2908328 : 554324));
        printf("trial %d %llu %d\n", trial,
               (unsigned long long)elapsed, sum);
        for (int i = 0; i < pairs; ++i)
            printf("%d\n", out[i]);
        free(out);
    }
    free(data);
    free(off);
    return 0;
}
