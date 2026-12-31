// The Linux package always uses the Blood CPU fallback.
#include <stdint.h>
int rc_stack(const float *w,uint64_t count,const float *pe,uint64_t pos,uint64_t t,uint64_t dim,float *x) { return 0; }
int rc_zap(const float *w,uint64_t count,const float *basis,uint64_t t,uint64_t dim,const float *src,float *bypass) { return 0; }
int rc_embed(uint64_t zap,uint64_t t,uint64_t h,const float *x,
             const float *w0,const float *b0,const float *w1,const float *b1,
             const float *w2,const float *b2,const float *dw,const float *db,
             const float *p1,const float *pb1,const float *p2,const float *pb2,float *out) { return 0; }
void rc_release_cache(void) {}
