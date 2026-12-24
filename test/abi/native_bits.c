#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

void pairs(const uint32_t *, int, uint32_t, uint32_t *, int);
void second(const uint32_t *, int, uint32_t, uint32_t *, int);
#ifdef NARROW
void words(const uint16_t *, int, uint32_t, uint32_t, uint32_t *, int);
void half(const uint16_t *, int, uint32_t, uint32_t, uint32_t *, int);
void bytes(const uint8_t *, int, uint32_t, uint32_t, uint32_t *, int);
void entries(const uint8_t *, int, const uint8_t *, int, uint32_t *, int);

/* A lane looks up in its own 16 entries, and finds 0 from 128 on. */
static uint32_t entry_bits(const uint8_t *values, const uint8_t *table) {
    uint32_t bits = 0;
    for (int j = 0; j < LANES*4; ++j) {
        uint8_t x = values[j];
        uint8_t found = x > 127 ? 0 : table[j/16*16 + x%16];
        uint8_t up = (uint8_t)((x >> 3) << 2);
        bits |= (uint32_t)((uint8_t)(found ^ up) == (uint8_t)(found - up)) << j;
    }
    return bits;
}
#endif

enum { count = 256, groups = count / 32 + 2 };

/* The first COUNT lanes at VALUES as bits, from bit SHIFT. */
#define BITS(values, field, wanted, lanes, shift) ({ \
    uint32_t bits = 0; \
    for (int j = 0; j < (lanes); ++j) \
        bits |= (uint32_t)(((values)[j] & (field)) == (wanted)) << (j + (shift)); \
    bits; })
#define EACH(from, delta, expression) do { \
    memset(want, 0xa5, sizeof want); \
    for (int i = (from); i < n; i += 32) want[i/32 + (delta)] = (expression); \
    memset(got, 0xa5, sizeof got); } while (0)
#define SAME() assert(!memcmp(got, want, sizeof want))

int main(void) {
    uint32_t wide[count], want[groups], got[groups];
    srand(11);
    for (int round = 0; round < 400; ++round) {
        int n = 32 * (rand() % (count/32 + 1));
        uint32_t wanted = (uint32_t)rand() * 3;
        for (int i = 0; i < count; ++i)
            wide[i] = rand() % 2 ? wanted : wanted ^ (1u << rand() % 32);
        EACH(0, 0, BITS(wide+i, ~0u, wanted, LANES, 0)
            | BITS(wide+i+16, ~0u, wanted, LANES, LANES));
        pairs(wide, n, wanted, got, n/32);
        SAME();
        EACH(32, 1, BITS(wide+i, ~0u, wanted, LANES, 0));
        second(wide, n, wanted, got, groups);
        SAME();
#ifdef NARROW
        uint16_t values[count];
        uint8_t small[count];
        uint32_t field = rand() & 0xffff, value = rand() & field;
        for (int i = 0; i < count; ++i)
            small[i] = values[i] = rand() % 2 ? value | (rand() & ~field) : (uint32_t)rand();
        /* A uniform's upper register bits don't count. */
        uint32_t dirt = (uint32_t)rand() << 16;
        EACH(0, 0, BITS(values+i, field, value, LANES*2, 0)
            | (LANES == 4 ? BITS(values+i+16, field, value, 8, 8)
                          : BITS(values+i+16, field, value, 16, 16)));
        words(values, n, field | dirt, value | ~dirt << 16, got, n/32);
        SAME();
        EACH(0, 0, BITS(values+i, field, value, LANES*2, 0));
        half(values, n, field | dirt, value | dirt, got, n/32);
        SAME();
        EACH(0, 0, BITS(small+i, field & 255, value & 255, LANES*4, 0));
        bytes(small, n, field, value, got, n/32);
        SAME();
        uint8_t table[32];
        for (int i = 0; i < 32; ++i)
            table[i] = (uint8_t)rand();
        EACH(0, 0, entry_bits(small+i, table));
        entries(small, n, table, 32, got, n/32);
        SAME();
#endif
    }
    puts("masks of bits agree with the scalar model");
    return 0;
}
