#include <immintrin.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#define N 448512
#define W (N/64)
void match_words(const uint16_t *, int32_t, uint32_t, uint32_t, uint32_t *, int32_t);
void match_bytes(const uint8_t *, int32_t, uint32_t, uint32_t, uint32_t *, int32_t);
void keep(uint32_t *, int32_t, const uint32_t *, int32_t);
int32_t list(const uint64_t *, int32_t, uint32_t *, int32_t);
#define A __attribute__((aligned(64)))
static uint16_t words[N] A; static uint8_t bytes[N] A;
static uint64_t a[W+1] A, b[W+1] A, plane[W+1] A, want[W+1] A; static uint32_t out[N+1], other[N];
static double now(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec*1e6+t.tv_nsec/1e3;}
#define FAIL(...) do { printf(__VA_ARGS__); return 1; } while (0)
int main(int argc, char **argv){
  srand(7);
  // every size from none to 640 elements, and every place where a word could spill over
  for(int round=0;round<4000;round++){
    int n=64*(rand()%11); uint32_t mask=rand()&0xffff, value=rand()&mask;
    for(int i=0;i<n;i++){words[i]=rand()%3?(value|(rand()&~mask)):rand();bytes[i]=words[i];}
    memset(want,0,sizeof(uint64_t)*12); memset(a,0xa5,sizeof(uint64_t)*12);
    for(int i=0;i<n;i++) if((words[i]&mask)==value) want[i/64]|=1ull<<(i%64);
    match_words(words,n,mask|0xdead0000u,value|0xbeef0000u,(uint32_t*)a,n/32);
    if(memcmp(a,want,n/8)||a[n/64]!=0xa5a5a5a5a5a5a5a5ull) FAIL("words wrong at %d\n",n);
    memset(want,0,sizeof(uint64_t)*12); memset(b,0xa5,sizeof(uint64_t)*12);
    for(int i=0;i<n;i++) if((bytes[i]&mask&255)==(value&255)) want[i/64]|=1ull<<(i%64);
    match_bytes(bytes,n,mask,value,(uint32_t*)b,n/32);
    if(memcmp(b,want,n/8)||b[n/64]!=0xa5a5a5a5a5a5a5a5ull) FAIL("bytes wrong at %d\n",n);
    int w=n/32&~7; for(int i=0;i<12;i++) plane[i]=((uint64_t)rand()<<40)^((uint64_t)rand()<<20)^rand(), want[i]=i<w/2?a[i]&plane[i]:a[i];
    keep((uint32_t*)a,w,(uint32_t*)plane,w);
    if(memcmp(a,want,12*8)) FAIL("keep wrong at %d\n",w);
    int k=0; for(int i=0;i<n;i++) if(a[i/64]>>(i%64)&1) other[k++]=i;
    out[k]=0x5a5a5a5a; int got=list(a,n/64,out,N);
    if(got!=k||memcmp(out,other,4*k)||out[k]!=0x5a5a5a5a) FAIL("list wrong: %d for %d\n",got,k);
  }
  if(argc>1&&!strcmp(argv[1],"--check")){puts("the filters agree with plain loops");return 0;}
  for(int i=0;i<N;i++){words[i]=(rand()%100<4?5:rand()%5)|(rand()&0xfff0);bytes[i]=words[i];}
  memset(plane,0,sizeof plane); for(int i=0;i<N;i++) if(rand()%100<12) plane[i/64]|=1ull<<(i%64);
  double t[6]={1e9,1e9,1e9,1e9,1e9,1e9}; int n=0;
  #define TIME(k,x) do{double s=now();x;s=now()-s;if(s<t[k])t[k]=s;}while(0)
  for(int r=0;r<2000;r++){
    TIME(0,match_words(words,N,15,5,(uint32_t*)a,N/32));
    TIME(1,match_bytes(bytes,N,15,5,(uint32_t*)b,N/32));
    if(memcmp(a,b,sizeof a)) FAIL("the two columns disagree\n");
    TIME(2,keep((uint32_t*)a,N/32,(uint32_t*)plane,N/32));
    TIME(3,n=list(a,W,out,N));
    TIME(4,({__m256i m=_mm256_set1_epi16(15),v=_mm256_set1_epi16(5);for(int w=0;w<W;w++){uint64_t x=0;for(int j=0;j<2;j++){__m256i s=_mm256_cmpeq_epi16(_mm256_and_si256(_mm256_load_si256((void*)(words+w*64+j*32)),m),v),u=_mm256_cmpeq_epi16(_mm256_and_si256(_mm256_load_si256((void*)(words+w*64+j*32+16)),m),v);x|=(uint64_t)(uint32_t)_mm256_movemask_epi8(_mm256_permute4x64_epi64(_mm256_packs_epi16(s,u),0xd8))<<(j*32);}b[w]=x;}}));
    TIME(5,({for(int w=0;w<W;w+=4)_mm256_store_si256((void*)(b+w),_mm256_and_si256(_mm256_load_si256((void*)(b+w)),_mm256_load_si256((void*)(plane+w))));}));
  }
  printf("all right in 4000 rounds\nKambr: 2-byte column %.2f us, 1-byte column %.2f, AND %.2f, list of %d %.2f\nby hand: 2-byte column %.2f, AND %.2f\n",t[0],t[1],t[2],n,t[3],t[4],t[5]);
  return 0;
}
