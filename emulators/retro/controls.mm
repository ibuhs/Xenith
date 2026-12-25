#import "controls.h"
#import "skins.h"

using namespace xr;

namespace xr {

uint16_t g_touched = 0;
std::array<int16_t, 4> g_pushed{};

const std::vector<Key>& Keys() {
  constexpr unsigned kA = RETRO_DEVICE_ID_JOYPAD_A, kB = RETRO_DEVICE_ID_JOYPAD_B, kX = RETRO_DEVICE_ID_JOYPAD_X, kY = RETRO_DEVICE_ID_JOYPAD_Y,
                     kL = RETRO_DEVICE_ID_JOYPAD_L, kR = RETRO_DEVICE_ID_JOYPAD_R, kL2 = RETRO_DEVICE_ID_JOYPAD_L2, kR2 = RETRO_DEVICE_ID_JOYPAD_R2,
                     kL3 = RETRO_DEVICE_ID_JOYPAD_L3, kR3 = RETRO_DEVICE_ID_JOYPAD_R3, kStart = RETRO_DEVICE_ID_JOYPAD_START,
                     kSelect = RETRO_DEVICE_ID_JOYPAD_SELECT;
  static std::map<const Machine*, std::vector<Key>> all;
  std::vector<Key>& keys = all[g_machine];
  if (!keys.empty()) {
    return keys;
  }
  // The names are those skins use, the places those the cores expect.
  const std::string machine = g_machine->id;
  if (machine == "ps1") {
    keys = {{@"a", @"○", kA}, {@"b", @"✕", kB}, {@"x", @"△", kX}, {@"y", @"□", kY}, {@"l1", @"L1", kL}, {@"r1", @"R1", kR},
            {@"l2", @"L2", kL2}, {@"r2", @"R2", kR2}, {@"l3", @"L3", kL3}, {@"r3", @"R3", kR3}, {@"start", @"Start", kStart}, {@"select", @"Select", kSelect}};
  } else if (machine == "md") {
    keys = {{@"a", @"A", kY}, {@"b", @"B", kB}, {@"c", @"C", kA}, {@"x", @"X", kL}, {@"y", @"Y", kX}, {@"z", @"Z", kR},
            {@"start", @"Start", kStart}, {@"mode", @"Mode", kSelect}};
  } else if (machine == "ms" || machine == "gg") {
    keys = {{@"b", @"1", kB}, {@"a", @"2", kA}, {@"start", machine == "ms" ? @"Pause" : @"Start", kStart}};
  } else if (machine == "pce") {
    keys = {{@"a", @"I", kA}, {@"b", @"II", kB}, {@"y", @"III", kY}, {@"x", @"IV", kX}, {@"l1", @"V", kL}, {@"r1", @"VI", kR},
            {@"start", @"Run", kStart}, {@"select", @"Select", kSelect}, {@"l2", @"2/6", kL2}};
  } else if (machine == "arcade") {
    keys = {{@"b", @"1", kB}, {@"a", @"2", kA}, {@"y", @"3", kY}, {@"x", @"4", kX}, {@"l1", @"5", kL}, {@"r1", @"6", kR},
            {@"l2", @"7", kL2}, {@"r2", @"8", kR2}, {@"start", @"Start", kStart}, {@"select", @"Coin", kSelect}};
  } else if (machine == "n64") {  // the core's map with a button for each of the four yellow ones
    keys = {{@"a", @"A", kB}, {@"b", @"B", kY}, {@"z", @"Z", kL2}, {@"l", @"L", kSelect}, {@"r", @"R", kR2}, {@"start", @"Start", kStart},
            {@"cup", @"C▲", kX}, {@"cdown", @"C▼", kA}, {@"cleft", @"C◀", kL}, {@"cright", @"C▶", kR}};
  } else if (machine == "dc") {
    keys = {{@"a", @"A", kB}, {@"b", @"B", kA}, {@"x", @"X", kY}, {@"y", @"Y", kX}, {@"l", @"L", kL2}, {@"r", @"R", kR2}, {@"start", @"Start", kStart}};
  } else if (machine == "saturn") {
    keys = {{@"a", @"A", kB}, {@"b", @"B", kA}, {@"c", @"C", kR}, {@"x", @"X", kY}, {@"y", @"Y", kX}, {@"z", @"Z", kL},
            {@"l", @"L", kL2}, {@"r", @"R", kR2}, {@"start", @"Start", kStart}};
  } else if (machine == "ws") {
    keys = {{@"a", @"A", kA}, {@"b", @"B", kB}, {@"start", @"Start", kStart}, {@"up2", @"Y1", kR2}, {@"right2", @"Y2", kR}, {@"down2", @"Y3", kL2}, {@"left2", @"Y4", kL}};
  } else if (machine == "ngp") {
    keys = {{@"a", @"A", kB}, {@"b", @"B", kA}, {@"start", @"Option", kStart}};
  } else if (machine == "vb") {
    keys = {{@"a", @"A", kA}, {@"b", @"B", kB}, {@"l", @"L", kL}, {@"r", @"R", kR}, {@"start", @"Start", kStart}, {@"select", @"Select", kSelect},
            {@"up2", @"▲", kL2}, {@"down2", @"▼", kL3}, {@"left2", @"◀", kR2}, {@"right2", @"▶", kR3}};
  } else if (machine == "lynx") {
    keys = {{@"a", @"A", kA}, {@"b", @"B", kB}, {@"l", @"Option 1", kL}, {@"r", @"Option 2", kR}, {@"start", @"Pause", kStart}};
  } else if (machine == "a26") {
    keys = {{@"a", @"Fire", kB}, {@"start", @"Reset", kStart}, {@"select", @"Select", kSelect}, {@"l", @"Level A", kL}, {@"r", @"Level B", kL2}};
  } else if (machine == "a78") {
    keys = {{@"a", @"2", kA}, {@"b", @"1", kB}, {@"start", @"Pause", kStart}, {@"select", @"Select", kSelect}, {@"r", @"Reset", kX}};
  } else if (machine == "dos") {
    keys = {{@"a", @"A", kB}, {@"b", @"B", kA}, {@"x", @"X", kY}, {@"y", @"Y", kX}, {@"l1", @"L1", kL}, {@"r1", @"R1", kR},
            {@"l2", @"L2", kL2}, {@"r2", @"R2", kR2}, {@"l3", @"Keys", kL3}, {@"start", @"Start", kStart}, {@"select", @"Select", kSelect}};
  } else if (machine == "scummvm") {
    keys = {{@"a", @"Click", kL}, {@"b", @"Right", kR}, {@"x", @"Skip", kY}, {@"start", @"Menu", kStart}};
  } else {
    keys = {{@"a", @"A", kA}, {@"b", @"B", kB}};
    if (g_machine->four) {
      keys.insert(keys.end(), {{@"x", @"X", kX}, {@"y", @"Y", kY}});
    }
    if (g_machine->shoulders) {
      keys.insert(keys.end(), {{@"l", @"L", kL}, {@"r", @"R", kR}});
    }
    keys.insert(keys.end(), {{@"start", @"Start", kStart}, {@"select", @"Select", kSelect}});
    if (g_machine->sticks) {
      keys.insert(keys.end(), {{@"l2", @"ZL", kL2}, {@"r2", @"ZR", kR2}});
    }
  }
  keys.insert(keys.end(), {{@"up", @"Up", RETRO_DEVICE_ID_JOYPAD_UP}, {@"down", @"Down", RETRO_DEVICE_ID_JOYPAD_DOWN},
                           {@"left", @"Left", RETRO_DEVICE_ID_JOYPAD_LEFT}, {@"right", @"Right", RETRO_DEVICE_ID_JOYPAD_RIGHT}});
  return keys;
}

const std::array<unsigned, 4>* SecondPad() {
  static constexpr std::array<unsigned, 4> kEyes{RETRO_DEVICE_ID_JOYPAD_L2, RETRO_DEVICE_ID_JOYPAD_L3, RETRO_DEVICE_ID_JOYPAD_R2, RETRO_DEVICE_ID_JOYPAD_R3},
      kSwan{RETRO_DEVICE_ID_JOYPAD_R2, RETRO_DEVICE_ID_JOYPAD_L2, RETRO_DEVICE_ID_JOYPAD_L, RETRO_DEVICE_ID_JOYPAD_R},
      kYellow{RETRO_DEVICE_ID_JOYPAD_X, RETRO_DEVICE_ID_JOYPAD_A, RETRO_DEVICE_ID_JOYPAD_L, RETRO_DEVICE_ID_JOYPAD_R};
  const std::string machine = g_machine->id;
  return machine == "vb" ? &kEyes : machine == "ws" ? &kSwan : machine == "n64" ? &kYellow : nullptr;
}

const Key* KeyOf(unsigned id) {
  for (const Key& key : Keys()) {
    if (key.id == id) {
      return &key;
    }
  }
  return nullptr;
}

uint16_t MaskOf(NSString* name) {
  const auto find = [](NSString* wanted) {
    for (const Key& key : Keys()) {
      if ([key.name isEqualToString:wanted]) {
        return Bit(key.id);
      }
    }
    return uint16_t(0);
  };
  if (const uint16_t bit = find(name)) {
    return bit;
  }
  if ([name isEqualToString:@"l1"] || [name isEqualToString:@"r1"]) {
    return find([name substringToIndex:1]);
  }
  return [name isEqualToString:@"l"] || [name isEqualToString:@"r"] ? find([name stringByAppendingString:@"1"]) : uint16_t(0);
}

void Touched(int part, uint16_t mask) {
  static uint16_t parts[2];
  parts[part] = mask;
  g_touched = parts[0] | parts[1];
}

NSString* TriggerKey() {
  const CGSize size = g_window.bounds.size;
  return size.height > size.width ? @"Buttons portrait" : @"Buttons landscape";
}

namespace {

// A skin's name for one of its buttons that is not the console's: ours for the same.
NSString* FunctionOf(NSString* input) {
  static NSDictionary* const names = @{
    @"menu" : @"menu", @"flex" : @"edit", @"quicksave" : @"save", @"quickload" : @"load", @"fastforward" : @"forward",
    @"togglefastforward" : @"forward", @"rewind" : @"rewind", @"reload" : @"restart", @"restart" : @"restart", @"quit" : @"quit",
    @"screenshot" : @"screenshot", @"volume" : @"volume", @"slowmotion" : @"slow", @"toggleanalog" : @"analog", @"keyboard" : @"keyboard",
  };
  return names[input.lowercaseString];
}
}  // namespace
int Sticks() {
  const std::string machine = g_machine->id;
  return machine == "3ds" || machine == "ps1" || machine == "dos" ? 2 : g_machine->sticks ? 1 : 0;
}
namespace {

NSString* StickName(int stick) {
  return !strcmp(g_machine->id, "3ds") ? (stick ? @"C Stick" : @"Circle Pad") : Sticks() < 2 ? @"Stick" : stick ? @"Right Stick" : @"Left Stick";
}

CGRect RectOf(NSDictionary* from) {
  return CGRectMake([from[@"x"] doubleValue], [from[@"y"] doubleValue], [from[@"width"] doubleValue], [from[@"height"] doubleValue]);
}

// A skin's picture (.pdf or .png) in the size it is shown at.
UIImage* Picture(NSString* path, CGSize size, CGFloat scale) {
  if (!path || size.width < 1 || size.height < 1) {
    return nil;
  }
  if (IsDrawn(path)) {
    return DrawnPicture(path, size, scale);
  }
  if (![path.pathExtension.lowercaseString isEqualToString:@"pdf"]) {
    return [UIImage imageWithContentsOfFile:path];
  }
  CGPDFDocumentRef file = CGPDFDocumentCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path]);
  CGPDFPageRef page = file ? CGPDFDocumentGetPage(file, 1) : nullptr;
  if (!page) {
    CGPDFDocumentRelease(file);
    return nil;
  }
  const CGRect box = CGPDFPageGetBoxRect(page, kCGPDFCropBox);
  UIGraphicsImageRendererFormat* format = [UIGraphicsImageRendererFormat new];
  format.scale = scale;
  UIImage* image = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format]
      imageWithActions:^(UIGraphicsImageRendererContext* context) {
        CGContextRef to = context.CGContext;
        CGContextTranslateCTM(to, 0, size.height);
        CGContextScaleCTM(to, size.width / box.size.width, -size.height / box.size.height);
        CGContextTranslateCTM(to, -box.origin.x, -box.origin.y);
        CGContextDrawPDFPage(to, page);
      }];
  CGPDFDocumentRelease(file);
  return image;
}

