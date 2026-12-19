#pragma once

// GPU time per pass, for finding where the renderer's GPU time goes (REX_METAL_PASS_TIMES=1).
//
// Off unless asked for. When on, the command buffer class's encoder methods are replaced, so that
// every render, compute and blit pass the renderer starts gets GPU timestamps at its start and end.
// Passes are grouped by the code that started them (offset in this library, turned into a function
// name with `atos -o librexgpu-xenos-metal.dylib -l 0 <offset>`) and reported with the frame
// statistics. Nothing in the XeniOS sources is changed.

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <execinfo.h>
#include <mach/mach_time.h>

#include <algorithm>
#include <atomic>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>
#include <unordered_map>
#include <vector>

namespace pass_timer {

struct Pass {
  uint32_t sample;  // first of two samples
  uintptr_t caller;
  char kind;  // R render, C compute, B blit
};

struct Total {
  double gpu_ms = 0.0;
  uint32_t count = 0;
  char kind = '?';
};

inline std::mutex lock;
inline id<MTLCounterSampleBuffer> samples = nil;
inline constexpr uint32_t kSamples = 4096;
inline uint32_t next_sample = 0;
inline std::unordered_map<void*, std::vector<Pass>> open;  // by command buffer
inline std::unordered_map<uintptr_t, Total> totals;        // by caller offset
inline double gpu_tick_ns = 1.0;
inline uintptr_t image_base = 0;
inline IMP render_original, compute_original, compute_type_original, blit_original;
inline IMP end_original;
// REX_METAL_PASS_DUMP=<report>:<n>: after that report, the next n render passes go to stderr.
inline std::atomic<int> dump_left{0};
inline int reports = 0;


inline bool Wanted() {
  static const bool wanted = [] {
    const char* value = std::getenv("REX_METAL_PASS_TIMES");
    return value && value[0] == '1';
  }();
  return wanted;
}

inline uintptr_t Offset(void* address) {
  return reinterpret_cast<uintptr_t>(address) - image_base;
}

// Turns a finished command buffer's timestamps into totals.
inline void Finished(void* buffer) {
  std::vector<Pass> passes;
  {
    std::lock_guard<std::mutex> guard(lock);
    auto found = open.find(buffer);
    if (found == open.end()) return;
    passes.swap(found->second);
    open.erase(found);
  }
  std::vector<std::pair<uintptr_t, Total>> measured;
  for (const Pass& pass : passes) {
    NSData* data = [samples resolveCounterRange:NSMakeRange(pass.sample, 2)];
    if (!data || data.length < 2 * sizeof(MTLCounterResultTimestamp)) continue;
    const auto* stamps = static_cast<const MTLCounterResultTimestamp*>(data.bytes);
    const uint64_t start = stamps[0].timestamp, end = stamps[1].timestamp;
    if (start == MTLCounterErrorValue || end == MTLCounterErrorValue || end < start) continue;
    Total total;
    total.gpu_ms = double(end - start) * gpu_tick_ns * 1e-6;
    total.count = 1;
    total.kind = pass.kind;
    measured.emplace_back(pass.caller, total);
  }
  std::lock_guard<std::mutex> guard(lock);
  for (const auto& [caller, total] : measured) {
    Total& sum = totals[caller];
    sum.gpu_ms += total.gpu_ms;
    sum.count += total.count;
    sum.kind = total.kind;
  }
}

// Reserves two samples for a pass of this command buffer; registers the buffer's completion once.
inline int64_t Reserve(id<MTLCommandBuffer> buffer, void* caller, char kind) {
  bool first = false;
  uint32_t sample;
  {
    std::lock_guard<std::mutex> guard(lock);
    sample = next_sample;
    next_sample = (next_sample + 2) % kSamples;
    auto& passes = open[(__bridge void*)buffer];
    first = passes.empty();
    passes.push_back({sample, Offset(caller), kind});
  }
  if (first) {
    void* key = (__bridge void*)buffer;
    [buffer addCompletedHandler:^(id<MTLCommandBuffer>) { Finished(key); }];
  }
  return sample;
}

inline const char* LoadName(MTLLoadAction a) {
  return a == MTLLoadActionLoad ? "load" : a == MTLLoadActionClear ? "clear" : "dontcare";
}
inline const char* StoreName(MTLStoreAction a) {
  return a == MTLStoreActionStore ? "store" : a == MTLStoreActionDontCare ? "dontcare" : "other";
}
inline void DumpPass(MTLRenderPassDescriptor* d, void* caller) {
  std::string line = "passdump R " + std::to_string(Offset(caller));
  char part[160];
  for (int i = 0; i < 4; ++i) {
    MTLRenderPassColorAttachmentDescriptor* c = d.colorAttachments[i];
    if (!c.texture) continue;
    snprintf(part, sizeof(part), " c%d=%p:%lux%lu:f%lu:%s/%s", i, (__bridge void*)c.texture,
             (unsigned long)c.texture.width, (unsigned long)c.texture.height,
             (unsigned long)c.texture.pixelFormat, LoadName(c.loadAction), StoreName(c.storeAction));
    line += part;
  }
  if (d.depthAttachment.texture) {
    snprintf(part, sizeof(part), " d=%p:%lux%lu:f%lu:%s/%s", (__bridge void*)d.depthAttachment.texture,
             (unsigned long)d.depthAttachment.texture.width,
             (unsigned long)d.depthAttachment.texture.height,
             (unsigned long)d.depthAttachment.texture.pixelFormat,
             LoadName(d.depthAttachment.loadAction), StoreName(d.depthAttachment.storeAction));
    line += part;
  }
  if (d.stencilAttachment.texture && d.stencilAttachment.texture != d.depthAttachment.texture) {
    snprintf(part, sizeof(part), " s=%p", (__bridge void*)d.stencilAttachment.texture);
    line += part;
  }
  fprintf(stderr, "%s\n", line.c_str());
}
// Render pass ends by the three calls that led to them (offsets in this library).
inline std::unordered_map<std::string, uint32_t> ends;

inline id RenderEncoder(id self, SEL command, MTLRenderPassDescriptor* descriptor) {
  void* caller = __builtin_return_address(0);
  MTLRenderPassSampleBufferAttachmentDescriptor* attachment =
      descriptor.sampleBufferAttachments[0];
  if (dump_left.load(std::memory_order_relaxed) > 0 && dump_left.fetch_sub(1) > 0) {
    DumpPass(descriptor, caller);
  }
  const int64_t sample = Reserve(self, caller, 'R');
  attachment.sampleBuffer = samples;
  attachment.startOfVertexSampleIndex = NSUInteger(sample);
  attachment.endOfVertexSampleIndex = MTLCounterDontSample;
  attachment.startOfFragmentSampleIndex = MTLCounterDontSample;
  attachment.endOfFragmentSampleIndex = NSUInteger(sample + 1);
  id encoder = reinterpret_cast<id (*)(id, SEL, MTLRenderPassDescriptor*)>(render_original)(
      self, command, descriptor);
  attachment.sampleBuffer = nil;  // the caller may use the descriptor again
  // Label: the attachments' sizes, so a Metal System Trace groups passes by target.
  char label[96];
  id<MTLTexture> color = descriptor.colorAttachments[0].texture;
  id<MTLTexture> depth = descriptor.depthAttachment.texture;
  snprintf(label, sizeof(label), "R %lx %s%lux%lu %s%lux%lu", static_cast<unsigned long>(Offset(caller)),
           color ? "c" : "", color ? (unsigned long)color.width : 0ul,
           color ? (unsigned long)color.height : 0ul, depth ? "d" : "",
           depth ? (unsigned long)depth.width : 0ul, depth ? (unsigned long)depth.height : 0ul);
  [(id<MTLCommandEncoder>)encoder setLabel:[NSString stringWithUTF8String:label]];
  return encoder;
}

inline id ComputeWith(id self, MTLDispatchType type, void* caller) {
  MTLComputePassDescriptor* descriptor = [MTLComputePassDescriptor computePassDescriptor];
  descriptor.dispatchType = type;
  const int64_t sample = Reserve(self, caller, 'C');
  descriptor.sampleBufferAttachments[0].sampleBuffer = samples;
  descriptor.sampleBufferAttachments[0].startOfEncoderSampleIndex = NSUInteger(sample);
  descriptor.sampleBufferAttachments[0].endOfEncoderSampleIndex = NSUInteger(sample + 1);
  id<MTLComputeCommandEncoder> encoder =
      [(id<MTLCommandBuffer>)self computeCommandEncoderWithDescriptor:descriptor];
  encoder.label = [NSString stringWithFormat:@"C %lx", static_cast<unsigned long>(Offset(caller))];
  return encoder;
}

inline id ComputeEncoder(id self, SEL) {
  return ComputeWith(self, MTLDispatchTypeSerial, __builtin_return_address(0));
}

inline id ComputeEncoderType(id self, SEL, MTLDispatchType type) {
  return ComputeWith(self, type, __builtin_return_address(0));
}

inline id BlitEncoder(id self, SEL) {
  MTLBlitPassDescriptor* descriptor = [MTLBlitPassDescriptor blitPassDescriptor];
  const int64_t sample = Reserve(self, __builtin_return_address(0), 'B');
  descriptor.sampleBufferAttachments[0].sampleBuffer = samples;
  descriptor.sampleBufferAttachments[0].startOfEncoderSampleIndex = NSUInteger(sample);
  descriptor.sampleBufferAttachments[0].endOfEncoderSampleIndex = NSUInteger(sample + 1);
  id<MTLBlitCommandEncoder> encoder =
      [(id<MTLCommandBuffer>)self blitCommandEncoderWithDescriptor:descriptor];
  encoder.label = [NSString
      stringWithFormat:@"B %lx", static_cast<unsigned long>(Offset(__builtin_return_address(0)))];
  return encoder;
}

inline void EndEncoding(id self, SEL command) {
  void* frames[5];
  const int depth = backtrace(frames, 5);
  char key[96];
  snprintf(key, sizeof(key), "0x%lx < 0x%lx < 0x%lx",
           depth > 1 ? static_cast<unsigned long>(Offset(frames[1])) : 0ul,
           depth > 2 ? static_cast<unsigned long>(Offset(frames[2])) : 0ul,
           depth > 3 ? static_cast<unsigned long>(Offset(frames[3])) : 0ul);
  {
    std::lock_guard<std::mutex> guard(lock);
    ++ends[key];
  }
  reinterpret_cast<void (*)(id, SEL)>(end_original)(self, command);
}

// Installs the timer if REX_METAL_PASS_TIMES=1 and the GPU can sample at pass boundaries.
// Returns a line for the log.
inline std::string Install() {
  if (!Wanted()) return {};
  id<MTLDevice> device = MTLCreateSystemDefaultDevice();
  if (![device supportsCounterSampling:MTLCounterSamplingPointAtStageBoundary]) {
    return "pass timer: this GPU cannot sample at pass boundaries";
  }
  id<MTLCounterSet> timestamps = nil;
  for (id<MTLCounterSet> set in device.counterSets) {
    if ([set.name isEqualToString:MTLCommonCounterSetTimestamp]) timestamps = set;
  }
  if (!timestamps) return "pass timer: no timestamp counters";
  MTLCounterSampleBufferDescriptor* description = [MTLCounterSampleBufferDescriptor new];
  description.counterSet = timestamps;
  description.storageMode = MTLStorageModeShared;
  description.sampleCount = kSamples;
  NSError* error = nil;
  samples = [device newCounterSampleBufferWithDescriptor:description error:&error];
  if (!samples) {
    return std::string("pass timer: no sample buffer: ") +
           (error ? error.localizedDescription.UTF8String : "no reason given");
  }

  // GPU ticks to nanoseconds, from two CPU/GPU timestamp pairs 50 ms apart.
  MTLTimestamp cpu0, gpu0, cpu1, gpu1;
  [device sampleTimestamps:&cpu0 gpuTimestamp:&gpu0];
  usleep(50000);
  [device sampleTimestamps:&cpu1 gpuTimestamp:&gpu1];
  mach_timebase_info_data_t base;
  mach_timebase_info(&base);
  const double cpu_ns = double(cpu1 - cpu0) * base.numer / base.denom;
  gpu_tick_ns = gpu1 > gpu0 ? cpu_ns / double(gpu1 - gpu0) : 1.0;

  Dl_info info;
  if (dladdr(reinterpret_cast<void*>(&Install), &info)) {
    image_base = reinterpret_cast<uintptr_t>(info.dli_fbase);
  }
  id<MTLCommandQueue> queue = [device newCommandQueue];
  Class buffer_class = object_getClass([queue commandBuffer]);
  auto swap = [&](SEL selector, IMP replacement, IMP& original) {
    Method method = class_getInstanceMethod(buffer_class, selector);
    if (method) original = method_setImplementation(method, replacement);
  };
  swap(@selector(renderCommandEncoderWithDescriptor:), (IMP)RenderEncoder, render_original);
  swap(@selector(computeCommandEncoder), (IMP)ComputeEncoder, compute_original);
  swap(@selector(computeCommandEncoderWithDispatchType:), (IMP)ComputeEncoderType,
       compute_type_original);
  swap(@selector(blitCommandEncoder), (IMP)BlitEncoder, blit_original);
  {
    // The render encoder class, from a throwaway pass.
    MTLTextureDescriptor* texture_description =
        [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                           width:8
                                                          height:8
                                                       mipmapped:NO];
    texture_description.usage = MTLTextureUsageRenderTarget;
    texture_description.storageMode = MTLStorageModePrivate;
    id<MTLTexture> texture = [device newTextureWithDescriptor:texture_description];
    MTLRenderPassDescriptor* pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = texture;
    id<MTLCommandBuffer> buffer = [queue commandBuffer];
    id<MTLRenderCommandEncoder> encoder =
        reinterpret_cast<id (*)(id, SEL, MTLRenderPassDescriptor*)>(render_original)(
            buffer, @selector(renderCommandEncoderWithDescriptor:), pass);
    Method method = class_getInstanceMethod(object_getClass(encoder), @selector(endEncoding));
    [encoder endEncoding];
    if (method) end_original = method_setImplementation(method, (IMP)EndEncoding);
  }
  return "pass timer on for " + std::string(class_getName(buffer_class)) + ", " +
         std::to_string(gpu_tick_ns) + " ns per GPU tick";
}

// The period's totals, largest first, as log lines; clears them.
inline std::vector<std::string> Report(uint32_t frames) {
  // REX_METAL_PASS_DUMP=<report>:<passes>
  if (const char* dump = std::getenv("REX_METAL_PASS_DUMP")) {
    if (++reports == atoi(dump)) {
      if (const char* colon = strchr(dump, ':')) dump_left.store(atoi(colon + 1));
    }
  }
  std::vector<std::pair<uintptr_t, Total>> sorted;
  {
    std::lock_guard<std::mutex> guard(lock);
    sorted.assign(totals.begin(), totals.end());
    totals.clear();
  }
  std::sort(sorted.begin(), sorted.end(),
            [](const auto& a, const auto& b) { return a.second.gpu_ms > b.second.gpu_ms; });
  double all = 0.0;
  for (const auto& entry : sorted) all += entry.second.gpu_ms;
  std::vector<std::string> lines;
  char line[160];
  snprintf(line, sizeof(line), "pass timer: %.2f ms of passes per frame over %u frames", all / frames,
           frames);
  lines.emplace_back(line);
  for (size_t i = 0; i < sorted.size() && i < 20; ++i) {
    const auto& [caller, total] = sorted[i];
    snprintf(line, sizeof(line), "pass timer:   %c 0x%lx %.3f ms per frame, %.1f passes per frame",
             total.kind, static_cast<unsigned long>(caller), total.gpu_ms / frames,
             double(total.count) / frames);
    lines.emplace_back(line);
  }
  std::vector<std::pair<std::string, uint32_t>> ended;
  {
    std::lock_guard<std::mutex> guard(lock);
    ended.assign(ends.begin(), ends.end());
    ends.clear();
  }
  std::sort(ended.begin(), ended.end(),
            [](const auto& a, const auto& b) { return a.second > b.second; });
  for (size_t i = 0; i < ended.size() && i < 12; ++i) {
    snprintf(line, sizeof(line), "pass timer:   render pass ended %.1f per frame by %s",
             double(ended[i].second) / frames, ended[i].first.c_str());
    lines.emplace_back(line);
  }
  return lines;
}

}  // namespace pass_timer
