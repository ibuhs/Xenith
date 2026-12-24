#import "picture.h"

#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>

#include <simd/simd.h>

#define LIBRA_RUNTIME_METAL
#include "librashader.h"

using namespace xr;

namespace xr {
namespace {

bool Worked(libra_error_t error, NSString* what) {
  if (!error) {
    return true;
  }
  char* text = nullptr;
  libra_error_write(error, &text);
  Trace([NSString stringWithFormat:@"shader: %@: %s", what, text ?: "?"]);
  libra_error_free_string(&text);
  libra_error_free(&error);
  return false;
}

NSString* OwnShaders() { return Folder(g_documents, @"Shaders"); }
NSString* PartShaders() { return [Part().bundlePath stringByAppendingPathComponent:@"Shaders"]; }

struct Chain {  // one preset, ready to draw with
  libra_mtl_filter_chain_t chain = nullptr;
  ~Chain() {
    if (chain) {
      libra_mtl_filter_chain_free(&chain);
    }
  }
};

}  // namespace

NSString* ShaderPath(NSString* kept) {
  return [kept hasPrefix:@"*/"] ? [OwnShaders() stringByAppendingPathComponent:[kept substringFromIndex:2]]
                                : [PartShaders() stringByAppendingPathComponent:kept];
}

std::vector<ShaderFile> Shaders() {
  std::vector<ShaderFile> found;
  for (NSString* folder in @[ PartShaders(), OwnShaders() ]) {
    const bool own = [folder isEqualToString:OwnShaders()];
    for (NSString* name in [[NSFileManager.defaultManager enumeratorAtPath:folder].allObjects
             sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
      if ([name.pathExtension.lowercaseString isEqualToString:@"slangp"] && ![name.lastPathComponent hasPrefix:@"."]) {
        found.push_back({own ? [@"*/" stringByAppendingString:name] : name, name.lastPathComponent.stringByDeletingPathExtension});
      }
    }
  }
  return found;
}

std::vector<ShaderParameter> ShaderParameters(NSString* kept) {
  std::vector<ShaderParameter> found;
  libra_shader_preset_t preset = nullptr;
  if (!Worked(libra_preset_create(ShaderPath(kept).fileSystemRepresentation, &preset), kept)) {
    return found;
  }
  libra_preset_param_list_t list{};
  if (Worked(libra_preset_get_runtime_params(&preset, &list), kept)) {
    for (uint64_t i = 0; i < list.length; ++i) {
      const auto& each = list.parameters[i];
      if (each.maximum > each.minimum) {  // the others are headings
        found.push_back({@(each.name), @(each.description ?: each.name), each.initial, each.minimum, each.maximum,
                         each.step > 0 ? each.step : (each.maximum - each.minimum) / 20});
      }
    }
    libra_preset_free_runtime_params(list);
  }
  libra_preset_free(&preset);
  return found;
}

void Arrange(CGRect room, CGRect places[2]) {
  NSString* chosen = Setting(@"Screens");
  const int first = On(@"Swapped") ? 1 : 0, second = 1 - first;
  const double a = g_machine->twin->parts[first].aspect, b = g_machine->twin->parts[second].aspect;
  const double width = room.size.width, height = room.size.height, gap = 6;
  places[0] = places[1] = CGRectNull;
  if ([chosen isEqualToString:@"upper"] || [chosen isEqualToString:@"lower"]) {
    places[[chosen isEqualToString:@"upper"] ? 0 : 1] = room;
    return;
  }
  // The largest that fits, both of the same scale: of the same height side by side, as wide as they are one above the other.
  const double tall = std::min((width - gap) / (a + b), height);
  const double wide = std::min(width / std::max(a, b), (height - gap) / 2);  // the height of each
  if ([chosen isEqualToString:@"large"]) {  // the first as large as it can be, the other small beside or below it
    if (width > height) {
      const double big = std::min(height, (width - gap) / (a + b / 3)), small = big / 3, left = CGRectGetMidX(room) - (big * a + gap + small * b) / 2;
      places[first] = CGRectMake(left, CGRectGetMidY(room) - big / 2, big * a, big);
      places[second] = CGRectMake(left + big * a + gap, CGRectGetMidY(room) - big / 2, small * b, small);
    } else {
      const double big = std::min(width / a, (height - gap) * 0.7), small = std::min((height - gap) - big, big / 2);
      places[first] = CGRectMake(CGRectGetMidX(room) - big * a / 2, room.origin.y, big * a, big);
      places[second] = CGRectMake(CGRectGetMidX(room) - small * b / 2, room.origin.y + big + gap, small * b, small);
    }
  } else if ([chosen isEqualToString:@"side"] || (![chosen isEqualToString:@"stacked"] && tall > wide)) {
    const double left = CGRectGetMidX(room) - (tall * (a + b) + gap) / 2, top = CGRectGetMidY(room) - tall / 2;
    places[first] = CGRectMake(left, top, tall * a, tall);
    places[second] = CGRectMake(left + tall * a + gap, top, tall * b, tall);
  } else {
    const double top = CGRectGetMidY(room) - wide - gap / 2;
    places[first] = CGRectMake(CGRectGetMidX(room) - wide * a / 2, top, wide * a, wide);
    places[second] = CGRectMake(CGRectGetMidX(room) - wide * b / 2, top + wide + gap, wide * b, wide);
  }
}

}  // namespace xr

@implementation RetroPicture {
  id<MTLDevice> _device;
  id<MTLCommandQueue> _queue;
  id<MTLRenderPipelineState> _pipeline;
  id<MTLTexture> _textures[4][2];  // of each screen; one more than there are drawables, so none is written while it is read
  int _next;
  uint64_t _shown;
  std::vector<uint32_t> _copy;
  bool _again;

  std::vector<std::shared_ptr<Chain>> _chains[2];  // for each screen; each draws what the one before it made
  std::vector<id<MTLTexture>> _made[2];
  NSArray* _wanted;  // the setting the chains are for
  uint64_t _changes;
  size_t _drawn;
}

+ (Class)layerClass {
  return CAMetalLayer.class;
}

- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  _device = MTLCreateSystemDefaultDevice();
  _queue = [_device newCommandQueue];
  _changes = ~uint64_t(0);
  _lower = CGRectNull;
  CAMetalLayer* layer = (CAMetalLayer*)self.layer;
  layer.device = _device;
  layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
  layer.opaque = YES;
  self.userInteractionEnabled = NO;
  self.isAccessibilityElement = YES;
  self.accessibilityLabel = @"Game";
  // Sharp: every pixel the same size to the eye, blended only along its edge, as whole multiples seldom fit.
  NSString* source = @"#include <metal_stdlib>\n"
                     "using namespace metal;\n"
                     "struct Out { float4 at [[position]]; float2 uv; };\n"
                     "vertex Out v(uint i [[vertex_id]], constant float4& box [[buffer(0)]]) {\n"
                     "  float2 c = float2(i & 1, i >> 1); Out o; o.uv = c;\n"
                     "  float2 p = mix(box.xy, box.zw, c); o.at = float4(p.x * 2 - 1, 1 - p.y * 2, 0, 1); return o; }\n"
                     "fragment float4 f(Out in [[stage_in]], texture2d<float> t [[texture(0)]], constant float& smoothed [[buffer(0)]]) {\n"
                     "  constexpr sampler s(filter::linear, address::clamp_to_edge);\n"
                     "  float2 size = float2(t.get_width(), t.get_height()), p = in.uv * size;\n"
                     "  if (smoothed < 0.5) { float2 w = max(fwidth(p), 1e-4), e = floor(p + 0.5);\n"
                     "    p = e + clamp((p - e) / w, -0.5, 0.5); }\n"
                     "  return float4(t.sample(s, p / size).rgb, 1); }\n";
  NSError* error = nil;
  id<MTLLibrary> library = [_device newLibraryWithSource:source options:nil error:&error];
  MTLRenderPipelineDescriptor* pipeline = [MTLRenderPipelineDescriptor new];
  pipeline.vertexFunction = [library newFunctionWithName:@"v"];
  pipeline.fragmentFunction = [library newFunctionWithName:@"f"];
  pipeline.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
  _pipeline = library ? [_device newRenderPipelineStateWithDescriptor:pipeline error:&error] : nil;
  if (!_pipeline) {
    Trace([@"no picture: " stringByAppendingString:error.localizedDescription ?: @"?"]);
  }
  return self;
}