// A stick on the screen, pushed as far as the touch is from its middle; `radius` is all the way.
CGPoint Push(int stick, CGPoint by, CGFloat radius) {
  const CGFloat far = std::hypot(by.x, by.y), most = MAX(1, radius);
  if (far > most) {
    by = CGPointMake(by.x * most / far, by.y * most / far);
  }
  g_pushed[size_t(stick) * 2] = int16_t(by.x / most * 32767);
  g_pushed[size_t(stick) * 2 + 1] = int16_t(by.y / most * 32767);
  return by;
}

CGRect Fit(CGSize shape, CGRect in) {
  const CGFloat scale = MIN(in.size.width / shape.width, in.size.height / shape.height);
  const CGSize size = CGSizeMake(shape.width * scale, shape.height * scale);
  return CGRectMake(CGRectGetMidX(in) - size.width / 2, CGRectGetMidY(in) - size.height / 2, size.width, size.height);
}

}  // namespace
}  // namespace xr

#pragma mark - Skins

@implementation RetroSkinLayout
@end

NSString* SkinSettingKey(RetroSkinLayout* layout) {
  return [NSString stringWithFormat:@"Moved %@ %@", layout.key, layout.name];
}

@implementation RetroSkin

+ (NSString*)own {
  return Folder(Folder(g_documents, @"Skins"), @(g_machine->id));
}

+ (RetroSkin*)at:(NSString*)folder key:(NSString*)key {
  NSData* data = [NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:@"info.json"]];
  NSDictionary* info = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
  if (![info isKindOfClass:NSDictionary.class]) {
    return nil;
  }
  RetroSkin* skin = [RetroSkin new];
  skin.key = key;
  skin.folder = folder;
  skin.title = info[@"name"] ?: folder.lastPathComponent;
  return skin;
}

+ (NSArray<RetroSkin*>*)all {
  NSMutableArray* found = [NSMutableArray array];
  for (const SkinStyle& style : kSkinStyles) {
    RetroSkin* skin = [RetroSkin new];
    skin.key = @(style.id);
    skin.folder = [@"xenith:" stringByAppendingString:skin.key];
    skin.title = style.title;
    skin.detail = style.detail;
    skin.flex = YES;
    [found addObject:skin];
  }
  for (NSString* name in [[NSFileManager.defaultManager contentsOfDirectoryAtPath:self.own error:nil]
           sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
    if (RetroSkin* skin = [self at:[self.own stringByAppendingPathComponent:name] key:[@"*" stringByAppendingString:name]]) {
      [found addObject:skin];
    }
  }
  return found;
}

+ (RetroSkin*)chosen {
  NSString* key = Setting(@"Skin");
  NSArray<RetroSkin*>* all = self.all;
  for (RetroSkin* skin in all) {
    if ([skin.key isEqualToString:key]) {
      return skin;
    }
  }
  // Chosen in a version that had Manic's skins.
  return [@[ @"standard", @"flex" ] containsObject:key] ? all.firstObject : nil;
}

+ (NSString*)addFile:(NSURL*)file {
  NSString* name = file.lastPathComponent.stringByDeletingPathExtension;
  NSString* to = [self.own stringByAppendingPathComponent:name];
  NSString* aside = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
  NSFileManager* files = NSFileManager.defaultManager;
  NSString* problem = nil;
  if (!UnpackAll(file, aside)) {
    problem = @"This file is not a skin.";
  } else {
    NSString* root = nil;  // where the info.json is: some skins have a folder around it
    for (NSString* each in [files enumeratorAtPath:aside]) {
      if ([each.lastPathComponent isEqualToString:@"info.json"] && ![each hasPrefix:@"__MACOSX"] &&
          (!root || each.pathComponents.count < root.pathComponents.count)) {
        root = each;
      }
    }
    NSString* from = root ? [aside stringByAppendingPathComponent:root].stringByDeletingLastPathComponent : nil;
    NSData* data = from ? [NSData dataWithContentsOfFile:[from stringByAppendingPathComponent:@"info.json"]] : nil;
    NSDictionary* info = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSString* kind = [info isKindOfClass:NSDictionary.class] ? [info[@"gameTypeIdentifier"] pathExtension] : nil;
    const bool boy = strncmp(g_machine->id, "gb", 2) == 0 && strcmp(g_machine->id, "gba") != 0;
    if (!kind) {
      problem = @"This file is not a skin.";
    } else if (![kind isEqualToString:@(g_machine->id)] && !([kind isEqualToString:@"ds"] && strcmp(g_machine->id, "nds") == 0) && !(boy && ([kind isEqualToString:@"gb"] || [kind isEqualToString:@"gbc"]))) {
      problem = [NSString stringWithFormat:@"This skin is for another console (%@).", kind];
    } else {
      [files removeItemAtPath:to error:nil];  // the same skin again
      NSError* error = nil;
      if (![files moveItemAtPath:from toPath:to error:&error]) {
        problem = error.localizedDescription;
      }
    }
  }
  [files removeItemAtPath:aside error:nil];
  return problem;
}

- (RetroSkinLayout*)layoutFor:(CGSize)size {
  const bool drawn = IsDrawn(_folder);
  NSData* data = drawn ? nil : [NSData dataWithContentsOfFile:[_folder stringByAppendingPathComponent:@"info.json"]];
  NSDictionary* info = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
  NSString* name = size.height > size.width ? @"portrait" : @"landscape";
  // The one that fills the most of this screen.
  NSDictionary* best = nil;
  if (drawn) {
    RetroSkinLayout* named = [RetroSkinLayout new];
    named.name = name;
    named.key = _key;
    best = DrawnSkin(_folder, size, g_window.safeAreaInsets, Setting(SkinSettingKey(named)));
  }
  CGFloat most = drawn ? CGFLOAT_MAX : 0;
  for (NSString* device in @[ @"ipad", @"iphone" ]) {
    for (NSString* kind in @[ @"standard", @"edgeToEdge", @"duo" ]) {
      NSDictionary* each = info[@"representations"][device][kind][name];
      const CGSize shape = CGSizeMake([each[@"mappingSize"][@"width"] doubleValue], [each[@"mappingSize"][@"height"] doubleValue]);
      if (!each || shape.width <= 0 || shape.height <= 0) {
        continue;
      }
      const CGRect fit = Fit(shape, CGRectMake(0, 0, size.width, size.height));
      if (fit.size.width * fit.size.height > most * 1.001) {
        most = fit.size.width * fit.size.height;
        best = each;
      }
    }
  }
  if (!best) {
    return nil;
  }
  RetroSkinLayout* layout = [RetroSkinLayout new];
  layout.size = CGSizeMake([best[@"mappingSize"][@"width"] doubleValue], [best[@"mappingSize"][@"height"] doubleValue]);
  layout.name = name;
  layout.key = _key;
  layout.flex = _flex;
  const auto file = [self](NSDictionary* assets) -> NSString* {
    for (NSString* kind in @[ @"resizable", @"large", @"medium", @"small", @"normal" ]) {
      if (NSString* found = assets[kind]; [found isKindOfClass:NSString.class] && found.length) {
        return [self->_folder stringByAppendingPathComponent:found];
      }
    }
    return nil;
  };
  layout.background = file(best[@"assets"]);
  NSDictionary* screen = [best[@"screens"] firstObject][@"outputFrame"] ?: best[@"gameScreenFrame"];
  layout.screen = screen ? RectOf(screen) : CGRectNull;
  NSArray* screens = best[@"screens"];
  layout.lower = g_machine->twin && screens.count > 1 && screens[1][@"outputFrame"] ? RectOf(screens[1][@"outputFrame"]) : CGRectNull;
  NSDictionary* moved = Setting(SkinSettingKey(layout));
  if (NSString* own = moved[@"background"]) {
    NSString* path = [[RetroSkin.own stringByDeletingLastPathComponent] stringByAppendingPathComponent:own];
    if ([NSFileManager.defaultManager fileExistsAtPath:path]) {
      layout.background = path;
      layout.wallpaper = YES;
    }
  }
  if (moved[@"screen"]) {
    layout.screen = CGRectFromString(moved[@"screen"]);
  }
  if (moved[@"lower"] && g_machine->twin) {
    layout.lower = CGRectFromString(moved[@"lower"]);
  }
  NSDictionary* edges = best[@"extendedEdges"];
  NSMutableArray* items = [NSMutableArray array];
  int index = 0;
  for (NSDictionary* item in best[@"items"]) {
    NSString* number = @(index++).stringValue;
    if (!item[@"frame"] || !item[@"inputs"]) {
      continue;
    }
    NSDictionary* own = moved[number];
    if ([own[@"hidden"] boolValue]) {
      continue;
    }
    const CGRect frame = own[@"frame"] ? CGRectFromString(own[@"frame"]) : RectOf(item[@"frame"]);
    const auto edge = [&](NSString* side) { return [item[@"extendedEdges"][side] ?: edges[side] doubleValue]; };
    const CGRect reach = CGRectMake(frame.origin.x - edge(@"left"), frame.origin.y - edge(@"top"),
                                    frame.size.width + edge(@"left") + edge(@"right"), frame.size.height + edge(@"top") + edge(@"bottom"));
    NSMutableDictionary* each = [@{@"number" : number, @"frame" : [NSValue valueWithCGRect:frame],
                                   @"reach" : [NSValue valueWithCGRect:reach], @"opacity" : own[@"opacity"] ?: @1} mutableCopy];
    if ([item[@"inputs"] isKindOfClass:NSDictionary.class]) {
      NSString* up = item[@"inputs"][@"up"];
      if (!up) {
        continue;  // a touch screen's
      }
      const bool left = [up isEqualToString:@"leftThumbstickUp"], right = [up isEqualToString:@"rightThumbstickUp"];
      if (left || right) {
        each[@"stick"] = @(right ? 1 : 0);
        if (NSString* name = item[@"thumbstick"][@"name"]) {  // the frame is how far it moves, this what is seen
          each[@"knob"] = [_folder stringByAppendingPathComponent:name];
          each[@"knobSize"] = [NSValue valueWithCGSize:CGSizeMake([item[@"thumbstick"][@"width"] doubleValue], [item[@"thumbstick"][@"height"] doubleValue])];
        }
      } else {
        each[@"pad"] = @YES;
      }
    } else {
      each[@"keys"] = item[@"inputs"];
    }
    if ([item[@"asset"] isKindOfClass:NSDictionary.class]) {
      each[@"picture"] = file(item[@"asset"]);
    }
    [items addObject:each];
  }
  layout.items = items;
  return layout;
}

- (UIImage*)previewOf:(CGSize)size {
  RetroSkinLayout* layout = [self layoutFor:size];
  if (!layout) {
    return nil;
  }
  const CGFloat scale = 260 / MAX(layout.size.width, layout.size.height);
  const CGSize small = CGSizeMake(layout.size.width * scale, layout.size.height * scale);
  UIImage* background = Picture(layout.background, small, 2);
  return [[[UIGraphicsImageRenderer alloc] initWithSize:small] imageWithActions:^(UIGraphicsImageRendererContext* context) {
    [UIColor.blackColor setFill];
    [context fillRect:CGRectMake(0, 0, small.width, small.height)];
    [background drawInRect:CGRectMake(0, 0, small.width, small.height)];
    for (NSDictionary* item in layout.items) {
      const CGRect frame = CGRectApplyAffineTransform([item[@"frame"] CGRectValue], CGAffineTransformMakeScale(scale, scale));
      CGRect part = frame;
      if (item[@"knobSize"]) {
        const CGSize knob = [item[@"knobSize"] CGSizeValue];
        part = CGRectInset(frame, (frame.size.width - knob.width * scale) / 2, (frame.size.height - knob.height * scale) / 2);
      }
      [Picture(item[@"picture"] ?: item[@"knob"], part.size, 2) drawInRect:part];
    }
  }];
}
@end

#pragma mark - A skin on the screen

@implementation RetroSkinPad {
  UIImageView* _background;
  NSMutableArray<UIImageView*>* _pictures;  // one for each item
  NSMapTable<UITouch*, NSNumber*>* _sticks;  // the touches that hold one, wherever they went: its item
  NSMutableSet<UITouch*>* _touches;
  uint16_t _mask;
  NSSet<NSString*>* _held;  // functions
  CGSize _laid;
}

- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  self.multipleTouchEnabled = YES;
  _touches = [NSMutableSet set];
  _open = CGRectNull;
  _sticks = [NSMapTable strongToStrongObjectsMapTable];
  _pictures = [NSMutableArray array];
  _held = [NSSet set];
  _background = [UIImageView new];
  [self addSubview:_background];
  return self;
}

