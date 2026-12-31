// FP32 full-context Zipformer. Each stack stays resident for one command buffer.
static const char *stackSource = "#include <metal_stdlib>\n" SOURCE(
using namespace metal;
kernel void zap_rms(device const float *x,device float *y,device const float *meta,
                    constant uint4 &a,uint i [[thread_position_in_grid]]) {
    uint d=a.x,r=(i/32)*d,l=i%32;
    float ss=0;
    for(uint c=l;c<d;c+=32) ss+=x[r+c]*x[r+c];
    float scale=meta[4]*rsqrt(simd_sum(ss)/d+meta[5]);
    for(uint c=l;c<d;c+=32) y[r+c]=x[r+c]*scale;
}
kernel void zap_scores(device const float *q,device const float *p,device float *s,
                       constant uint4 &a,uint i [[thread_position_in_grid]]) {
    uint t=a.x,j=i%t,r=(i/t)%t,h=i/(t*t);
    float v=0;
    for(uint l=0;l<48;l++) v+=q[r*400+h*48+l]*q[j*400+192+h*48+l];
    v*=rsqrt(48.0f);
    for(uint l=0;l<4;l++) v+=q[r*400+384+h*4+l]*p[(t-1-r+j)*16+h*4+l];
    s[i]=v;
}
kernel void zap_mix(device const float *z,device float *v,device float *wm,device const float *w,
                    constant uint4 &a,uint c [[thread_position_in_grid]]) {
    float sum=0;
    for(uint r=0;r<a.x;r++){
        uint i=r*768+c;
        float f=z[i]/(1+exp(-z[i+256]));
        v[r*256+c]=f;
        sum+=f;
        wm[r*256+c]=sum/(r+1)*w[c];
    }
}
kernel void zap_out(device float *o,device const float *wm,device const float *z,
                    constant uint4 &a,uint i [[thread_position_in_grid]]) {
    o[i]=(o[i]+wm[i])/(1+exp(-z[(i/256)*768+512+i%256]));
}
kernel void zap_scale(device const float *x,device float *y,constant uint4 &a,uint i [[thread_position_in_grid]]) {
    y[i]=3*x[i];
}
kernel void zap_conv(device const float *z,device const float *w,device float *y,
                     constant uint4 &a,uint c [[thread_position_in_grid]]) {
    uint t=a.x,d=a.y,k=a.z;
    float sum=0;
    for(uint r=0;r<t;r++){
        uint i=2*r*d+c;
        sum+=z[i];
        float f=0;
        for(uint j=uint(max(0,int(k)-1-int(r)));j<k;j++)
            f+=z[(r+j+1-k)*2*d+c]*w[j*d+c];
        f=(f+sum/(r+1)*w[k*d+c])/(1+exp(-z[i+d]));
        y[r*d+c]=f/(1+exp(-f));
    }
}
kernel void zap_residual(device float *x,device const float *orig,device float *energy,
                         constant uint4 &a,uint i [[thread_position_in_grid]]) {
    uint d=a.x,r=i/32,l=i%32;
    float ss=0;
    for(uint c=l;c<d;c+=32){
        uint j=r*d+c;
        float f=orig[j]+0.25f*(x[j]-orig[j]);
        ss+=f*f;
        x[j]=f;
    }
    float total=simd_sum(ss);
    if(!l) energy[r]=total/d;
}
kernel void zap_finish(device float *x,device const float *energy,device const float *meta,
                       device float *skip,constant uint4 &a,uint i [[thread_position_in_grid]]) {
    uint d=a.x,r=i/32,l=i%32;
    float sum=meta[9];
    for(uint j=0;j<=r;j++) sum+=energy[j];
    float scale=meta[6]*sqrt((meta[8]+r+1)/max(sum,1e-12f))+meta[7];
    for(uint c=l;c<d;c+=32){
        uint j=r*d+c;
        x[j]=clamp(x[j]*scale,-5.0f,5.0f);
        skip[j]+=meta[3]*x[j];
    }
}
kernel void post(device float *x,device const float *b,device const float *skip,
                 constant uint4 &a,uint i [[thread_position_in_grid]]) {
    float v=x[i]+b[i%a.x];
    if(a.y==3) v=v/(1+exp(-v));
    else if(a.y==1) {
        float z=v-4.0f;
        v=max(z,0.0f)+log(1.0f+exp(-abs(z)))-0.08f*v-0.035f;
    } else if(a.y==2) v+=skip[i];
    x[i]=v;
}
kernel void scores(device const float *y,device const float *p,device float *s,
                   constant uint4 &a,uint i [[thread_position_in_grid]]) {
    uint t=a.x,h=a.y,j=i%t,r=(i/t)%t,b=i/(t*t),w=h*68;
    uint q=r*w+b*32,k=j*w+h*32+b*32;
    float v=0;
    for(uint l=0;l<32;l++) v+=y[q+l]*y[k+l];
    for(uint l=0;l<4;l++) v+=y[r*w+h*64+b*4+l]*p[((t-1-r+j)*h+b)*4+l];
    s[i]=v;
}
kernel void normalize_rows(device float *s, constant uint4 &a,uint i [[thread_position_in_grid]]) {
    uint t=a.x,lane=i%32,base=(i/32)*t;
    float v=-INFINITY;
    for(uint j=lane;j<t;j+=32) v=max(v,s[base+j]);
    float top=simd_max(v),sum=0;
    for(uint j=lane;j<t;j+=32) { float e=exp(s[base+j]-top); s[base+j]=e; sum+=e; }
    sum=simd_sum(sum);
    for(uint j=lane;j<t;j+=32) s[base+j]/=sum;
}
kernel void values(device const float *s,device const float *v,device float *o,
                   constant uint4 &a,uint i [[thread_position_in_grid]]) {
    uint t=a.x,d=a.y,r=i/d,c=i%d,base=((c/(d/a.z))*t+r)*t;
    float sum=0;
    for(uint j=0;j<t;j++) sum+=s[base+j]*v[j*d+c];
    o[i]=sum;
}
kernel void modulate(device float *o,device const float *z,constant uint4 &a,uint i [[thread_position_in_grid]]) {
    o[i]*=z[(3*(i/a.x)+2)*a.x+i%a.x];
}
kernel void gate(device const float *z,device float *v,constant uint4 &a,uint i [[thread_position_in_grid]]) {
    uint d=a.x,k=(i/d)*a.y*d+i%d;
    v[i]=a.y==3?z[k+d]*tanh(z[k]):z[k]/(1+exp(-z[k+d]));
}
kernel void conv(device const float *g,device const float *w,device float *y,
                 constant uint4 &a,uint i [[thread_position_in_grid]]) {
    int t=a.x,d=a.y,k=a.z,r=i/d,c=i%d,lp=k/2,b=(lp+1)*d;
    float v=w[b+c],z=w[b+d+k*d+c];
    for(int u=max(0,lp-r);u<min(k,t+lp-r);u++) {
        float f=g[(r+u-lp)*d+c];
        if(u<=lp) v+=f*w[u*d+c];
        z+=f*w[b+d+u*d+c];
    }
    int start=b+2*d+k*d;
    float scale=1;
    if(r<k) scale+=w[start+r*d+c];
    if(r+k>=t) scale+=w[start+(2*k-t+r)*d+c];
    v+=z*scale;
    float u=v-1;
    y[i]=max(u,0.0f)+log(1.0f+exp(-abs(u)))-0.08f*v-0.3132617f;
}
kernel void bypass(device float *x,device const float *orig,device const float *w,
                   constant uint4 &a,uint i [[thread_position_in_grid]]) {
    uint d=a.x,base=(i/32)*d,lane=i%32;
    float scale=1;
    if(a.y) {
        float sum=0;
        for(uint c=lane;c<d;c+=32) {float v=x[base+c]-w[c];sum+=v*v;}
        float rms=sqrt(simd_sum(sum)/d);
        scale=w[2*d]/(rms>1e-12f?rms:1.0f);
    }
    for(uint c=lane;c<d;c+=32){
        float v=orig[base+c];
        x[base+c]=v+(x[base+c]*scale-v)*w[a.y*d+c];
    }
}
);