- (void)layoutSubviews {
  [super layoutSubviews];
  const CGFloat scale = self.traitCollection.displayScale;
  self.contentScaleFactor = scale;
  ((CAMetalLayer*)self.layer).drawableSize = CGSizeMake(self.bounds.size.width * scale, self.bounds.size.height * scale);
  _again = true;
}

- (void)setRoom:(CGRect)room {
  _room = room;
  _again = true;
}
- (void)setLower:(CGRect)lower {
  _lower = lower;
  _again = true;
}
- (void)again {
  _again = true;
}

- (CGRect)boxOf:(int)part {
  const CGRect room = part ? _lower : _room;
  if (CGRectIsNull(room) || CGRectIsEmpty(room) || _stretched) {
    return CGRectIsEmpty(room) ? CGRectNull : room;
  }
  double aspect = g_machine->twin ? g_machine->twin->parts[part].aspect : 1;
  if (!g_machine->twin && g_run) {
    std::lock_guard guard(g_run->lock);
    aspect = g_run->aspect > 0 ? g_run->aspect.load() : double(g_run->width) / std::max(1u, g_run->height);
  }
  const CGFloat wide = MIN(room.size.width, room.size.height * aspect), tall = wide / aspect;
  return CGRectMake(CGRectGetMidX(room) - wide / 2, CGRectGetMidY(room) - tall / 2, wide, tall);
}