- (UIView*)view {
  return self;
}

- (void)setLayout:(RetroSkinLayout*)layout {
  [self letGo];  // with the pictures that are still there
  _layout = layout;
  _laid = CGSizeZero;
  [self place];
}

- (CGRect)frameOfSkin {
  return Fit(_layout.size, self.bounds);
}

- (CGFloat)scale {
  return self.frameOfSkin.size.width / _layout.size.width;
}

- (CGRect)on:(CGRect)frame {
  const CGFloat scale = self.scale;
  const CGPoint from = self.frameOfSkin.origin;
  return CGRectMake(from.x + frame.origin.x * scale, from.y + frame.origin.y * scale, frame.size.width * scale, frame.size.height * scale);
}

- (CGRect)lower {
  return CGRectIsNull(_layout.lower) ? CGRectNull : [self on:_layout.lower];
}

- (UIView*)hitTest:(CGPoint)point withEvent:(UIEvent*)event {
  UIView* hit = [super hitTest:point withEvent:event];
  if (hit && CGRectContainsPoint(_open, point)) {
    for (NSDictionary* item in _layout.items) {
      if (CGRectContainsPoint([self on:[item[@"frame"] CGRectValue]], point)) {
        return hit;
      }
    }
    return nil;  // the pen's
  }
  return hit;
}

- (CGRect)picture {
  if (!CGRectIsNull(_layout.screen)) {
    return [self on:_layout.screen];
  }
  // A skin that names no screen: all that is above its controls.
  CGFloat top = CGRectGetMaxY(self.bounds);
  for (NSDictionary* item in _layout.items) {
    top = MIN(top, [self on:[item[@"frame"] CGRectValue]].origin.y);
  }
  const CGRect safe = UIEdgeInsetsInsetRect(self.bounds, self.safeAreaInsets);
  return self.bounds.size.height > self.bounds.size.width && top > safe.origin.y + 100
             ? CGRectMake(safe.origin.x, safe.origin.y, safe.size.width, top - safe.origin.y) : safe;
}

- (void)layoutSubviews {
  [super layoutSubviews];
  [self place];
}

- (void)place {
  if (!_layout || CGSizeEqualToSize(_laid, self.bounds.size) || self.bounds.size.width < 1) {
    return;
  }
  _laid = self.bounds.size;
  const CGFloat scale = self.traitCollection.displayScale;
  const CGRect skin = self.frameOfSkin;
  const bool own = _layout.wallpaper;
  _background.frame = own ? self.bounds : skin;
  _background.contentMode = own ? UIViewContentModeScaleAspectFill : UIViewContentModeScaleToFill;
  _background.clipsToBounds = YES;
  _background.image = Picture(_layout.background, skin.size, scale);
  // The picture is behind the skin: where the art is not open there, it is cut open.
  CGMutablePathRef holes = nullptr;
  for (const CGRect screen : {self.picture, self.lower}) {
    const CGRect hole = CGRectIsNull(screen) ? CGRectZero : [self convertRect:screen toView:_background];
    if ([self closedAt:hole]) {
      holes = holes ?: CGPathCreateMutable();
      CGPathAddRect(holes, nullptr, hole);
    }
  }
  CAShapeLayer* mask = nil;
  if (holes) {  // all but them; they may lie over each other
    CGPathRef all = CGPathCreateWithRect(_background.bounds, nullptr);
    CGPathRef left = CGPathCreateCopyBySubtractingPath(all, holes, false);
    mask = [CAShapeLayer layer];
    mask.path = left;
    CGPathRelease(left);
    CGPathRelease(all);
    CGPathRelease(holes);
  }
  _background.layer.mask = mask;
  for (UIView* view in _pictures) {
    [view removeFromSuperview];
  }
  [_pictures removeAllObjects];
  for (NSDictionary* item in _layout.items) {
    CGRect frame = [self on:[item[@"frame"] CGRectValue]];
    if (item[@"knob"]) {
      const CGSize knob = [item[@"knobSize"] CGSizeValue];
      const CGFloat wide = knob.width > 0 ? knob.width * self.scale : frame.size.width, tall = knob.height > 0 ? knob.height * self.scale : frame.size.height;
      frame = CGRectMake(CGRectGetMidX(frame) - wide / 2, CGRectGetMidY(frame) - tall / 2, wide, tall);
    }
    UIImageView* view = [[UIImageView alloc] initWithFrame:frame];
    view.image = Picture(item[@"picture"] ?: item[@"knob"], frame.size, scale);
    view.alpha = [item[@"opacity"] doubleValue];
    view.isAccessibilityElement = YES;
    view.accessibilityTraits = UIAccessibilityTraitButton;
    view.accessibilityLabel = item[@"stick"] ? StickName([item[@"stick"] intValue]) : item[@"pad"] ? @"Directions" : [NSString stringWithFormat:@"Skin %@", [item[@"keys"] componentsJoinedByString:@" "]];
    [self addSubview:view];
    [_pictures addObject:view];
  }
}

- (void)holdSticks:(NSSet<UITouch*>*)touches {
  for (UITouch* touch in touches) {
    const CGPoint at = [touch locationInView:self];
    [_layout.items enumerateObjectsUsingBlock:^(NSDictionary* item, NSUInteger i, BOOL* stop) {
      if (item[@"stick"] && CGRectContainsPoint(CGRectInset([self on:[item[@"frame"] CGRectValue]], -8, -8), at)) {
        [self->_sticks setObject:@(i) forKey:touch];
        *stop = YES;
      }
    }];
  }
}

- (bool)closedAt:(CGRect)screen {
  CGImageRef image = _background.image.CGImage;
  if (!image || CGRectIsEmpty(screen)) {
    return false;
  }
  uint8_t pixel[4] = {};
  CGColorSpaceRef colors = CGColorSpaceCreateDeviceRGB();
  CGContextRef one = CGBitmapContextCreate(pixel, 1, 1, 8, 4, colors, uint32_t(kCGImageAlphaPremultipliedLast));
  const CGSize size = _background.bounds.size;
  CGContextDrawImage(one, CGRectMake(-CGRectGetMidX(screen), CGRectGetMidY(screen) - size.height, size.width, size.height), image);
  CGContextRelease(one);
  CGColorSpaceRelease(colors);
  return pixel[3] > 127;
}

- (void)read {
  uint16_t mask = 0;
  NSMutableSet* held = [NSMutableSet set];
  NSMutableIndexSet* pressed = [NSMutableIndexSet indexSet];
  std::array<CGPoint, 2> pushed{};
  g_pushed = {};
  for (UITouch* touch in _touches) {
    const CGPoint at = [touch locationInView:self];
    if (NSNumber* held_stick = [_sticks objectForKey:touch]; held_stick && held_stick.unsignedIntegerValue < _layout.items.count) {
      NSDictionary* item = _layout.items[held_stick.unsignedIntegerValue];
      const CGRect frame = [self on:[item[@"frame"] CGRectValue]];
      const int stick = [item[@"stick"] intValue];
      pushed[size_t(stick)] = Push(stick, CGPointMake(at.x - CGRectGetMidX(frame), at.y - CGRectGetMidY(frame)), MAX(30, frame.size.width * 0.5));
      continue;
    }
    NSUInteger index = 0;
    for (NSDictionary* item in _layout.items) {
      const NSUInteger number = index++;
      if (item[@"stick"]) {
        continue;
      }
      const CGRect reach = CGRectInset([self on:[item[@"reach"] CGRectValue]], -6, -6);
      if (!CGRectContainsPoint(reach, at)) {
        continue;
      }
      [pressed addIndex:number];
      if (item[@"pad"]) {
        const double x = (at.x - CGRectGetMidX(reach)) / (reach.size.width / 2), y = (at.y - CGRectGetMidY(reach)) / (reach.size.height / 2);
        const double far = std::hypot(x, y), slant = 0.3827;  // eight directions; sin 22.5°
        if (far > 0.15) {
          mask |= x / far > slant ? Bit(RETRO_DEVICE_ID_JOYPAD_RIGHT) : x / far < -slant ? Bit(RETRO_DEVICE_ID_JOYPAD_LEFT) : 0;
          mask |= y / far > slant ? Bit(RETRO_DEVICE_ID_JOYPAD_DOWN) : y / far < -slant ? Bit(RETRO_DEVICE_ID_JOYPAD_UP) : 0;
        }
        continue;
      }
      for (NSString* key in item[@"keys"]) {
        const uint16_t bit = MaskOf(key);
        mask |= bit;
        if (NSString* function = bit ? nil : FunctionOf(key)) {
          [held addObject:function];
        }
      }
    }
  }
  [_pictures enumerateObjectsUsingBlock:^(UIImageView* view, NSUInteger i, BOOL*) {
    const bool down = [pressed containsIndex:i];
    if (NSNumber* stick = self->_layout.items[i][@"stick"]) {
      const CGPoint by = pushed[stick.unsignedIntegerValue];
      view.transform = CGAffineTransformMakeTranslation(by.x * 0.6, by.y * 0.6);
      return;
    }
    view.transform = down ? CGAffineTransformMakeScale(0.94, 0.94) : CGAffineTransformIdentity;
    view.alpha = [self->_layout.items[i][@"opacity"] doubleValue] * (down ? 0.75 : 1);
  }];
  if (mask & ~_mask) {
    Haptic();
  }
  if (mask != _mask) {
    _mask = mask;
    Touched(0, mask);
  }
  NSSet* before = _held;
  _held = held;
  for (NSString* name in before) {
    if (Holds(name) && ![held containsObject:name]) {
      Hold(name, false);
    }
  }
  for (NSString* name in held) {
    if (![before containsObject:name]) {
      Haptic();
      Holds(name) ? Hold(name, true) : Perform(name);
    }
  }
}