static atomic_uint stacksDone;
static NSDictionary *pipes;
static NSCache<NSValue *,Buffer> *matrices;

// Address is only a lookup hint. Verify content if the allocator reused it.
static Buffer weights(const float *p,size_t n) {
    NSValue *key=[NSValue valueWithPointer:p];
    Buffer b=[matrices objectForKey:key];
    if (b && b.length==n*sizeof(float) && !memcmp(b.contents,p,b.length)) return b;
    b=input(p,n);
    if (b) [matrices setObject:b forKey:key cost:b.length];
    return b;
}
static void setupStack(void) {
    NSError *error=nil;
    id<MTLLibrary> lib=[device newLibraryWithSource:@(stackSource) options:nil error:&error];
    if(!lib){ NSLog(@"%@",error);return; }
    NSMutableDictionary *dict=[NSMutableDictionary dictionary];
    for(NSString *name in @[@"zap_rms",@"zap_scores",@"zap_mix",@"zap_out",@"zap_scale",@"zap_conv",@"zap_residual",@"zap_finish",@"post",@"scores",@"normalize_rows",@"values",@"modulate",@"gate",@"conv",@"bypass"]){
        id<MTLComputePipelineState> kernel=[device newComputePipelineStateWithFunction:
            [lib newFunctionWithName:name] error:&error];
        if(!kernel || kernel.threadExecutionWidth!=32){ NSLog(@"%@",error);return; }
        dict[name]=kernel;
    }
    @synchronized([NSCache class]) {
        matrices=[NSCache new];
        matrices.totalCostLimit=192*1024*1024;
    }
    pipes=dict;
}