// The chosen shaders: [{path, on, values}]. Made aside, as one can take a while; until then the picture stays as it was.
- (void)useShaders {
  if (_changes == g_changes) {
    return;
  }
  _changes = g_changes;
  NSArray* wanted = Setting(@"Shaders") ?: @[];
  if ([wanted isEqual:_wanted]) {
    return;
  }
  NSArray* before = _wanted;
  _wanted = [wanted copy];
  _again = true;
  // Only values changed: no need to make anything.
  const int parts = g_machine->twin ? 2 : 1;
  bool same = before.count == wanted.count && _chains[0].size() == wanted.count;
  for (NSUInteger i = 0; same && i < wanted.count; ++i) {
    same = [before[i][@"path"] isEqual:wanted[i][@"path"]];
  }
  if (same) {
    for (const auto& chains : _chains) {
      for (size_t i = 0; i < chains.size(); ++i) {
        [self setValues:wanted[i][@"values"] of:*chains[i]];
      }
    }
    return;
  }
  if (!wanted.count) {
    _chains[0].clear();
    _chains[1].clear();
    return;
  }
  id<MTLCommandQueue> queue = _queue;
  __weak RetroPicture* weakSelf = self;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    __block std::array<std::vector<std::shared_ptr<Chain>>, 2> both;
    NSString* failed = nil;
    const auto start = Clock::now();
    for (int part = 0; part < parts; ++part) for (NSDictionary* each in wanted) {  // a chain keeps what it drew before, so each screen has its own
      libra_shader_preset_t preset = nullptr;
      auto chain = std::make_shared<Chain>();
      if (!Worked(libra_preset_create(ShaderPath(each[@"path"]).fileSystemRepresentation, &preset), each[@"path"]) ||
          !Worked(libra_mtl_filter_chain_create(&preset, queue, nullptr, &chain->chain), each[@"path"])) {
        failed = [each[@"path"] lastPathComponent].stringByDeletingPathExtension;
        continue;
      }
      both[size_t(part)].push_back(chain);
    }
    Trace([NSString stringWithFormat:@"%zu shaders made in %.0f ms", both[0].size() + both[1].size(),
                                     std::chrono::duration<double, std::milli>(Clock::now() - start).count()]);
    dispatch_async(dispatch_get_main_queue(), ^{
      RetroPicture* view = weakSelf;
      if (!view || view->_wanted != wanted) {
        if (!view || ![view->_wanted isEqual:wanted]) {
          return;
        }
      }
      view->_chains[0] = both[0];
      view->_chains[1] = both[1];
      view->_again = true;
      if (failed) {
        [g_screen say:[NSString stringWithFormat:@"The shader %@ does not work here", failed] picture:nil];
      } else {
        for (const auto& chains : both) {
          for (size_t i = 0; i < chains.size(); ++i) {
            [view setValues:wanted[i][@"values"] of:*chains[i]];
          }
        }
      }
    });
  });
}

- (void)setValues:(NSDictionary<NSString*, NSNumber*>*)values of:(Chain&)chain {
  for (NSString* name in values) {
    if (libra_error_t error = libra_mtl_filter_chain_set_param(&chain.chain, name.UTF8String, values[name].floatValue)) {
      libra_error_free(&error);
    }
  }
}