- (void)letGo {
  [_touches removeAllObjects];
  [_sticks removeAllObjects];
  [self read];
}
- (void)touchesBegan:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  [_touches unionSet:touches];
  [self holdSticks:touches];
  [self read];
}
- (void)touchesMoved:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  [self read];
}
- (void)touchesEnded:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  [_touches minusSet:touches];
  for (UITouch* touch in touches) {
    [_sticks removeObjectForKey:touch];
  }
  [self read];
}
- (void)touchesCancelled:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  [self touchesEnded:touches withEvent:event];
}
@end

#pragma mark - Xenith's own controls

static bool Flat(unsigned id) { return id == RETRO_DEVICE_ID_JOYPAD_START || id == RETRO_DEVICE_ID_JOYPAD_SELECT; }

struct TouchButton {
  unsigned id;
  UILabel* view;
  CGFloat reach;  // how far from its middle a touch counts
};

@implementation RetroTouchPad {
  std::vector<TouchButton> _buttons;
  UIView* _cross;
  UIImageView* _arrows[4];
  UIView *_wells[2], *_knobs[2];  // the sticks
  NSMapTable<UITouch*, NSNumber*>* _sticks;
  NSMutableSet<UITouch*>* _touches;
  uint16_t _mask;
  int _wells_there;  // sticks the console has
}

- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  self.multipleTouchEnabled = YES;
  _touches = [NSMutableSet set];
  _cross = [UIView new];
  _cross.backgroundColor = [UIColor colorWithWhite:0.18 alpha:0.5];
  _cross.layer.borderWidth = 1;
  _cross.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.25].CGColor;
  _cross.userInteractionEnabled = NO;
  _cross.isAccessibilityElement = YES;
  _cross.accessibilityLabel = @"Directions";
  [self addSubview:_cross];
  NSArray<NSString*>* symbols = @[ @"chevron.up", @"chevron.down", @"chevron.left", @"chevron.right" ];
  for (int i = 0; i < 4; ++i) {
    _arrows[i] = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbols[NSUInteger(i)]]];
    _arrows[i].contentMode = UIViewContentModeCenter;
    _arrows[i].preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:22 weight:UIImageSymbolWeightBold];
    [_cross addSubview:_arrows[i]];
  }
  _open = CGRectNull;
  _sticks = [NSMapTable strongToStrongObjectsMapTable];
  _wells_there = Sticks();
  for (int i = 0; i < _wells_there; ++i) {
    for (UIView* __strong* each : {&_wells[i], &_knobs[i]}) {
      const bool knob = each == &_knobs[i];
      *each = [UIView new];
      (*each).backgroundColor = [UIColor colorWithWhite:knob ? 0.75 : 0.18 alpha:knob ? 0.55 : 0.5];
      (*each).layer.borderWidth = 1;
      (*each).layer.borderColor = [UIColor colorWithWhite:1 alpha:0.3].CGColor;
      (*each).userInteractionEnabled = NO;
      [self addSubview:*each];
    }
    _wells[i].isAccessibilityElement = YES;
    _wells[i].accessibilityLabel = StickName(i);
  }
  for (const Key& key : Keys()) {
    if (!Direction(key.id)) {
      [self add:Flat(key.id) ? key.title.uppercaseString : key.title id:key.id];
    }
  }
  [self show];
  return self;
}

- (void)add:(NSString*)title id:(unsigned)button {
  UILabel* label = [UILabel new];
  label.text = title;
  label.textAlignment = NSTextAlignmentCenter;
  label.font = [UIFont systemFontOfSize:title.length > 1 ? 12 : 24 weight:UIFontWeightBold];
  label.clipsToBounds = YES;
  label.layer.borderWidth = 1;
  label.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.3].CGColor;
  label.accessibilityTraits = UIAccessibilityTraitButton;
  [self addSubview:label];
  _buttons.push_back({button, label, 0});
}

- (void)place:(unsigned)which at:(CGPoint)middle size:(CGSize)size reach:(CGFloat)reach {
  for (TouchButton& button : _buttons) {
    if (button.id == which) {
      button.view.frame = CGRectMake(middle.x - size.width / 2, middle.y - size.height / 2, size.width, size.height);
      button.view.layer.cornerRadius = MIN(size.width, size.height) / 2;
      button.reach = reach;
    }
  }
}

- (void)setRoom:(CGRect)room {
  _room = room;
  [self setNeedsLayout];
}

- (UIView*)hitTest:(CGPoint)point withEvent:(UIEvent*)event {
  UIView* hit = [super hitTest:point withEvent:event];
  if (!hit || !CGRectContainsPoint(_open, point)) {
    return hit;
  }
  for (const TouchButton& button : _buttons) {
    if (CGRectContainsPoint(button.view.frame, point)) {
      return hit;
    }
  }
  for (UIView* each : {_cross, _wells[0], _wells[1]}) {
    if (each && std::hypot(point.x - each.center.x, point.y - each.center.y) < each.bounds.size.width / 2) {
      return hit;
    }
  }
  return nil;  // the pen's
}

- (void)round:(UIView*)view at:(CGPoint)middle size:(CGFloat)size {
  view.transform = CGAffineTransformIdentity;
  view.frame = CGRectMake(middle.x - size / 2, middle.y - size / 2, size, size);
  view.layer.cornerRadius = size / 2;
}

// Four buttons as directions around a point.
- (void)placeSecondAt:(CGPoint)middle size:(CGFloat)size {
  const std::array<unsigned, 4>& four = *SecondPad();
  const CGFloat each = size * 0.38, apart = size * 0.34;
  const CGPoint by[4] = {{0, -apart}, {0, apart}, {-apart, 0}, {apart, 0}};
  for (size_t i = 0; i < 4; ++i) {
    [self place:four[i] at:CGPointMake(middle.x + by[i].x, middle.y + by[i].y) size:CGSizeMake(each, each) reach:each * 0.66];
  }
}

// With sticks: the circle pad above the directions, the C stick below the buttons, as on the 3DS.
- (void)layoutWithSticks {
  const CGFloat width = _room.size.width, height = _room.size.height;
  const CGFloat big = MIN(MIN(width * 0.34, height * 0.36), 136), small = MIN(big * 0.86, 112), side = 12;
  const CGFloat top = _upright ? MIN(CGRectGetMinY(_room) + 92, CGRectGetMaxY(_room) - big - small - 14) : CGRectGetMaxY(_room) - big - small - 22;
  const CGFloat left = CGRectGetMinX(_room) + side + big / 2, right = CGRectGetMaxX(_room) - side - big / 2;
  const CGFloat first = top + big / 2, second = top + big + 8 + small / 2;
  [self round:_wells[0] at:CGPointMake(left, first) size:big];
  [self round:_knobs[0] at:CGPointMake(left, first) size:big * 0.5];
  [self round:_cross at:CGPointMake(left, second) size:small];
  [self round:_wells[1] at:CGPointMake(right, second) size:small * 0.72];
  [self round:_knobs[1] at:CGPointMake(right, second) size:small * 0.4];
  const CGFloat third = small / 3;
  const CGPoint middles[4] = {{small / 2, third / 2}, {small / 2, small - third / 2}, {third / 2, small / 2}, {small - third / 2, small / 2}};
  for (int i = 0; i < 4; ++i) {
    _arrows[i].frame = CGRectMake(middles[i].x - third / 2, middles[i].y - third / 2, third, third);
  }
  const CGFloat face = big * 0.37, apart = big * 0.34, reach = face * 0.68;
  const CGSize round = CGSizeMake(face, face), flat = CGSizeMake(72, 32), shoulder = CGSizeMake(58, 36);
  const CGFloat above = top - 26, low = CGRectGetMaxY(_room) - 22;
  if (!strcmp(g_machine->id, "n64")) {
    const CGSize large = CGSizeMake(big * 0.42, big * 0.42);
    [self place:RETRO_DEVICE_ID_JOYPAD_Y at:CGPointMake(right - big * 0.24, first - big * 0.16) size:large reach:big * 0.27];
    [self place:RETRO_DEVICE_ID_JOYPAD_B at:CGPointMake(right + big * 0.22, first + big * 0.16) size:large reach:big * 0.27];
    [self placeSecondAt:CGPointMake(right, second) size:small];
    [self place:RETRO_DEVICE_ID_JOYPAD_SELECT at:CGPointMake(left - big / 2 + 29, above) size:shoulder reach:32];
    [self place:RETRO_DEVICE_ID_JOYPAD_L2 at:CGPointMake(left - big / 2 + 95, above) size:shoulder reach:32];
    [self place:RETRO_DEVICE_ID_JOYPAD_R2 at:CGPointMake(right + big / 2 - 29, above) size:shoulder reach:32];
    [self place:RETRO_DEVICE_ID_JOYPAD_START at:CGPointMake(CGRectGetMidX(_room), low) size:flat reach:36];
    return;
  }
  [self place:RETRO_DEVICE_ID_JOYPAD_A at:CGPointMake(right + apart, first) size:round reach:reach];
  [self place:RETRO_DEVICE_ID_JOYPAD_B at:CGPointMake(right, first + apart) size:round reach:reach];
  [self place:RETRO_DEVICE_ID_JOYPAD_X at:CGPointMake(right, first - apart) size:round reach:reach];
  [self place:RETRO_DEVICE_ID_JOYPAD_Y at:CGPointMake(right - apart, first) size:round reach:reach];
  const CGFloat inner = KeyOf(RETRO_DEVICE_ID_JOYPAD_L) ? 95 : 29;  // the triggers, where there is nothing before them
  [self place:RETRO_DEVICE_ID_JOYPAD_L at:CGPointMake(left - big / 2 + 29, above) size:shoulder reach:32];
  [self place:RETRO_DEVICE_ID_JOYPAD_L2 at:CGPointMake(left - big / 2 + inner, above) size:shoulder reach:32];
  [self place:RETRO_DEVICE_ID_JOYPAD_R at:CGPointMake(right + big / 2 - 29, above) size:shoulder reach:32];
  [self place:RETRO_DEVICE_ID_JOYPAD_R2 at:CGPointMake(right + big / 2 - inner, above) size:shoulder reach:32];
  const CGFloat from = _upright ? CGRectGetMidX(_room) - 40 : left + big / 2 + 44, to = _upright ? CGRectGetMidX(_room) + 40 : right - big / 2 - 44;
  [self place:RETRO_DEVICE_ID_JOYPAD_SELECT at:CGPointMake(from, low) size:flat reach:36];
  [self place:RETRO_DEVICE_ID_JOYPAD_START at:CGPointMake(to, low) size:flat reach:36];
  // Pressing a stick: a small button beside it, on the inner side.
  const CGSize press = CGSizeMake(38, 30);
  if (!g_machine->desk) {  // there it is DOSBox's own keyboard; ours is in the menu
    [self place:RETRO_DEVICE_ID_JOYPAD_L3 at:CGPointMake(left + small / 2 + 22, second) size:press reach:26];
  }
  [self place:RETRO_DEVICE_ID_JOYPAD_R3 at:CGPointMake(right - small * 0.36 - 26, second) size:press reach:26];
}

