#include <assert.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

typedef uint32_t word;
void evolve(const word *, int, word *, int, int);
void accumulate(const word *, int, word *, int, int);
void checked(const word *, int, word *, int);

enum { count = 160 };

static void step(word *p, int shift, int n) {
    const word *src = p + shift;
    word a[LANES], b[LANES], c[LANES], row[LANES];
    memcpy(a, p + 64, sizeof a);
    memcpy(b, p + 80, sizeof b);
    memcpy(c, p + 96, sizeof c);
    for (int i = 0; i < n; ++i) {
        for (int j = 0; j < LANES; ++j)
            row[j] = (src[i+j] + a[j]) ^ b[j];
        word v = p[48] + src[i];
        word r = (v << 7) | (v >> 25);
        p[48] = r;
        for (int j = 0; j < LANES; ++j) {
            p[i+j] = row[j] + r;
            word first = a[j];
            a[j] = b[j];
            b[j] = c[j];
            c[j] = first;
        }
    }
    memcpy(p + 64, a, sizeof a);
    memcpy(p + 80, b, sizeof b);
    memcpy(p + 96, c, sizeof c);
}

static void sum(word *p, int shift, int n) {
    const word *src = p + shift;
    word total[LANES];
    memcpy(total, p, sizeof total);
    for (int i = 0; i < n; ++i) {
        for (int j = 0; j < LANES; ++j)
            total[j] += src[i+j];
        p[32] += src[i];
    }
    memcpy(p, total, sizeof total);
}

static void check_trap(int size, word first) {
    pid_t pid = fork();
    assert(pid >= 0);
    if (!pid) {
        word input[LANES] = {1}, out[LANES + 1] = {first};
        checked(input, LANES, out, size);
        _exit(0);
    }
    int status;
    assert(waitpid(pid, &status, 0) == pid);
    assert(WIFSIGNALED(status) && WTERMSIG(status) == SIGILL);
}

int main(void) {
    word actual[count], expected[count];
    word seed = 27;
    for (int n = -1; n <= 64; ++n) {
        for (int shift = 0; shift <= 64; shift += 4) {
            for (int i = 0; i < count; ++i) {
                seed = 1664525u * seed + 1013904223u;
                actual[i] = expected[i] = seed;
            }
            step(expected, shift, n);
            evolve(actual + shift, count - shift,
                   actual, count, n);
            assert(!memcmp(expected, actual, sizeof actual));
            sum(expected, shift, n);
            accumulate(actual + shift, count - shift,
                       actual, count, n);
            assert(!memcmp(expected, actual, sizeof actual));
        }
    }
    if (LANES == 4) {
        check_trap(LANES + 1, UINT32_MAX);
        check_trap(LANES, 1);
    }
    printf("%d lanes agree with the scalar model\n", LANES);
}