typedef struct { unsigned x,y,z,w; } Params;
static void dispatchKernel(Commands cmd, NSString *name, int n, NSArray *args, Params info) {
    run(cmd,pipes[name],n,args,&info,sizeof(info),args.count);
}

// Consume the same sequence of weights as pack_stack. Do not retain caller pointers.
static Buffer project(Commands cmd,const float **cursor,Buffer x,int m,int k,int n,int mode,Buffer residual) {
    Buffer out=scratch(m*n);
    MPSMatrixMultiplication *mul=[[MPSMatrixMultiplication alloc] initWithDevice:device
        transposeLeft:NO transposeRight:YES resultRows:m resultColumns:n interiorColumns:k alpha:1 beta:0];
    [mul encodeToCommandBuffer:cmd leftMatrix:matrix(x,m,k)
         rightMatrix:matrix(weights(*cursor,n*k),n,k) resultMatrix:matrix(out,m,n)];
    *cursor+=n*k;
    if(mode>=0) {
        dispatchKernel(cmd,@"post",m*n,@[out,input(*cursor,n),residual?:x],(Params){n,mode});
        *cursor+=n;
    }
    return out;
}
static Buffer feed(Commands cmd,const float **p,Buffer x,int t,int d,int n) {
    Buffer h=project(cmd,p,x,t,d,n,1,nil);
    return project(cmd,p,h,t,n,d,2,x);
}
static Buffer attend(Commands cmd,const float **p,Buffer x,Buffer s,int t,int d,int n,int heads,BOOL nonlinear) {
    Buffer z=project(cmd,p,x,t,d,nonlinear?3*n:n,0,nil), v=z;
    if(nonlinear){
        v=scratch(t*n);
        dispatchKernel(cmd,@"gate",t*n,@[z,v],(Params){n,3});
    }
    Buffer o=scratch(t*n);
    if(nonlinear) {
        MPSMatrixMultiplication *mul=[[MPSMatrixMultiplication alloc] initWithDevice:device
            transposeLeft:NO transposeRight:NO resultRows:t resultColumns:n interiorColumns:t alpha:1 beta:0];
        [mul encodeToCommandBuffer:cmd leftMatrix:matrix(s,t,t)
             rightMatrix:matrix(v,t,n) resultMatrix:matrix(o,t,n)];
        dispatchKernel(cmd,@"modulate",t*n,@[o,z],(Params){n});
    } else {
        dispatchKernel(cmd,@"values",t*n,@[s,v,o],(Params){t,n,heads});
    }
    return project(cmd,p,o,t,n,d,2,x);
}
static Buffer convolution(Commands cmd,const float **p,Buffer x,int t,int d,int k) {
    Buffer z=project(cmd,p,x,t,d,2*d,0,nil),g=scratch(t*d),y=scratch(t*d);
    dispatchKernel(cmd,@"gate",t*d,@[z,g],(Params){d,2});
    int count=(k/2+3+3*k)*d;
    dispatchKernel(cmd,@"conv",t*d,@[g,input(*p,count),y],(Params){t,d,k});
    *p+=count;
    return project(cmd,p,y,t,d,d,2,x);
}