// Two rows of three under the right thumb: Mega Drive, PC Engine, arcade. From the left, the upper row first.
- (const std::array<unsigned, 6>*)six {
  static const std::array<unsigned, 6> kDrive{RETRO_DEVICE_ID_JOYPAD_L, RETRO_DEVICE_ID_JOYPAD_X, RETRO_DEVICE_ID_JOYPAD_R,
                                              RETRO_DEVICE_ID_JOYPAD_Y, RETRO_DEVICE_ID_JOYPAD_B, RETRO_DEVICE_ID_JOYPAD_A};
  static const std::array<unsigned, 6> kEngine{RETRO_DEVICE_ID_JOYPAD_X, RETRO_DEVICE_ID_JOYPAD_L, RETRO_DEVICE_ID_JOYPAD_R,
                                               RETRO_DEVICE_ID_JOYPAD_Y, RETRO_DEVICE_ID_JOYPAD_B, RETRO_DEVICE_ID_JOYPAD_A};
  static const std::array<unsigned, 6> kArcade{RETRO_DEVICE_ID_JOYPAD_Y, RETRO_DEVICE_ID_JOYPAD_X, RETRO_DEVICE_ID_JOYPAD_L,
                                               RETRO_DEVICE_ID_JOYPAD_B, RETRO_DEVICE_ID_JOYPAD_A, RETRO_DEVICE_ID_JOYPAD_R};
  const std::string machine = g_run->machine->id;
  static const std::array<unsigned, 6> kSaturn{RETRO_DEVICE_ID_JOYPAD_Y, RETRO_DEVICE_ID_JOYPAD_X, RETRO_DEVICE_ID_JOYPAD_L,
                                               RETRO_DEVICE_ID_JOYPAD_B, RETRO_DEVICE_ID_JOYPAD_A, RETRO_DEVICE_ID_JOYPAD_R};
  return machine == "saturn" ? &kSaturn : machine == "md" ? &kDrive : machine == "pce" ? &kEngine : machine == "arcade" ? &kArcade : nullptr;
}

- (void)layoutSubviews {
  [super layoutSubviews];
  const CGFloat width = _room.size.width, height = _room.size.height;
  if (width <= 0 || height <= 0) {
    return;
  }
  const Machine& machine = *g_run->machine;
  if (_wells_there) {
    [self layoutWithSticks];
    return;
  }
  const bool second = SecondPad() != nullptr;
  // Both thumbs at the same height: the middle of the room when upright, low when lying.
  const CGFloat cross = MIN(MIN(width * (second ? 0.34 : 0.42), height * 0.5), _upright ? 176 : 156);
  const CGFloat side = _upright ? MIN(MAX(10, (width / 2 - cross) / 2), 40) : 14;
  const CGFloat line = _upright ? CGRectGetMinY(_room) + height * 0.46 : CGRectGetMaxY(_room) - cross / 2 - 26;
  _cross.frame = CGRectMake(CGRectGetMinX(_room) + side, line - cross / 2, cross, cross);
  _cross.layer.cornerRadius = cross / 2;
  const CGFloat third = cross / 3;
  const CGPoint middles[4] = {{cross / 2, third / 2}, {cross / 2, cross - third / 2}, {third / 2, cross / 2}, {cross - third / 2, cross / 2}};
  for (int i = 0; i < 4; ++i) {
    _arrows[i].frame = CGRectMake(middles[i].x - third / 2, middles[i].y - third / 2, third, third);
  }
  const CGPoint right = CGPointMake(CGRectGetMaxX(_room) - side - cross / 2, line);
  const CGFloat face = cross * (machine.four ? 0.37 : 0.43), apart = cross * (machine.four ? 0.34 : 0.27);
  const CGSize round = CGSizeMake(face, face);
  const CGFloat reach = face * 0.68;
  const std::array<unsigned, 6>* six = self.six;
  if (six) {
    const CGFloat each = MIN(cross * 0.36, 58), step = each * 1.12;
    for (size_t i = 0; i < 6; ++i) {  // rising to the right, as a thumb moves
      const CGFloat x = right.x + (CGFloat(i % 3) - 1) * step, y = right.y + (i < 3 ? -0.56 : 0.56) * step - (CGFloat(i % 3) - 1) * step * 0.16;
      [self place:(*six)[i] at:CGPointMake(x, y) size:CGSizeMake(each, each) reach:each * 0.62];
    }
  } else if (second) {  // the buttons between the two sets of directions, or beside the right one
    [self placeSecondAt:right size:cross];
    const CGFloat each = MIN(50, cross * 0.38);
    const CGPoint middle = _upright ? CGPointMake(CGRectGetMidX(_room), line + cross * 0.5 + each * 0.45) : CGPointMake(right.x - cross * 0.5 - each * 1.3, line - cross * 0.1);
    [self place:RETRO_DEVICE_ID_JOYPAD_A at:CGPointMake(middle.x + each * 0.6, middle.y - each * (_upright ? 0.1 : 0.6)) size:CGSizeMake(each, each) reach:each * 0.62];
    [self place:RETRO_DEVICE_ID_JOYPAD_B at:CGPointMake(middle.x - each * 0.6, middle.y + each * (_upright ? 0.1 : 0.6)) size:CGSizeMake(each, each) reach:each * 0.62];
  } else if (!KeyOf(RETRO_DEVICE_ID_JOYPAD_A)) {  // one button
    [self place:RETRO_DEVICE_ID_JOYPAD_B at:right size:CGSizeMake(cross * 0.56, cross * 0.56) reach:cross * 0.4];
  } else if (machine.four) {
    [self place:RETRO_DEVICE_ID_JOYPAD_A at:CGPointMake(right.x + apart, right.y) size:round reach:reach];
    [self place:RETRO_DEVICE_ID_JOYPAD_B at:CGPointMake(right.x, right.y + apart) size:round reach:reach];
    [self place:RETRO_DEVICE_ID_JOYPAD_X at:CGPointMake(right.x, right.y - apart) size:round reach:reach];
    [self place:RETRO_DEVICE_ID_JOYPAD_Y at:CGPointMake(right.x - apart, right.y) size:round reach:reach];
  } else {
    [self place:RETRO_DEVICE_ID_JOYPAD_A at:CGPointMake(right.x + apart, right.y - apart * 0.6) size:round reach:reach];
    [self place:RETRO_DEVICE_ID_JOYPAD_B at:CGPointMake(right.x - apart, right.y + apart * 0.6) size:round reach:reach];
  }
  const CGSize flat = CGSizeMake(78, 34), shoulder = CGSizeMake(MIN(96, cross * 0.7), 40);
  const CGFloat above = line - cross / 2 - 30;
  if (!strcmp(machine.id, "saturn")) {
    [self place:RETRO_DEVICE_ID_JOYPAD_L2 at:CGPointMake(CGRectGetMidX(_cross.frame), above) size:shoulder reach:46];
    [self place:RETRO_DEVICE_ID_JOYPAD_R2 at:CGPointMake(right.x, above) size:shoulder reach:46];
  } else if (!strcmp(machine.id, "a26") || !strcmp(machine.id, "a78")) {  // the console's own switches
    [self place:RETRO_DEVICE_ID_JOYPAD_L at:CGPointMake(CGRectGetMidX(_cross.frame), above) size:flat reach:40];
    [self place:RETRO_DEVICE_ID_JOYPAD_L2 at:CGPointMake(right.x, above) size:flat reach:40];
    [self place:RETRO_DEVICE_ID_JOYPAD_X at:CGPointMake(right.x, above) size:flat reach:40];
  } else if (second && strcmp(machine.id, "vb")) {
    // its shoulders are the second set of directions
  } else if (!six) {
    [self place:RETRO_DEVICE_ID_JOYPAD_L at:CGPointMake(CGRectGetMidX(_cross.frame), above) size:shoulder reach:46];
    [self place:RETRO_DEVICE_ID_JOYPAD_R at:CGPointMake(right.x, above) size:shoulder reach:46];
  } else {  // what is seldom needed
    const CGSize small = CGSizeMake(44, 30);
    const bool both = KeyOf(RETRO_DEVICE_ID_JOYPAD_R2) != nullptr;
    [self place:RETRO_DEVICE_ID_JOYPAD_L2 at:CGPointMake(right.x + (both ? -26 : 0), above) size:small reach:26];
    [self place:RETRO_DEVICE_ID_JOYPAD_R2 at:CGPointMake(right.x + 26, above) size:small reach:26];
  }
  if (_upright) {
    const CGFloat low = MIN(line + cross / 2 + (second ? 118 : 48), CGRectGetMaxY(_room) - 24);
    [self place:RETRO_DEVICE_ID_JOYPAD_SELECT at:CGPointMake(CGRectGetMidX(_room) - 50, low) size:flat reach:40];
    [self place:RETRO_DEVICE_ID_JOYPAD_START at:CGPointMake(CGRectGetMidX(_room) + (KeyOf(RETRO_DEVICE_ID_JOYPAD_SELECT) ? 50 : 0), low) size:flat reach:40];
  } else {  // beside the thumbs, at the bottom, clear of the picture's middle
    const CGFloat low = CGRectGetMaxY(_room) - 24;
    [self place:RETRO_DEVICE_ID_JOYPAD_SELECT at:CGPointMake(CGRectGetMaxX(_cross.frame) + 48, low) size:flat reach:40];
    [self place:RETRO_DEVICE_ID_JOYPAD_START at:CGPointMake(right.x - cross / 2 - 48, low) size:flat reach:40];
  }
}

- (void)show {
  for (const TouchButton& button : _buttons) {
    const bool on = _mask & Bit(button.id);
    // Dark with a light edge: to be seen on black and over a bright picture.
    button.view.backgroundColor = on ? [UIColor colorWithWhite:1 alpha:0.7] : [UIColor colorWithWhite:0.18 alpha:0.6];
    button.view.textColor = [UIColor colorWithWhite:on ? 0 : 1 alpha:0.9];
  }
  const unsigned ids[4] = {RETRO_DEVICE_ID_JOYPAD_UP, RETRO_DEVICE_ID_JOYPAD_DOWN, RETRO_DEVICE_ID_JOYPAD_LEFT, RETRO_DEVICE_ID_JOYPAD_RIGHT};
  for (int i = 0; i < 4; ++i) {
    _arrows[i].tintColor = [UIColor colorWithWhite:1 alpha:_mask & Bit(ids[i]) ? 1 : 0.65];
  }
}

- (void)holdSticks:(NSSet<UITouch*>*)touches {
  for (UITouch* touch in touches) {
    const CGPoint at = [touch locationInView:self];
    for (int i = 0; i < 2; ++i) {
      if (_wells[i] && std::hypot(at.x - _wells[i].center.x, at.y - _wells[i].center.y) < _wells[i].bounds.size.width * 0.6) {
        [_sticks setObject:@(i) forKey:touch];
      }
    }
  }
}

