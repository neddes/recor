// FP32 Zipformer and Zapformer front end. One command buffer per audio piece.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#include <stdatomic.h>

typedef id<MTLBuffer> Buffer;
typedef id<MTLCommandBuffer> Commands;
static id<MTLDevice> device;
static id<MTLCommandQueue> queue;
static id<MTLComputePipelineState> first, gather, activate, depth;
static dispatch_semaphore_t slots;
static atomic_uint completed;

#define SOURCE(...) #__VA_ARGS__
static const char *shader = "#include <metal_stdlib>\n" SOURCE(
using namespace metal;
float swash(float v) {
    float z=4*v-1;
    return 0.25f*(max(z,0.0f)+log(1.0f+exp(-abs(z))))-0.08f*v-0.07831542f;
}
float swoosh(float v, bool left) {
    float z = v - (left ? 4.0f : 1.0f);
    return max(z,0.0f)+log(1.0f+exp(-abs(z)))-0.08f*v-(left ? 0.035f : 0.3132617f);
}
kernel void start_conv(device const float *x [[buffer(0)]], device float *y [[buffer(1)]],
                       constant float *w [[buffer(2)]], constant float *b [[buffer(3)]], constant uint &channels [[buffer(4)]],
                       uint i [[thread_position_in_grid]]) {
    int pos=i/channels, channel=i%channels;
    float sum=0;
    for(int k=0;k<9;k++){
        int dx=k%3-1;
        if(pos%80+dx>=0 && pos%80+dx<80)
            sum += x[pos+80*(k/3)+dx]*w[channel*9+k];
    }
    y[i]=channels==16?swash(sum+b[channel]):swoosh(sum+b[channel],false);
}
kernel void columns(device const float4 *x [[buffer(0)]], device float4 *y [[buffer(1)]],
                    constant uint2 &layout [[buffer(2)]], uint i [[thread_position_in_grid]]) {
    uint stage=layout.x,c=layout.y, width=stage==1?39:19, input=stage==1?80:39;
    uint row=i/(9*c), tap=(i/c)%9;
    uint t=(row/width)*(stage==1?2:1)+tap/3, f=(row%width)*2+tap%3;
    y[i]=x[(t*input+f)*c+i%c];
}
kernel void act(device float *y [[buffer(0)]], device const float *b [[buffer(1)]],
                constant uint2 &info [[buffer(2)]], device const float *skip [[buffer(3)]],
                uint i [[thread_position_in_grid]]) {
    float v=y[i]+b[i%info.x];
    y[i]=info.y==2?v+skip[i]:(info.y==3?swash(v):swoosh(v,info.y==1));
}
kernel void spatial(device const float *x [[buffer(0)]], device float *y [[buffer(1)]],
                    device const float *w [[buffer(2)]], device const float *b [[buffer(3)]],
                    constant int &frames [[buffer(4)]], uint i [[thread_position_in_grid]]) {
    int t=i/(19*128), f=(i/128)%19, c=i%128;
    float v=b[c];
    for(int a=max(-3,-t);a<=min(3,frames-1-t);a++)
        for(int j=max(-3,-f);j<=min(3,18-f);j++)
            v+=x[((t+a)*19+f+j)*128+c]*w[((a+3)*7+j+3)*128+c];
    y[i]=v;
}
);