static int encodeStack(const float *p,size_t count,const float *pe,int pos,int t,int dim,float *data) {
    const float *end=p+count;
    Commands cmd=[queue commandBuffer];
    Buffer x=input(data,t*dim),position=input(pe,(2*t-1)*pos);
    while(p<end) {
        if(end-p<8) return 0;
        int d=p[0],h=p[1],k=p[2],f1=p[3],f2=p[4],f3=p[5],s1=p[6],s2=p[7],n=3*d/4;
        p+=8;
        if(d!=dim || s1%h || s2%h || s1%4 || s2%4 || f1%4 || f2%4 || f3%4) return 0;
        size_t len=(d+1)*68*h+pos*4*h+(2*d+1)*(f1+f2+f3+s1+s2)
            +5*d+(4*d+3)*n+d+2*((3*d+3)*d+(k/2+3+3*k)*d)+3*d+1;
        if(len>end-p) return 0;
        Buffer orig=x;
        Buffer q=project(cmd,&p,x,t,d,68*h,0,nil);
        Buffer rel=project(cmd,&p,position,2*t-1,pos,4*h,-1,nil);
        Buffer scores=scratch(h*t*t);
        dispatchKernel(cmd,@"scores",h*t*t,@[q,rel,scores],(Params){t,h});
        dispatchKernel(cmd,@"normalize_rows",h*t*32,@[scores],(Params){t});
        x=feed(cmd,&p,x,t,d,f1);
        x=attend(cmd,&p,x,scores,t,d,n,1,YES);
        x=attend(cmd,&p,x,scores,t,d,s1,h,NO);
        x=convolution(cmd,&p,x,t,d,k);
        x=feed(cmd,&p,x,t,d,f2);
        dispatchKernel(cmd,@"bypass",t*32,@[x,orig,input(p,d)],(Params){d,0});
        p+=d;
        x=attend(cmd,&p,x,scores,t,d,s2,h,NO);
        x=convolution(cmd,&p,x,t,d,k);
        x=feed(cmd,&p,x,t,d,f3);
        dispatchKernel(cmd,@"bypass",t*32,@[x,orig,input(p,2*d+1)],(Params){d,1});
        p+=2*d+1;
    }
    Buffer result=[device newBufferWithLength:t*dim*4 options:MTLResourceStorageModeShared];
    id<MTLBlitCommandEncoder> blit=[cmd blitCommandEncoder];
    [blit copyFromBuffer:x sourceOffset:0 toBuffer:result destinationOffset:0 size:t*dim*4];
    [blit endEncoding];
    [cmd commit];
    [cmd waitUntilCompleted];
    if(cmd.status!=MTLCommandBufferStatusCompleted){ NSLog(@"%@",cmd.error);return 0; }
    memcpy(data,result.contents,t*dim*4);
    atomic_fetch_add(&stacksDone,1);
    return 1;
}
static dispatch_once_t stackOnce;
int rc_stack(const float *weights,uint64_t count,const float *pe,uint64_t pos,uint64_t t,uint64_t dim,float *data) {
    dispatch_once(&metalOnce,^{ @autoreleasepool { setup(); } });
    if(!queue || pos%4) return 0;
    dispatch_once(&stackOnce,^{ @autoreleasepool { setupStack(); } });
    if(!pipes) return 0;
    dispatch_semaphore_wait(slots,DISPATCH_TIME_FOREVER);
    int ok=0;
    @autoreleasepool { ok=encodeStack(weights,count,pe,pos,t,dim,data); }
    dispatch_semaphore_signal(slots);
    return ok;
}
__attribute__((destructor)) static void reportStacks(void) {
    if(getenv("RECOR_METAL_STATS")) fprintf(stderr,"Metal completed %u stacks\n",atomic_load(&stacksDone));
}