// All touches together, so a thumb can slide from one button to the next.
- (void)read {
  uint16_t mask = 0;
  std::array<CGPoint, 2> pushed{};
  g_pushed = {};
  for (UITouch* touch in _touches) {
    const CGPoint at = [touch locationInView:self];
    if (NSNumber* stick = [_sticks objectForKey:touch]) {
      UIView* well = _wells[stick.intValue];
      pushed[stick.unsignedIntegerValue] = Push(stick.intValue, CGPointMake(at.x - well.center.x, at.y - well.center.y), well.bounds.size.width * 0.45);
      continue;
    }
    const CGFloat x = at.x - _cross.center.x, y = at.y - _cross.center.y, far = std::hypot(x, y), size = _cross.bounds.size.width;
    bool button_hit = false;
    for (const TouchButton& button : _buttons) {  // two when the thumb is between them
      const CGPoint middle = button.view.center;
      if (std::hypot(at.x - middle.x, at.y - middle.y) < button.reach) {
        mask |= Bit(button.id);
        button_hit = true;
      }
    }
    if (!button_hit && far < size * 0.8 && far > size * 0.1) {  // eight directions
      const double slant = 0.3827;                              // sin 22.5°
      mask |= x / far > slant ? Bit(RETRO_DEVICE_ID_JOYPAD_RIGHT) : 0;
      mask |= x / far < -slant ? Bit(RETRO_DEVICE_ID_JOYPAD_LEFT) : 0;
      mask |= y / far > slant ? Bit(RETRO_DEVICE_ID_JOYPAD_DOWN) : 0;
      mask |= y / far < -slant ? Bit(RETRO_DEVICE_ID_JOYPAD_UP) : 0;
    }
  }
  for (int i = 0; i < 2; ++i) {
    _knobs[i].transform = CGAffineTransformMakeTranslation(pushed[size_t(i)].x, pushed[size_t(i)].y);
  }
  if (mask != _mask) {
    if (mask & ~_mask) {
      Haptic();
    }
    _mask = mask;
    Touched(0, mask);
    [self show];
  }
}

- (UIView*)view {
  return self;
}

- (void)letGo {
  [_touches removeAllObjects];
  [_sticks removeAllObjects];
  [self read];
}

- (void)touchesBegan:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  [_touches unionSet:touches];
  [self holdSticks:touches];
  [self read];
}
- (void)touchesMoved:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  [self read];
}
- (void)touchesEnded:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  [_touches minusSet:touches];
  for (UITouch* touch in touches) {
    [_sticks removeObjectForKey:touch];
  }
  [self read];
}
- (void)touchesCancelled:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  [self touchesEnded:touches withEvent:event];
}
@end

#pragma mark - The touched screen

@implementation RetroPen {
  UITouch* _touch;
  NSMutableOrderedSet<UITouch*>* _all;  // of a computer's screen, in the order they came
}

- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  _all = [NSMutableOrderedSet orderedSet];
  self.multipleTouchEnabled = g_machine && g_machine->desk;
  self.isAccessibilityElement = YES;
  self.accessibilityLabel = g_machine && g_machine->desk ? @"Mouse" : @"Touch Screen";
  self.accessibilityTraits = UIAccessibilityTraitAllowsDirectInteraction;
  return self;
}

- (void)tell {
  if (!g_run) {
    return;
  }
  if (g_machine->desk) {
    for (size_t i = 0; i < 4; ++i) {
      uint64_t pen = 0;
      if (i < _all.count && self.bounds.size.width >= 1 && self.bounds.size.height >= 1) {
        const CGPoint at = [_all[i] locationInView:self];
        const auto place = [](double of) { return uint64_t(uint16_t(int16_t(std::lround((std::clamp(of, 0.0, 1.0) * 2 - 1) * 0x7FFF)))); };
        pen = uint64_t(1) << 32 | place(at.y / self.bounds.size.height) << 16 | place(at.x / self.bounds.size.width);
      }
      (i ? g_run->fingers[i - 1] : g_run->pen) = pen;
    }
    return;
  }
  if (!_touch || !g_machine->twin || self.bounds.size.width < 1 || self.bounds.size.height < 1) {
    g_run->pen = 0;
    return;
  }
  const CGPoint at = [_touch locationInView:self];
  const Twin::Part& part = g_machine->twin->parts[1];
  // Not over the edge: that would be the other screen.
  const double x = part.x + std::clamp(at.x / self.bounds.size.width, 0.002, 0.998) * part.width;
  const double y = part.y + std::clamp(at.y / self.bounds.size.height, 0.002, 0.998) * part.height;
  const auto place = [](double of) { return uint64_t(uint16_t(int16_t(std::lround((of * 2 - 1) * 0x7FFF)))); };
  g_run->pen = uint64_t(1) << 32 | place(y) << 16 | place(x);
}

- (void)letGo {
  _touch = nil;
  [_all removeAllObjects];
  [self tell];
}
- (void)touchesBegan:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  _touch = touches.anyObject;
  [_all unionSet:touches];
  [self tell];
}
- (void)touchesMoved:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  [self tell];
}
- (void)touchesEnded:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  [_all minusSet:touches];
  if ([touches containsObject:_touch] && !_all.count) {
    [self letGo];
  } else {
    [self tell];
  }
}
- (void)touchesCancelled:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  [self letGo];
}
@end

#pragma mark - The row of shortcuts

// As in Manic: a few small pictures under the game's, each a function; fast forward and rewind while they are held.
@implementation RetroShortcuts {
  std::vector<CGRect> _taken;  // by the skin's keys
  NSArray<NSString*>* _names;
  NSMutableArray<UIButton*>* _buttons;
}

- (void)reload {
  for (UIView* view in _buttons) {
    [view removeFromSuperview];
  }
  _buttons = [NSMutableArray array];
  NSMutableArray* names = [NSMutableArray array];
  for (NSString* name in Setting(@"Shortcuts")) {
    const Function* function = FunctionNamed(name);
    if (!function || !Offered(name)) {
      continue;
    }
    [names addObject:name];
    UIButton* button = [UIButton buttonWithType:UIButtonTypeCustom];
    [button setImage:[IconOf(*function, 17) imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] forState:UIControlStateNormal];
    button.tintColor = [UIColor colorWithWhite:1 alpha:StateOf(name) && Holds(name) && ![StateOf(name) isEqualToString:@"Off"] ? 0.8 : 0.25];
    button.accessibilityLabel = function->title;
    if (Holds(name)) {
      UILongPressGestureRecognizer* hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)];
      hold.minimumPressDuration = [name isEqualToString:@"rewind"] ? 0.05 : 0.3;
      [button addGestureRecognizer:hold];
    }
    if (![name isEqualToString:@"rewind"]) {
      [button addAction:[UIAction actionWithHandler:^(UIAction*) {
        Haptic();
        Perform(name);
      }] forControlEvents:UIControlEventTouchUpInside];
    }
    [self addSubview:button];
    [_buttons addObject:button];
  }
  _names = names;
  [self setNeedsLayout];
}

- (void)held:(UILongPressGestureRecognizer*)gesture {
  const NSUInteger index = [_buttons indexOfObject:(UIButton*)gesture.view];
  if (index == NSNotFound) {
    return;
  }
  if (gesture.state == UIGestureRecognizerStateBegan) {
    Haptic();
    Hold(_names[index], true);
  } else if (gesture.state >= UIGestureRecognizerStateEnded) {
    Hold(_names[index], false);
  }
}

- (void)placeUnder:(CGRect)picture scale:(CGFloat)scale around:(NSArray<NSValue*>*)keys {
  const std::string machine = g_machine->id;
  const CGFloat height = MAX(24, (machine == "gba" || machine == "snes" ? 30 : 40) * scale);
  CGFloat top = CGRectGetMaxY(picture) + (machine == "snes" ? 11 : 0) * scale;
  top = MIN(top, CGRectGetMaxY(self.superview.bounds) - height);  // a picture as high as the screen
  self.frame = CGRectMake(picture.origin.x, top, picture.size.width, height);
  _taken.clear();
  for (NSValue* key in keys) {
    const CGRect at = [self convertRect:key.CGRectValue fromView:self.superview];
    if (CGRectIntersectsRect(CGRectInset(at, -4, 0), self.bounds)) {
      _taken.push_back(at);
    }
  }
  std::sort(_taken.begin(), _taken.end(), [](const CGRect& a, const CGRect& b) { return a.origin.x < b.origin.x; });
  [self setNeedsLayout];
}

// Evenly in what the skin's own keys leave of the row.
- (void)layoutSubviews {
  [super layoutSubviews];
  std::vector<std::pair<CGFloat, CGFloat>> rooms;  // from, to
  CGFloat from = 0, all = 0;
  const auto room = [&](CGFloat to) {
    if (to - from >= 28) {
      rooms.push_back({from, to});
      all += to - from;
    }
  };
  for (const CGRect& key : _taken) {
    room(key.origin.x - 4);
    from = MAX(from, CGRectGetMaxX(key) + 4);
  }
  room(self.bounds.size.width);
  if (rooms.empty()) {
    rooms.push_back({0, self.bounds.size.width});
    all = self.bounds.size.width;
  }
  const CGFloat wide = _buttons.count ? all / CGFloat(_buttons.count) : 0;
  [_buttons enumerateObjectsUsingBlock:^(UIButton* button, NSUInteger i, BOOL*) {
    CGFloat x = (CGFloat(i) + 0.5) * wide;
    for (const auto& [start, end] : rooms) {
      if (x <= end - start + 0.01) {
        x = std::clamp(start + x, start + 14, end - 14);
        break;
      }
      x -= end - start;
    }
    button.frame = CGRectMake(x - 22, self.bounds.size.height / 2 - 20, 44, 40);
  }];
}

- (UIView*)hitTest:(CGPoint)point withEvent:(UIEvent*)event {
  for (const CGRect& key : _taken) {
    if (CGRectContainsPoint(key, point)) {
      return nil;
    }
  }
  UIView* hit = [super hitTest:point withEvent:event];
  return hit == self ? nil : hit;
}
@end

#pragma mark - Extra buttons

// Each: x, y (their middle, as parts of the screen), size, text, look (0 round and raised, 1 flat), opacity, keys, does
// (0 press, 1 lock, 2 one after the other), turbo (times a second, 0 off), stop (seconds, 0 never), press and pause (ms).
@implementation RetroTriggers {
  NSArray<NSDictionary*>* _wanted;
  NSMutableArray<UILabel*>* _views;
  std::vector<double> _since;  // when it was pressed or started; 0: not
  NSMutableDictionary<NSValue*, NSNumber*>* _touches;
}

- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  self.multipleTouchEnabled = YES;
  _touches = [NSMutableDictionary dictionary];
  return self;
}

+ (UILabel*)viewFor:(NSDictionary*)trigger {
  UILabel* view = [UILabel new];
  const CGFloat size = [trigger[@"size"] doubleValue] ?: 70;
  view.bounds = CGRectMake(0, 0, size, size);
  view.text = trigger[@"text"];
  view.textAlignment = NSTextAlignmentCenter;
  view.adjustsFontSizeToFitWidth = YES;
  view.minimumScaleFactor = 0.4;
  view.font = [UIFont monospacedDigitSystemFontOfSize:size * 0.38 weight:UIFontWeightBold];
  view.textColor = UIColor.whiteColor;
  const bool raised = [trigger[@"look"] intValue] == 0;
  view.backgroundColor = [UIColor colorWithWhite:raised ? 0.24 : 0.5 alpha:raised ? 0.95 : 0.35];
  view.layer.cornerRadius = size / 2;
  view.layer.masksToBounds = YES;
  view.layer.borderWidth = raised ? 3 : 1;
  view.layer.borderColor = [UIColor colorWithWhite:raised ? 0.42 : 1 alpha:raised ? 1 : 0.5].CGColor;
  view.alpha = [trigger[@"opacity"] doubleValue] ?: 1;
  view.accessibilityLabel = [@"Extra " stringByAppendingString:trigger[@"text"] ?: @""];
  return view;
}