static dispatch_once_t metalOnce;
static void setup(void) {
    device=MTLCreateSystemDefaultDevice();
    if (!device || !MPSSupportsMTLDevice(device)) return;
    NSError *err=nil;
    id<MTLLibrary> lib=[device newLibraryWithSource:@(shader) options:nil error:&err];
    if (!lib) { NSLog(@"Metal shader failed %@",err); return; }
    id (^pipeline)(NSString *)=^id(NSString *name){
        return [device newComputePipelineStateWithFunction:[lib newFunctionWithName:name] error:nil];
    };
    first=pipeline(@"start_conv"); gather=pipeline(@"columns");
    activate=pipeline(@"act"); depth=pipeline(@"spatial");
    if (!first || !gather || !activate || !depth) return;
    slots=dispatch_semaphore_create(2);
    queue=[device newCommandQueue];
    if(getenv("RECOR_METAL_STATS")) fprintf(stderr,"Metal front end: %s\n",device.name.UTF8String);
}
static Buffer input(const float *p, size_t count) {
    return [device newBufferWithBytes:p length:count*4 options:MTLResourceStorageModeShared];
}
static Buffer scratch(size_t count) {
    return [device newBufferWithLength:count*4 options:MTLResourceStorageModePrivate];
}
static void run(Commands cmd,id<MTLComputePipelineState> kernel,NSUInteger count,
                NSArray<Buffer> *buffers,const void *params,NSUInteger bytes,NSUInteger index) {
    id<MTLComputeCommandEncoder> enc=[cmd computeCommandEncoder];
    [enc setComputePipelineState:kernel];
    for (NSUInteger i=0;i<buffers.count;i++) [enc setBuffer:buffers[i] offset:0 atIndex:i];
    if (bytes) [enc setBytes:params length:bytes atIndex:index];
    [enc dispatchThreads:MTLSizeMake(count,1,1) threadsPerThreadgroup:MTLSizeMake(256,1,1)];
    [enc endEncoding];
}
static MPSMatrix *matrix(Buffer b,int rows,int cols) {
    return [[MPSMatrix alloc] initWithBuffer:b descriptor:
        [MPSMatrixDescriptor matrixDescriptorWithRows:rows columns:cols rowBytes:cols*4 dataType:MPSDataTypeFloat32]];
}
static void linear(Commands cmd,Buffer x,Buffer y,int m,int k,int n,
                   const float *w,const float *bias,unsigned mode,Buffer residual) {
    MPSMatrixMultiplication *mul=[[MPSMatrixMultiplication alloc] initWithDevice:device
        transposeLeft:NO transposeRight:YES resultRows:m resultColumns:n interiorColumns:k alpha:1 beta:0];
    [mul encodeToCommandBuffer:cmd leftMatrix:matrix(x,m,k)
         rightMatrix:matrix(input(w,n*k),n,k) resultMatrix:matrix(y,m,n)];
    unsigned info[]={n,mode};
    run(cmd,activate,m*n,@[y,input(bias,n),y,residual?:x],info,sizeof(info),2);
}

int rc_embed(uint64_t zap,uint64_t t,uint64_t h,const float *x,const float *w0,const float *b0,
             const float *w1,const float *b1,const float *w2,const float *b2,
             const float *dw,const float *db,const float *p1,const float *pb1,
             const float *p2,const float *pb2,float *out) {
    dispatch_once(&metalOnce,^{ @autoreleasepool { setup(); } });
    if (!queue || h>2048 || !h || h%4) return 0;
    dispatch_semaphore_wait(slots,DISPATCH_TIME_FOREVER);
    int ok=0;
    @autoreleasepool {
        int n1=(t-5)/2+1, tc=n1-2, m=tc*19;
        Commands cmd=[queue commandBuffer];
        unsigned ca=zap?16:8, cb=zap?64:32;
        Buffer a=scratch((t-2)*80*ca), b=scratch(n1*39*cb), c=scratch(m*128);
        Buffer col=scratch(m*9*cb), d=scratch(m*128), hidden=scratch(m*h);
        Buffer result=[device newBufferWithLength:m*128*4 options:MTLResourceStorageModeShared];
        if (cmd && a && b && c && col && d && hidden && result) {
            run(cmd,first,(t-2)*80*ca,@[input(x,t*80),a,input(w0,9*ca),input(b0,ca)],&ca,4,4);
            unsigned layout[]={1,ca/4};
            run(cmd,gather,n1*39*9*ca/4,@[a,col],layout,8,2);
            linear(cmd,col,b,n1*39,9*ca,cb,w1,b1,zap?3:0,nil);
            layout[0]=2; layout[1]=cb/4;
            run(cmd,gather,m*9*cb/4,@[b,col],layout,8,2);
            linear(cmd,col,c,m,9*cb,128,w2,b2,zap?3:0,nil);
            run(cmd,depth,m*128,@[c,d,input(dw,49*128),input(db,128)],&tc,4,4);
            linear(cmd,d,hidden,m,128,h,p1,pb1,zap?3:1,nil);
            linear(cmd,hidden,result,m,h,128,p2,pb2,2,c);
            [cmd commit];
            [cmd waitUntilCompleted];
            if (cmd.status==MTLCommandBufferStatusCompleted) {
                memcpy(out,result.contents,m*128*4);
                atomic_fetch_add(&completed,1);
                ok=1;
            } else NSLog(@"Metal command failed %@",cmd.error);
        }
    }
    dispatch_semaphore_signal(slots);
    return ok;
}
__attribute__((destructor)) static void report(void) {
    if(getenv("RECOR_METAL_STATS")) fprintf(stderr,"Metal completed %u pieces\n",atomic_load(&completed));
}
#include "stack.h"