static Buffer zapFeed(Commands cmd,const float **p,Buffer x,int t,int d,int n) {
    Buffer h=project(cmd,p,x,t,d,n,3,nil);
    return project(cmd,p,h,t,n,d,2,x);
}
static int encodeZap(const float *p,size_t count,const float *basis,int t,int d,
                     const float *src,float *bypass) {
    const float *end=p+count;
    Commands cmd=[queue commandBuffer];
    Buffer x=input(src,t*d),skip=input(bypass,t*d),pos=input(basis,(2*t-1)*128);
    while(p<end) {
        if(end-p<10) return 0;
        Buffer meta=input(p,10),orig=x;
        int k=p[0],f=p[1],g=p[2];
        p+=10;
        size_t len=(2*d+1)*f+d+(d+1)*400+16*128+(d+1)*768+256+257*d;
        if(k) len+=(3*d+3)*d+(k+1)*d+(2*d+1)*g+d;
        if(len>end-p || (!!k != !!g)) return 0;
        x=zapFeed(cmd,&p,x,t,d,f);
        Buffer norm=scratch(t*d);
        dispatchKernel(cmd,@"zap_rms",t*32,@[orig,norm,meta],(Params){d});
        Buffer q=project(cmd,&p,norm,t,d,400,0,nil);
        Buffer rel=project(cmd,&p,pos,2*t-1,128,16,-1,nil);
        Buffer z=project(cmd,&p,x,t,d,768,0,nil);
        Buffer scores=scratch(4*t*t),v=scratch(t*256),wm=scratch(t*256),o=scratch(t*256);
        dispatchKernel(cmd,@"zap_scores",4*t*t,@[q,rel,scores],(Params){t});
        dispatchKernel(cmd,@"normalize_rows",4*t*32,@[scores],(Params){t});
        dispatchKernel(cmd,@"zap_mix",256,@[z,v,wm,input(p,256)],(Params){t});
        p+=256;
        dispatchKernel(cmd,@"values",t*256,@[scores,v,o],(Params){t,256,4});
        dispatchKernel(cmd,@"zap_out",t*256,@[o,wm,z],(Params){t});
        x=project(cmd,&p,o,t,256,d,2,x);
        if(k) {
            Buffer scaled=scratch(t*d),y=scratch(t*d);
            dispatchKernel(cmd,@"zap_scale",t*d,@[x,scaled],(Params){d});
            Buffer xy=project(cmd,&p,scaled,t,d,2*d,0,nil);
            dispatchKernel(cmd,@"zap_conv",d,@[xy,input(p,(k+1)*d),y],(Params){t,d,k});
            p+=(k+1)*d;
            x=project(cmd,&p,y,t,d,d,2,x);
            x=zapFeed(cmd,&p,x,t,d,g);
        }
        Buffer energy=scratch(t);
        dispatchKernel(cmd,@"zap_residual",t*32,@[x,orig,energy],(Params){d});
        dispatchKernel(cmd,@"zap_finish",t*32,@[x,energy,meta,skip],(Params){d});
    }
    [cmd commit];
    [cmd waitUntilCompleted];
    if(cmd.status!=MTLCommandBufferStatusCompleted){ NSLog(@"%@",cmd.error);return 0; }
    memcpy(bypass,skip.contents,t*d*4);
    atomic_fetch_add(&stacksDone,1);
    return 1;
}
int rc_zap(const float *p,uint64_t count,const float *basis,uint64_t t,uint64_t d,
           const float *src,float *bypass) {
    dispatch_once(&metalOnce,^{ @autoreleasepool { setup(); } });
    if(!queue || !t || t>1200 || d>512 || d%4) return 0;
    dispatch_once(&stackOnce,^{ @autoreleasepool { setupStack(); } });
    if(!pipes) return 0;
    dispatch_semaphore_wait(slots,DISPATCH_TIME_FOREVER);
    int ok=0;
    @autoreleasepool { ok=encodeZap(p,count,basis,t,d,src,bypass); }
    dispatch_semaphore_signal(slots);
    return ok;
}
void rc_release_cache(void) {
    @synchronized([NSCache class]) { [matrices removeAllObjects]; }
}