- (void)reload {
  for (UIView* view in _views) {
    [view removeFromSuperview];
  }
  [_touches removeAllObjects];
  _views = [NSMutableArray array];
  _wanted = [Setting(TriggerKey()) copy] ?: @[];
  _since.assign(_wanted.count, 0);
  for (NSDictionary* trigger in _wanted) {
    UILabel* view = [RetroTriggers viewFor:trigger];
    [self addSubview:view];
    [_views addObject:view];
  }
  [self setNeedsLayout];
  [self tick];
}

- (void)layoutSubviews {
  [super layoutSubviews];
  [_wanted enumerateObjectsUsingBlock:^(NSDictionary* trigger, NSUInteger i, BOOL*) {
    self->_views[i].center = CGPointMake([trigger[@"x"] doubleValue] * self.bounds.size.width, [trigger[@"y"] doubleValue] * self.bounds.size.height);
  }];
}

- (UIView*)hitTest:(CGPoint)point withEvent:(UIEvent*)event {
  return [self buttonAt:point] == NSNotFound || self.hidden ? nil : self;
}

- (NSUInteger)buttonAt:(CGPoint)point {
  for (NSUInteger i = 0; i < _views.count; ++i) {
    if (CGRectContainsPoint(CGRectInset(_views[i].frame, -4, -4), point)) {
      return i;
    }
  }
  return NSNotFound;
}

- (void)tick {
  uint16_t mask = 0;
  const double now = CACurrentMediaTime();
  for (NSUInteger i = 0; i < _wanted.count; ++i) {
    NSDictionary* trigger = _wanted[i];
    if (_since[i] > 0) {
      const double gone = now - _since[i];
      NSArray<NSString*>* keys = trigger[@"keys"];
      uint16_t own = 0;
      for (NSString* key in keys) {
        own |= MaskOf(key);
      }
      const int does = [trigger[@"does"] intValue];
      const double turbo = [trigger[@"turbo"] doubleValue], stop = [trigger[@"stop"] doubleValue];
      if (does == 2) {
        const double press = MAX(17, [trigger[@"press"] doubleValue] ?: 50) / 1000, pause = MAX(0, [(trigger[@"pause"] ?: @50) doubleValue]) / 1000;
        const size_t at = size_t(gone / (press + pause));
        own = at < keys.count && gone - double(at) * (press + pause) < press ? MaskOf(keys[at]) : 0;
        if (at >= keys.count) {
          _since[i] = 0;
        }
      } else if (turbo > 0 && std::fmod(gone * turbo, 1) >= 0.5) {
        own = 0;
      }
      if (does == 1 && stop > 0 && gone > stop) {
        _since[i] = own = 0;
      }
      mask |= own;
    }
    const CGFloat full = [trigger[@"opacity"] doubleValue] ?: 1;
    _views[i].transform = _since[i] > 0 ? CGAffineTransformMakeScale(0.92, 0.92) : CGAffineTransformIdentity;
    _views[i].alpha = _since[i] > 0 ? full * 0.7 : full;
  }
  Touched(1, mask);
}

- (void)letGo {
  [_touches removeAllObjects];
  std::fill(_since.begin(), _since.end(), 0);
  [self tick];
}

- (void)touchesBegan:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  for (UITouch* touch in touches) {
    const NSUInteger i = [self buttonAt:[touch locationInView:self]];
    if (i == NSNotFound) {
      continue;
    }
    Haptic();
    const bool locks = [_wanted[i][@"does"] intValue] == 1;
    _since[i] = locks && _since[i] > 0 ? 0 : CACurrentMediaTime();
    _touches[[NSValue valueWithNonretainedObject:touch]] = @(i);
  }
  [self tick];
}
- (void)touchesEnded:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  for (UITouch* touch in touches) {
    NSValue* key = [NSValue valueWithNonretainedObject:touch];
    if (NSNumber* i = _touches[key]; i && [_wanted[i.unsignedIntegerValue][@"does"] intValue] == 0) {
      _since[i.unsignedIntegerValue] = 0;
    }
    [_touches removeObjectForKey:key];
  }
  [self tick];
}
- (void)touchesCancelled:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  [self touchesEnded:touches withEvent:event];
}
@end

#pragma mark - The editor

// Moves and sizes what can be moved: the buttons and the screen of Xenith's own skins, and the extra buttons.
@interface RetroEditor () <UIGestureRecognizerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@end

static constexpr NSInteger kLower = 999;

@implementation RetroEditor {
  RetroSkinPad* _pad;
  void (^_done)(void);
  NSMutableDictionary* _moved;     // as in the settings
  NSMutableArray<NSMutableDictionary*>* _triggers;
  NSMutableArray<UIView*>* _boxes;  // tag: 0 the screen, 999 the lower one, 1… the skin's items, 1000… the extra buttons
  UIView* _chosen;
  UIView* _bar;
  UILabel* _title;
  UISlider *_size, *_opacity;
  UIButton *_remove, *_change;
  CGFloat _pinched;
}

- (instancetype)initWithFrame:(CGRect)frame pad:(RetroSkinPad*)pad done:(void (^)(void))done {
  self = [super initWithFrame:frame];
  _pad = pad.layout.flex ? pad : nil;
  _done = [done copy];
  self.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];
  self.accessibilityViewIsModal = YES;
  _moved = _pad ? [Setting(SkinSettingKey(_pad.layout)) mutableCopy] ?: [NSMutableDictionary dictionary] : nil;
  _triggers = [NSMutableArray array];
  for (NSDictionary* each in Setting(TriggerKey())) {
    [_triggers addObject:[each mutableCopy]];
  }
  UIPinchGestureRecognizer* pinch = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(pinch:)];
  [self addGestureRecognizer:pinch];
  [self makeBar];
  [self makeBoxes];
  return self;
}

- (UIButton*)button:(NSString*)title does:(void (^)(void))action {
  UIButtonConfiguration* look = [UIButtonConfiguration grayButtonConfiguration];
  look.title = title;
  look.baseForegroundColor = UIColor.whiteColor;
  look.buttonSize = UIButtonConfigurationSizeSmall;
  look.titleLineBreakMode = NSLineBreakByTruncatingTail;
  return [UIButton buttonWithConfiguration:look primaryAction:[UIAction actionWithHandler:^(UIAction*) { action(); }]];
}

- (void)makeBar {
  __weak RetroEditor* weakSelf = self;
  _title = [UILabel new];
  _title.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
  _title.textColor = UIColor.whiteColor;
  _title.textAlignment = NSTextAlignmentCenter;
  _title.numberOfLines = 2;
  NSMutableArray* top = [NSMutableArray arrayWithArray:@[ [self button:@"Add Button" does:^{ [weakSelf add]; }] ]];
  if (_pad) {
    [top addObject:[self button:@"Background" does:^{ [weakSelf background]; }]];
  }
  [top addObject:[self button:@"Reset" does:^{ [weakSelf reset]; }]];
  [top addObject:[self button:@"Done" does:^{ [weakSelf finish]; }]];
  UIStackView* first = [[UIStackView alloc] initWithArrangedSubviews:top];
  first.distribution = UIStackViewDistributionFillProportionally;
  first.spacing = 6;
  const auto slider = [&](NSString* name, SEL action) {
    UISlider* made = [UISlider new];
    made.accessibilityLabel = name;
    [made addTarget:self action:action forControlEvents:UIControlEventValueChanged];
    [made addTarget:self action:@selector(slid) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    return made;
  };
  const auto named = [](NSString* symbol, UIView* view) {
    UIImageView* icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol]];
    icon.tintColor = UIColor.whiteColor;
    icon.contentMode = UIViewContentModeCenter;
    [icon.widthAnchor constraintEqualToConstant:26].active = YES;
    UIStackView* row = [[UIStackView alloc] initWithArrangedSubviews:@[ icon, view ]];
    row.spacing = 6;
    return row;
  };
  _size = slider(@"Size", @selector(sized));
  _opacity = slider(@"Opacity", @selector(faded));
  _opacity.minimumValue = 0.1f;
  _opacity.maximumValue = 1;
  _change = [self button:@"Change…" does:^{ [weakSelf change]; }];
  _remove = [self button:@"Remove" does:^{ [weakSelf remove]; }];
  UIStackView* last = [[UIStackView alloc] initWithArrangedSubviews:@[ _change, _remove ]];
  last.distribution = UIStackViewDistributionFillEqually;
  last.spacing = 6;
  UIStackView* all = [[UIStackView alloc] initWithArrangedSubviews:@[ first, _title, named(@"arrow.up.left.and.arrow.down.right", _size),
                                                                      named(@"circle.lefthalf.filled", _opacity), last ]];
  all.axis = UILayoutConstraintAxisVertical;
  all.spacing = 8;
  all.translatesAutoresizingMaskIntoConstraints = NO;
  _bar = [UIView new];
  _bar.translatesAutoresizingMaskIntoConstraints = NO;
  _bar.backgroundColor = [UIColor colorWithWhite:0.1 alpha:0.94];
  _bar.layer.cornerRadius = 18;
  [_bar addSubview:all];
  [self addSubview:_bar];
  [_bar addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(moveBar:)]];
  NSLayoutConstraint* wide = [_bar.widthAnchor constraintEqualToConstant:360];
  wide.priority = UILayoutPriorityDefaultHigh;
  [NSLayoutConstraint activateConstraints:@[
    wide,
    [_bar.widthAnchor constraintLessThanOrEqualToAnchor:self.widthAnchor constant:-20],
    [_bar.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
    [_bar.topAnchor constraintEqualToAnchor:self.safeAreaLayoutGuide.topAnchor constant:8],
    [all.topAnchor constraintEqualToAnchor:_bar.topAnchor constant:10],
    [all.bottomAnchor constraintEqualToAnchor:_bar.bottomAnchor constant:-10],
    [all.leadingAnchor constraintEqualToAnchor:_bar.leadingAnchor constant:12],
    [all.trailingAnchor constraintEqualToAnchor:_bar.trailingAnchor constant:-12],
  ]];
  [self choose:nil];
}

- (void)moveBar:(UIPanGestureRecognizer*)pan {  // it covers something wherever it is
  const CGPoint by = [pan translationInView:self];
  _bar.transform = CGAffineTransformTranslate(_bar.transform, by.x, by.y);
  [pan setTranslation:CGPointZero inView:self];
}

- (UIView*)box:(CGRect)frame tag:(NSInteger)tag name:(NSString*)name {
  UIView* box = [[UIView alloc] initWithFrame:frame];
  box.tag = tag;
  box.layer.borderWidth = 1.5;
  box.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.6].CGColor;
  box.layer.cornerRadius = 6;
  box.isAccessibilityElement = YES;
  box.accessibilityLabel = [@"Move " stringByAppendingString:name];
  [box addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pan:)]];
  [box addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tap:)]];
  [self insertSubview:box belowSubview:_bar];
  [_boxes addObject:box];
  return box;
}