- (void)draw {
  [self useShaders];
  unsigned width, height;
  {
    std::lock_guard guard(g_run->lock);
    if ((g_run->pictures == _shown && !_again) || !g_run->width) {
      return;
    }
    if (g_run->pictures != _shown) {
      _copy = g_run->picture;
    }
    _shown = g_run->pictures;
    width = g_run->width;
    height = g_run->height;
  }
  const CGSize size = self.bounds.size;
  if (!_pipeline || size.width <= 0 || size.height <= 0 || _copy.size() != size_t(width) * height) {
    return;
  }
  id<CAMetalDrawable> drawable = [(CAMetalLayer*)self.layer nextDrawable];
  if (!drawable) {
    return;
  }
  _again = false;
  _next = (_next + 1) % 4;
  ++_drawn;
  id<MTLCommandBuffer> commands = [_queue commandBuffer];
  const Twin* twin = g_run->machine->twin;
  const simd_float4 nowhere = {};
  simd_float4 places[2] = {nowhere, nowhere};
  id<MTLTexture> pictures[2] = {};
  float smoothed[2] = {float(On(@"Smooth")), float(On(@"Smooth"))};
  for (int part = 0; part < (twin ? 2 : 1); ++part) {
    const CGRect box = [self boxOf:part];
    if (CGRectIsNull(box)) {
      continue;
    }
    // Its part of the core's picture.
    unsigned left = 0, top = 0, columns = width, rows = height;
    if (twin) {
      const Twin::Part& from = twin->parts[part];
      left = unsigned(std::lround(from.x * width));
      top = unsigned(std::lround(from.y * height));
      columns = std::min(width - left, unsigned(std::lround(from.width * width)));
      rows = std::min(height - top, unsigned(std::lround(from.height * height)));
    }
    if (!columns || !rows) {
      continue;
    }
    id<MTLTexture> __strong& texture = _textures[_next][part];
    if (texture.width != columns || texture.height != rows) {
      texture = [_device newTextureWithDescriptor:[MTLTextureDescriptor
          texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:columns height:rows mipmapped:NO]];
    }
    [texture replaceRegion:MTLRegionMake2D(0, 0, columns, rows) mipmapLevel:0 withBytes:_copy.data() + size_t(top) * width + left
               bytesPerRow:width * 4];
    pictures[part] = texture;
    places[part] = {float(box.origin.x / size.width), float(box.origin.y / size.height), float(CGRectGetMaxX(box) / size.width),
                    float(CGRectGetMaxY(box) / size.height)};
    auto& chains = _chains[part];
    auto& made = _made[part];
    const NSUInteger wide = NSUInteger(std::lround(box.size.width * self.contentScaleFactor)),
                     tall = NSUInteger(std::lround(box.size.height * self.contentScaleFactor));
    if (chains.empty() || !wide || !tall) {
      continue;
    }
    made.resize(chains.size());
    for (size_t i = 0; i < chains.size(); ++i) {
      if (made[i].width != wide || made[i].height != tall) {
        MTLTextureDescriptor* like = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                         width:wide height:tall mipmapped:NO];
        like.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
        like.storageMode = MTLStorageModePrivate;
        made[i] = [_device newTextureWithDescriptor:like];
      }
      if (!Worked(libra_mtl_filter_chain_frame(&chains[i]->chain, commands, _drawn, pictures[part], made[i], nullptr, nullptr, nullptr), @"frame")) {
        chains.clear();  // the picture without them
        pictures[part] = texture;
        break;
      }
      pictures[part] = made[i];
      smoothed[part] = 0;  // it has the screen's own pixels
    }
  }
  MTLRenderPassDescriptor* pass = [MTLRenderPassDescriptor new];
  pass.colorAttachments[0].texture = drawable.texture;
  pass.colorAttachments[0].loadAction = MTLLoadActionClear;
  pass.colorAttachments[0].storeAction = MTLStoreActionStore;
  id<MTLRenderCommandEncoder> encoder = [commands renderCommandEncoderWithDescriptor:pass];
  [encoder setRenderPipelineState:_pipeline];
  for (int part = 0; part < 2; ++part) {
    if (pictures[part]) {
      [encoder setVertexBytes:&places[part] length:sizeof(places[part]) atIndex:0];
      [encoder setFragmentBytes:&smoothed[part] length:sizeof(smoothed[part]) atIndex:0];
      [encoder setFragmentTexture:pictures[part] atIndex:0];
      [encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
    }
  }
  [encoder endEncoding];
  [commands presentDrawable:drawable];
  [commands commit];
}
@end