- (void)makeBoxes {
  for (UIView* box in _boxes) {
    [box removeFromSuperview];
  }
  _boxes = [NSMutableArray array];
  const NSInteger chosen = _chosen ? _chosen.tag : -1;
  if (_pad) {
    [self box:_pad.picture tag:0 name:@"screen"].backgroundColor = [UIColor colorWithRed:0.2 green:0.5 blue:1 alpha:0.12];
    if (!CGRectIsNull(_pad.lower)) {
      [self box:_pad.lower tag:kLower name:@"lower screen"].backgroundColor = [UIColor colorWithRed:0.2 green:0.8 blue:0.5 alpha:0.12];
    }
    const CGRect skin = _pad.frameOfSkin;
    const CGFloat scale = skin.size.width / _pad.layout.size.width;
    for (NSDictionary* item in _pad.layout.items) {
      const CGRect frame = [item[@"frame"] CGRectValue];
      [self box:CGRectMake(skin.origin.x + frame.origin.x * scale, skin.origin.y + frame.origin.y * scale, frame.size.width * scale,
                           frame.size.height * scale)
            tag:1 + [item[@"number"] integerValue]
           name:item[@"stick"] ? ([item[@"stick"] intValue] ? @"C stick" : @"circle pad") : item[@"pad"] ? @"directions" : [item[@"keys"] firstObject]];
    }
  }
  [_triggers enumerateObjectsUsingBlock:^(NSDictionary* trigger, NSUInteger i, BOOL*) {
    UILabel* look = [RetroTriggers viewFor:trigger];
    UIView* box = [self box:look.bounds tag:1000 + NSInteger(i) name:trigger[@"text"]];
    box.center = CGPointMake([trigger[@"x"] doubleValue] * self.bounds.size.width, [trigger[@"y"] doubleValue] * self.bounds.size.height);
    look.center = CGPointMake(look.bounds.size.width / 2, look.bounds.size.height / 2);
    look.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [box addSubview:look];
  }];
  UIView* again = nil;
  for (UIView* box in _boxes) {
    again = box.tag == chosen ? box : again;
  }
  [self choose:again];
}

- (void)choose:(UIView*)box {
  _chosen.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.6].CGColor;
  _chosen = box;
  box.layer.borderColor = UIColor.systemYellowColor.CGColor;
  const bool own = box.tag >= 1000, screen = box && (box.tag == 0 || box.tag == kLower);
  _title.text = !box ? (_pad ? @"Drag a button or the screen. Tap one to change it, pinch to size it."
                             : @"Drag your extra buttons. The buttons of Xenith's own skins can be moved too: choose one in Skins.")
                     : [box.accessibilityLabel substringFromIndex:5].capitalizedString;
  _size.enabled = box != nil;
  _opacity.enabled = box && !screen;
  _remove.enabled = box && !screen;
  _change.enabled = own;
  _size.minimumValue = 24;
  _size.maximumValue = float(screen ? self.bounds.size.width : 260);
  _size.value = float(box.bounds.size.width);
  _opacity.value = own ? [_triggers[NSUInteger(box.tag - 1000)][@"opacity"] floatValue] : box ? [_moved[@(box.tag - 1).stringValue][@"opacity"] ?: @1 floatValue] : 1;
}

// What a box says now, into the settings.
- (void)take:(UIView*)box {
  if (box.tag >= 1000) {
    NSMutableDictionary* trigger = _triggers[NSUInteger(box.tag - 1000)];
    trigger[@"x"] = @(box.center.x / self.bounds.size.width);
    trigger[@"y"] = @(box.center.y / self.bounds.size.height);
    trigger[@"size"] = @(box.bounds.size.width);
  } else {
    const CGRect skin = _pad.frameOfSkin;
    const CGFloat scale = skin.size.width / _pad.layout.size.width;
    NSString* frame = NSStringFromCGRect(CGRectMake((box.frame.origin.x - skin.origin.x) / scale, (box.frame.origin.y - skin.origin.y) / scale,
                                                    box.frame.size.width / scale, box.frame.size.height / scale));
    if (box.tag == 0 || box.tag == kLower) {
      _moved[box.tag ? @"lower" : @"screen"] = frame;
    } else {
      [self change:box.tag key:@"frame" to:frame];
    }
  }
  [self keep];
}

- (void)change:(NSInteger)tag key:(NSString*)key to:(id)value {
  NSString* number = @(tag - 1).stringValue;
  NSMutableDictionary* item = [_moved[number] mutableCopy] ?: [NSMutableDictionary dictionary];
  item[key] = value;
  _moved[number] = item;
}

- (void)keep {
  if (_pad) {
    SetSetting(SkinSettingKey(_pad.layout), _moved.count ? [_moved copy] : nil);
    _pad.layout = [RetroSkin.chosen layoutFor:_pad.bounds.size];
  }
  SetSetting(TriggerKey(), _triggers.count ? [[NSArray alloc] initWithArray:_triggers copyItems:YES] : nil);
}

- (void)pan:(UIPanGestureRecognizer*)pan {
  UIView* box = pan.view;
  if (pan.state == UIGestureRecognizerStateBegan) {
    [self choose:box];
  }
  const CGPoint by = [pan translationInView:self];
  [pan setTranslation:CGPointZero inView:self];
  box.center = CGPointMake(std::clamp(box.center.x + by.x, 0.0, self.bounds.size.width), std::clamp(box.center.y + by.y, 0.0, self.bounds.size.height));
  if (pan.state >= UIGestureRecognizerStateEnded) {
    // Straight with the middle, or with another, when it is nearly so.
    CGPoint at = box.center;
    NSMutableArray<NSValue*>* lines = [NSMutableArray arrayWithObject:[NSValue valueWithCGPoint:CGPointMake(CGRectGetMidX(self.bounds), -1e6)]];
    for (UIView* each in _boxes) {
      if (each != box) {
        [lines addObject:[NSValue valueWithCGPoint:each.center]];
      }
    }
    for (NSValue* line in lines) {
      at.x = std::abs(line.CGPointValue.x - at.x) < 5 ? line.CGPointValue.x : at.x;
      at.y = std::abs(line.CGPointValue.y - at.y) < 5 ? line.CGPointValue.y : at.y;
    }
    box.center = at;
    [self take:box];
  }
}

- (void)tap:(UITapGestureRecognizer*)tap {
  [self choose:tap.view];
}

- (void)size:(CGFloat)width {
  const CGSize before = _chosen.bounds.size;
  width = std::clamp<CGFloat>(width, _size.minimumValue, _size.maximumValue);
  _chosen.bounds = CGRectMake(0, 0, width, before.height * width / before.width);
  _size.value = float(width);
  UILabel* look = _chosen.tag >= 1000 ? (UILabel*)_chosen.subviews.firstObject : nil;
  look.layer.cornerRadius = width / 2;
  look.font = [look.font fontWithSize:width * 0.38];
}

- (void)pinch:(UIPinchGestureRecognizer*)pinch {
  if (!_chosen) {
    return;
  }
  if (pinch.state == UIGestureRecognizerStateBegan) {
    _pinched = _chosen.bounds.size.width;
  }
  [self size:_pinched * pinch.scale];
  if (pinch.state >= UIGestureRecognizerStateEnded) {
    [self take:_chosen];
  }
}

- (void)sized {
  [self size:_size.value];
  if (!_size.tracking) {  // the case is drawn again for it, once the finger is off
    [self take:_chosen];
  }
}

- (void)slid {
  if (_chosen) {
    [self take:_chosen];
  }
}

- (void)faded {
  if (_chosen.tag >= 1000) {
    _triggers[NSUInteger(_chosen.tag - 1000)][@"opacity"] = @(_opacity.value);
    _chosen.subviews.firstObject.alpha = _opacity.value;
  } else {
    [self change:_chosen.tag key:@"opacity" to:@(_opacity.value)];
  }
  [self keep];
}

- (void)remove {
  if (_chosen.tag >= 1000) {
    [_triggers removeObjectAtIndex:NSUInteger(_chosen.tag - 1000)];
  } else {
    [self change:_chosen.tag key:@"hidden" to:@YES];
  }
  _chosen = nil;
  [self keep];
  [self makeBoxes];
}

- (void)add {
  [_triggers addObject:[@{@"x" : @0.5, @"y" : @0.7, @"size" : @70, @"text" : @"A", @"look" : @0, @"opacity" : @1, @"keys" : @[ @"a" ], @"does" : @0} mutableCopy]];
  [self keep];
  [self makeBoxes];
  [self choose:_boxes.lastObject];
}

- (void)reset {
  UIAlertController* ask = [UIAlertController alertControllerWithTitle:@"Put everything back?"
                                                              message:@"Your extra buttons in this orientation are removed too."
                                                       preferredStyle:UIAlertControllerStyleAlert];
  [ask addAction:[UIAlertAction actionWithTitle:@"Reset" style:UIAlertActionStyleDestructive handler:^(UIAlertAction*) {
    [self->_moved removeAllObjects];
    [self->_triggers removeAllObjects];
    self->_chosen = nil;
    [self keep];
    [self makeBoxes];
  }]];
  [ask addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  [g_screen presentViewController:ask animated:YES completion:nil];
}

- (void)background {
  UIAlertController* ask = [UIAlertController alertControllerWithTitle:@"Background" message:nil preferredStyle:UIAlertControllerStyleAlert];
  [ask addAction:[UIAlertAction actionWithTitle:@"Choose a Photo" style:UIAlertActionStyleDefault handler:^(UIAlertAction*) {
    UIImagePickerController* pick = [UIImagePickerController new];
    pick.delegate = self;
    [g_screen presentViewController:pick animated:YES completion:nil];
  }]];
  [ask addAction:[UIAlertAction actionWithTitle:@"Remove the Background" style:UIAlertActionStyleDefault handler:^(UIAlertAction*) {
    self->_moved[@"background"] = nil;
    [self keep];
  }]];
  [ask addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  [g_screen presentViewController:ask animated:YES completion:nil];
}

- (void)imagePickerController:(UIImagePickerController*)pick didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey, id>*)info {
  [pick dismissViewControllerAnimated:YES completion:nil];
  UIImage* image = info[UIImagePickerControllerOriginalImage];
  if (!image) {
    return;
  }
  const CGFloat scale = MIN(1, 2800 / MAX(image.size.width, image.size.height));
  const CGSize size = CGSizeMake(image.size.width * scale, image.size.height * scale);
  UIGraphicsImageRendererFormat* format = [UIGraphicsImageRendererFormat new];
  format.scale = 1;
  image = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format]
      imageWithActions:^(UIGraphicsImageRendererContext*) { [image drawInRect:CGRectMake(0, 0, size.width, size.height)]; }];
  NSString* name = [NSString stringWithFormat:@"Backgrounds/%@.jpg", NSUUID.UUID.UUIDString];
  Folder(Folder(g_documents, @"Skins"), @"Backgrounds");
  if ([UIImageJPEGRepresentation(image, 0.9) writeToFile:[Folder(g_documents, @"Skins") stringByAppendingPathComponent:name] atomically:YES]) {
    _moved[@"background"] = name;
    [self keep];
  }
}

- (void)change {
  const NSUInteger index = NSUInteger(_chosen.tag - 1000);
  __weak RetroEditor* weakSelf = self;
  OpenTrigger([_triggers[index] copy], ^(NSDictionary* changed) {
    RetroEditor* editor = weakSelf;
    if (editor && index < editor->_triggers.count) {
      editor->_triggers[index] = [changed mutableCopy];
      [editor keep];
      [editor makeBoxes];
    }
  });
}

- (void)finish {
  [self keep];
  _done();
}
@end
