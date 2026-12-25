// Xenith's original Xbox part: xemu, in DukeX's version for iOS, as an emulator part of Xenith (see XenithEmulatorPart.h).
// This framework is Xenith's own: the library, the files, the screen, the controls and the menu. The emulator is in one
// beside it (XenithXboxCore.framework), which is loaded with the first game and put back as it was after each.
//
// Documents/Emulators/Xbox: Games (disc images), System (the player's own boot ROM and BIOS), Saves (one folder for each
// game, with the hard disk that is made for it and the console's settings memory).
//
// Copyright 2026 the Xenith project. GPL-2.0-or-later, like xemu.

#include <map>
#include <memory>

#include "files.h"
#import "xbox.h"

using namespace xbox;

namespace xbox {
id<XenithEmulatorHost> g_host;
}  // namespace xbox

namespace {

NSString* g_documents;  // Documents/Emulators/Xbox
NSString* g_library;    // Library/Emulators/Xbox
UIWindow* g_window;     // the part's own, over Xenith's
UIWindow* g_below;      // Xenith's, given back the keyboard afterwards
XboxScreen* g_screen;
NSString* g_game;       // running or starting, or nil
NSDictionary* g_info;   // of that game
bool g_ending = false;
NSTimer* g_watch;
NSArray<NSDictionary*>* g_games;  // as last seen; kept in the part's Library between launches
bool g_fetching = false;

NSString* const kBootRomTile = @"xbox-setup:bootrom";
NSString* const kBiosTile = @"xbox-setup:bios";

NSString* GamesFolder() { return Folder(g_documents, @"Games"); }
NSString* BootRom() { return [Folder(g_documents, @"System") stringByAppendingPathComponent:@"Boot ROM.bin"]; }
NSString* Bios() { return [Folder(g_documents, @"System") stringByAppendingPathComponent:@"BIOS.bin"]; }
NSString* GamesFile() { return [g_library stringByAppendingPathComponent:@"Games.plist"]; }
bool There(NSString* path) { return [NSFileManager.defaultManager fileExistsAtPath:path]; }

std::string Path(NSString* path) { return path.fileSystemRepresentation; }
NSString* Text(const std::string& text) { return [NSString stringWithUTF8String:text.c_str()] ?: @""; }

NSDictionary* InfoOf(NSString* path) {
  for (NSDictionary* game in g_games) {
    if ([game[@"path"] isEqualToString:path]) {
      return game;
    }
  }
  return nil;
}

// One console for each game: a save state holds the whole hard disk, and must not take another game's saves back.
NSString* SavesOf(NSDictionary* game) {
  NSMutableString* name = [NSMutableString stringWithString:game[@"title"] ?: @""];
  NSCharacterSet* bad = [NSCharacterSet characterSetWithCharactersInString:@"/\\:*?\"<>|"];
  NSString* plain = [[name componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@" "];
  NSString* number = [NSString stringWithFormat:@"%08X", [game[@"number"] unsignedIntValue]];
  NSString* saves = Folder(g_documents, @"Saves");
  // The title is only for the player's eyes; the number says whose it is.
  for (NSString* each in [NSFileManager.defaultManager contentsOfDirectoryAtPath:saves error:nil]) {
    if ([each hasSuffix:[NSString stringWithFormat:@"[%@]", number]]) {
      return [saves stringByAppendingPathComponent:each];
    }
  }
  if (plain.length > 60) {
    plain = [plain substringToIndex:60];
  }
  return [saves stringByAppendingPathComponent:[NSString stringWithFormat:@"%@ [%@]", plain, number]];
}

NSString* DiskOf(NSDictionary* game) { return [SavesOf(game) stringByAppendingPathComponent:@"Hard Disk.qcow2"]; }
NSString* StatesFile(NSDictionary* game) { return [SavesOf(game) stringByAppendingPathComponent:@"States.plist"]; }

// ---- The window ---

void ShowWindow(XboxScreen* screen) {
  UIWindowScene* scene = ActiveScene();
  for (UIWindow* window in scene.windows) {
    if (window.isKeyWindow && window != g_window) {
      g_below = window;
    }
  }
  g_window = [[UIWindow alloc] initWithWindowScene:scene];
  g_window.backgroundColor = UIColor.clearColor;
  g_window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  g_window.rootViewController = screen;
  [g_window makeKeyAndVisible];
}

void HideWindow() {
  g_window.hidden = YES;
  g_window.rootViewController = nil;
  g_window = nil;
  [g_below makeKeyWindow];
  g_below = nil;
}

// ---- A game ---

void Status(NSString* text) {
  if (g_game && [g_host respondsToSelector:@selector(emulatorGame:status:)]) {
    [g_host emulatorGame:g_game status:text];
  }
}

// It is over: the console's memory is given back first, whatever ended it. `problem` is for the player.
void End(NSString* problem) {
  if (!g_game || g_ending) {
    return;
  }
  g_ending = true;
  [g_watch invalidate];
  g_watch = nil;
  CancelStart();
  [g_screen playing:NO];
  Status(@"Closing…");
  EndConsole(^(NSString* error) {
    NSString* game = g_game;
    NSString* said = problem;
    if (!said && error) {
      said = [@"The game was ended by an error in the Xbox emulator: " stringByAppendingString:error];
    }
    g_game = nil;
    g_info = nil;
    g_screen = nil;
    g_ending = false;
    HideWindow();
    Trace([NSString stringWithFormat:@"ended: %@%@", game.lastPathComponent, error ? [@", " stringByAppendingString:error] : @""]);
    if (said) {
      [g_host emulatorGame:game needsAttention:said];
    }
    [g_host emulatorGameEnded:game];
  });
}

// Until the first picture is up Xenith's screen stays over it; later the end or a failure of the console is noticed here.
void Watch() {
  const CFTimeInterval began = CACurrentMediaTime();
  __block bool shown = false;
  [g_watch invalidate];
  g_watch = [NSTimer scheduledTimerWithTimeInterval:0.2 repeats:YES block:^(NSTimer*) {
    const int state = ConsoleState();
    if (state == XBOX_CORE_ENDED || state == XBOX_CORE_FAILED) {
      End(nil);
      return;
    }
    if (!shown) {
      float pictures = 0, made = 0;
      ConsoleRate(&pictures, &made);
      if (pictures > 0 || g_screen.showsPlain || CACurrentMediaTime() - began > 15) {
        shown = true;
        Status(nil);
      }
    }
  }];
}

NSArray<XboxRow*>* StateRows(XboxMenu* (^menu)(void), bool load) {
  NSDictionary* game = g_info;
  NSDictionary* states = [NSDictionary dictionaryWithContentsOfFile:StatesFile(game)] ?: @{};
  NSMutableArray* rows = [NSMutableArray array];
  for (int slot = 1; slot <= 5; ++slot) {
    NSString* key = [NSString stringWithFormat:@"%d", slot];
    NSDate* date = states[key];
    if (load && !date) {
      continue;
    }
    NSString* when = date ? [NSDateFormatter localizedStringFromDate:date dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle]
                          : @"Empty";
    NSString* name = [@"xenith" stringByAppendingString:key];
    [rows addObject:[XboxRow title:[NSString stringWithFormat:@"State %d", slot] symbol:load ? @"square.and.arrow.up" : @"square.and.arrow.down"
                             value:when action:^{
      static bool busy = false;
      if (busy) {
        return;
      }
      busy = true;
      [menu() say:load ? @"Loading…" : @"Saving…"];
      ConsoleSaves(load, name, ^(NSString* problem) {
        busy = false;
        if (problem) {
          Trace([NSString stringWithFormat:@"state %@: %@", key, problem]);
          [menu() say:load ? @"This state could not be loaded." : @"The state could not be saved. Is there room on the phone?"];
          return;
        }
        if (!load) {
          NSMutableDictionary* now = [NSMutableDictionary dictionaryWithDictionary:[NSDictionary dictionaryWithContentsOfFile:StatesFile(game)] ?: @{}];
          now[key] = NSDate.date;
          [now writeToFile:StatesFile(game) atomically:YES];
        }
        [menu() close];
        [g_screen say:[NSString stringWithFormat:load ? @"State %@ loaded" : @"State %@ saved", key]];
      });
    }]];
  }
  if (!rows.count) {
    [rows addObject:[XboxRow heading:@"No state of this game has been saved yet."]];
  } else if (load) {
    [rows addObject:[XboxRow heading:@"A state holds the console's hard disk too: what the game itself saved after it is gone once it is loaded."]];
  }
  return rows;
}

NSArray<XboxRow*>* GameRows(XboxMenu* (^menu)(void)) {
  NSMutableArray<XboxRow*>* rows = [NSMutableArray array];
  [rows addObject:[XboxRow title:@"Save State" symbol:@"square.and.arrow.down" value:nil action:^{
    [menu() push:[XboxPage title:@"Save State" rows:^{ return StateRows(menu, false); }]];
  }]];
  [rows addObject:[XboxRow title:@"Load State" symbol:@"square.and.arrow.up" value:nil action:^{
    [menu() push:[XboxPage title:@"Load State" rows:^{ return StateRows(menu, true); }]];
  }]];
  if (g_games.count > 1) {
    [rows addObject:[XboxRow title:@"Change Disc" symbol:@"opticaldisc" value:nil action:^{
      [menu() push:[XboxPage title:@"Change Disc" rows:^{
        NSMutableArray* discs = [NSMutableArray array];
        for (NSDictionary* game in g_games) {
          XboxRow* row = [XboxRow title:game[@"title"] symbol:@"opticaldisc" value:nil action:^{
            ConsoleDisc(game[@"path"], [game[@"offset"] unsignedLongLongValue]);
            [menu() close];
            [g_screen say:[NSString stringWithFormat:@"%@ is in the console", game[@"title"]]];
          }];
          row.detail = [game[@"path"] lastPathComponent];
          [discs addObject:row];
        }
        return discs;
      }]];
    }]];
  }
  return rows;
}

// The game's hard disk and settings memory, made when they are not there. Not the main thread's.
NSString* Prepare(NSDictionary* game, Start& start) {
  const std::string disc = Path(game[@"path"]);
  const std::optional<Game> now = ReadGame(disc, false);
  if (!now) {
    return @"This file is not an original Xbox game any more, or it cannot be read.";
  }
  Settings settings;
  settings.region = now->regions & kNorthAmerica || !now->regions ? kNorthAmerica : now->regions & kElsewhere ? kElsewhere : kJapan;
  settings.language = int(Choice(@"Language"));
  settings.wide = Choice(@"Wide");
  settings.p480 = settings.p720 = Choice(@"HD");
  settings.hz60 = Choice(@"Hz60");
  Folder(SavesOf(game), nil);
  NSString* disk = DiskOf(game);
  NSString* memory = [SavesOf(game) stringByAppendingPathComponent:@"Settings.bin"];
  const bool fresh = !There(disk);
  if (fresh && !MakeHardDisk(Path(disk), arc4random())) {
    return @"The game's hard disk could not be made. Is there room on the phone?";
  }
  if (!(There(memory) && ChangeSettings(Path(memory), settings)) && !MakeSettings(Path(memory), settings)) {
    return @"The console's settings could not be written. Is there room on the phone?";
  }
  start.disc = disc;
  start.disc_offset = now->offset;
  start.hard_disk = Path(disk);
  start.eeprom = Path(memory);
  start.boot_rom = There(BootRom()) ? Path(BootRom()) : "";
  start.flash = Path(Bios());
  start.cache_folder = Path(Folder(g_library, @"Caches"));
  Trace([NSString stringWithFormat:@"%@ (%s, region %u of %u, at %llu)%@", game[@"title"], now->id.c_str(), settings.region, now->regions,
                                   now->offset, fresh ? @", a new hard disk" : @""]);
  return nil;
}

NSString* MissingFiles() {
  const bool rom = There(BootRom()), bios = There(Bios());
#if TARGET_OS_SIMULATOR
  if (bios && [NSProcessInfo.processInfo.arguments containsObject:@"--xbox-free-bios"]) {
    return nil;  // the test's own, which needs no boot ROM
  }
#endif
  if (rom && bios) {
    return nil;
  }
  return !rom && !bios ? @"Xbox games need the boot ROM and the BIOS of your own console. Import both with their tiles in the Xbox tab."
         : !rom        ? @"Xbox games need the boot ROM of your own console. Import it with the Import Boot ROM tile in the Xbox tab."
                       : @"Xbox games need the BIOS of your own console. Import it with the Import BIOS tile in the Xbox tab.";
}

void ObserveScene() {
  static bool observing = false;
  if (observing) {
    return;
  }
  observing = true;
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  [center addObserverForName:UISceneWillDeactivateNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification* note) {
    if (g_game && !g_ending && note.object == g_window.windowScene && ConsoleRuns()) {
      SetSound(false);
      StopRumble();
      PauseConsole(true, false);
    }
  }];
  [center addObserverForName:UISceneDidEnterBackgroundNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification* note) {
    if (g_game && !g_ending && note.object == g_window.windowScene && ConsoleRuns()) {
      PauseConsole(true, true);  // iOS ends an app that draws from here on; it is paused already, so this is at once
    }
  }];
  [center addObserverForName:UISceneDidActivateNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification* note) {
    if (g_game && !g_ending && note.object == g_window.windowScene && ConsoleRuns()) {
      [g_screen resume];
    }
  }];
}

// ---- The library ---

void SaveGames() { [g_games writeToFile:GamesFile() atomically:YES]; }

// iOS gives the app's data folder a new name at each install.
NSArray<NSDictionary*>* Rebased(NSArray<NSDictionary*>* games) {
  NSArray* marks = @[ @[ @"/Documents/Emulators/Xbox/", g_documents ], @[ @"/Library/Emulators/Xbox/", g_library ] ];
  NSMutableArray* rebased = [NSMutableArray array];
  for (NSDictionary* game in games) {
    NSMutableDictionary* moved = [game mutableCopy];
    for (NSString* key in @[ @"path", @"cover", @"own" ]) {
      NSString* path = game[key];
      for (NSArray* mark in marks) {
        const NSRange at = path ? [path rangeOfString:mark[0]] : NSMakeRange(NSNotFound, 0);
        if (at.location != NSNotFound) {
          moved[key] = [mark[1] stringByAppendingPathComponent:[path substringFromIndex:NSMaxRange(at)]];
        }
      }
    }
    [rebased addObject:moved];
  }
  return rebased;
}

NSString* FileTitle(NSString* path) {
  NSString* name = path.lastPathComponent.stringByDeletingPathExtension;
  if ([name.pathExtension.lowercaseString isEqualToString:@"xiso"]) {
    name = name.stringByDeletingPathExtension;
  }
  return name;
}

NSData* Png(const Game& game) {
  if (game.picture.empty()) {
    return nil;
  }
  NSData* data = [NSData dataWithBytes:game.picture.data() length:game.picture.size()];
  CGDataProviderRef from = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
  CGColorSpaceRef colors = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGImageRef image = CGImageCreate(size_t(game.width), size_t(game.height), 8, 32, size_t(game.width) * 4, colors,
                                   CGBitmapInfo(uint32_t(kCGImageAlphaLast) | uint32_t(kCGBitmapByteOrder32Big)), from, nullptr, true, kCGRenderingIntentDefault);
  NSData* png = image ? UIImagePNGRepresentation([UIImage imageWithCGImage:image]) : nil;
  CGImageRelease(image);
  CGColorSpaceRelease(colors);
  CGDataProviderRelease(from);
  return png;
}

// What the library keeps of a disc image; nil for a file that is none. Not the main thread's.
NSDictionary* Describe(NSString* path) {
  const std::optional<Game> game = ReadGame(Path(path));
  if (!game) {
    return nil;
  }
  NSMutableDictionary* info = [NSMutableDictionary dictionary];
  info[@"path"] = path;
  NSString* title = Text(game->title);
  info[@"title"] = title.length ? title : FileTitle(path);
  info[@"id"] = Text(game->id);
  info[@"number"] = @(game->number);
  info[@"regions"] = @(game->regions);
  info[@"offset"] = @(game->offset);
  info[@"size"] = @([NSFileManager.defaultManager attributesOfItemAtPath:path error:nil].fileSize);
  if (NSData* png = Png(*game)) {
    NSString* file = [Folder(g_library, @"Pictures") stringByAppendingPathComponent:[NSString stringWithFormat:@"%08X.png", game->number]];
    if ([png writeToFile:file atomically:YES]) {
      info[@"own"] = file;
    }
  }
  return info;
}

// The names the libretro thumbnail collection may know a game by: its file's (often already the No-Intro name), then its
// title with the regions its disc is for.
NSArray<NSString*>* CoverNames(NSDictionary* game) {
  NSMutableArray<NSString*>* names = [NSMutableArray arrayWithObject:FileTitle(game[@"path"])];
  NSString* title = [game[@"title"] stringByReplacingOccurrencesOfString:@": " withString:@" - "];
  const uint32_t regions = [game[@"regions"] unsignedIntValue];
  NSMutableArray<NSString*>* places = [NSMutableArray array];
  if (regions & kNorthAmerica) {
    [places addObjectsFromArray:@[ @"USA", @"USA, Europe", @"World" ]];
  }
  if (regions & kElsewhere) {
    [places addObjectsFromArray:@[ @"Europe", @"USA, Europe", @"World" ]];
  }
  if (regions & kJapan) {
    [places addObject:@"Japan"];
  }
  if (![places containsObject:@"USA"]) {
    [places addObject:@"USA"];
  }
  for (NSString* place in places) {
    [names addObject:[NSString stringWithFormat:@"%@ (%@)", title, place]];
  }
  NSCharacterSet* bad = [NSCharacterSet characterSetWithCharactersInString:@"&*/:`<>?\\|\""];
  NSMutableOrderedSet* safe = [NSMutableOrderedSet orderedSet];
  for (NSString* name in names) {
    [safe addObject:[[name componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@"_"]];
  }
  return safe.array;
}

// The first of the names from `next` on that has a picture, written to `target`.
void AskForCover(NSArray<NSString*>* names, NSUInteger next, NSString* target, void (^done)(bool)) {
  if (next >= names.count) {
    dispatch_async(dispatch_get_main_queue(), ^{ done(false); });
    return;
  }
  NSString* name = [names[next] stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet];
  NSURL* url = [NSURL URLWithString:[NSString stringWithFormat:@"https://raw.githubusercontent.com/libretro-thumbnails/Microsoft_-_Xbox/"
                                                               @"master/Named_Boxarts/%@.png", name]];
  [[NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData* data, NSURLResponse* response, NSError*) {
    const NSInteger code = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse*)response).statusCode : 0;
    if (code == 200 && data.length && [UIImage imageWithData:data] && [data writeToFile:target atomically:YES]) {
      dispatch_async(dispatch_get_main_queue(), ^{ done(true); });
    } else {
      AskForCover(names, next + 1, target, done);
    }
  }] resume];
}

// Box art from the libretro thumbnail collection (its GitHub copy), one game at a time; a game whose names are all
// unknown there is not asked for again this session.
void FetchCovers() {
  static NSMutableSet<NSString*>* const tried = [NSMutableSet set];
  if (g_fetching) {
    return;
  }
  NSDictionary* wanted = nil;
  for (NSDictionary* game in g_games) {
    if (!game[@"cover"] && ![tried containsObject:game[@"path"]]) {
      wanted = game;
      break;
    }
  }
  if (!wanted) {
    return;
  }
  g_fetching = true;
  [tried addObject:wanted[@"path"]];
  NSString* target = [Folder(g_library, @"Covers") stringByAppendingPathComponent:[NSString stringWithFormat:@"%08X.png", [wanted[@"number"] unsignedIntValue]]];
  AskForCover(CoverNames(wanted), 0, target, ^(bool found) {
    g_fetching = false;
    if (found) {
      NSMutableArray* games = [g_games mutableCopy];
      for (NSUInteger i = 0; i < games.count; ++i) {
        if ([games[i][@"path"] isEqualToString:wanted[@"path"]]) {
          NSMutableDictionary* game = [games[i] mutableCopy];
          game[@"cover"] = target;
          games[i] = game;
        }
      }
      g_games = games;
      SaveGames();
      [g_host emulatorGamesChanged];
    }
    FetchCovers();
  });
}

UIImage* TilePicture(NSString* symbol, NSString* title) {
  const CGSize size = CGSizeMake(600, 900);
  return [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext* context) {
    // All of it in the middle: some shelves show a square.
    NSArray* colors = @[ (id)[UIColor colorWithRed:0.09 green:0.16 blue:0.10 alpha:1].CGColor, (id)[UIColor colorWithRed:0.04 green:0.06 blue:0.05 alpha:1].CGColor ];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, nullptr);
    CGContextDrawLinearGradient(context.CGContext, gradient, CGPointZero, CGPointMake(0, size.height), 0);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);
    const auto sign = [&](NSString* name, CGFloat points, UIColor* color, CGFloat y) {
      UIImage* image = [[UIImage systemImageNamed:name withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:points weight:UIImageSymbolWeightSemibold]]
          imageWithTintColor:color renderingMode:UIImageRenderingModeAlwaysOriginal];
      [image drawAtPoint:CGPointMake((size.width - image.size.width) / 2, y - image.size.height / 2)];
    };
    const auto text = [&](NSString* words, CGFloat points, UIColor* color, CGFloat y) {
      NSAttributedString* line = [[NSAttributedString alloc] initWithString:words
          attributes:@{NSFontAttributeName : [UIFont systemFontOfSize:points weight:UIFontWeightBold], NSForegroundColorAttributeName : color}];
      [line drawAtPoint:CGPointMake((size.width - line.size.width) / 2, y)];
    };
    UIColor* const green = [UIColor colorWithRed:0.42 green:0.82 blue:0.35 alpha:1];
    sign(symbol, 170, UIColor.whiteColor, 285);
    text(title, 64, UIColor.whiteColor, 430);
    text(@"Tap to import", 40, green, 525);
    sign(@"plus.circle.fill", 70, green, 660);
  }];
}

NSArray<NSDictionary*>* Tiles() {
  NSMutableArray* tiles = [NSMutableArray array];
  const auto add = [&](NSString* path, NSString* title, NSString* note, NSString* symbol, NSString* word) {
    NSMutableDictionary* tile = [NSMutableDictionary dictionary];
    tile[XenithEmulatorGamePath] = path;
    tile[XenithEmulatorGameConsoleName] = @"Xbox";
    tile[XenithEmulatorGameTitle] = title;
    tile[XenithEmulatorGameSetup] = @[ @"public.data" ];
    tile[XenithEmulatorGameNote] = note;
    static NSMutableDictionary* const drawn = [NSMutableDictionary dictionary];
    drawn[path] = drawn[path] ?: UIImagePNGRepresentation(TilePicture(symbol, word));
    tile[XenithEmulatorGameIcon] = drawn[path];
    [tiles addObject:tile];
  };
  if (!There(BootRom())) {
    add(kBootRomTile, @"Import Boot ROM", @"Your console's MCPX boot ROM, 512 bytes", @"cpu.fill", @"Boot ROM");
  }
  if (!There(Bios())) {
    add(kBiosTile, @"Import BIOS", @"Your console's BIOS, 256 KB to 1 MB", @"memorychip.fill", @"BIOS");
  }
  return tiles;
}

NSString* Plain(NSString* path) {
  path = path.stringByStandardizingPath;
  return [path hasPrefix:@"/private/"] ? [path substringFromIndex:8] : path;
}

// Copied in pieces, so that the progress is known and a copy that breaks off leaves nothing. An own file is moved.
NSString* Bring(NSURL* file, NSString* target, bool inside, void (^progress)(double)) {
  NSFileManager* files = NSFileManager.defaultManager;
  NSError* error = nil;
  if (inside) {
    return [files moveItemAtPath:file.path toPath:target error:&error] ? nil : error.localizedDescription ?: @"The file could not be moved.";
  }
  NSString* part = [target stringByAppendingString:@".part"];
  FILE* from = fopen(file.fileSystemRepresentation, "rb");
  FILE* to = fopen(part.fileSystemRepresentation, "wb");
  bool good = from && to;
  if (good) {
    fseeko(from, 0, SEEK_END);
    const double all = double(std::max<off_t>(ftello(from), 1));
    fseeko(from, 0, SEEK_SET);
    std::vector<char> piece(8 << 20);
    double done = 0, told = 0;
    while (const size_t got = fread(piece.data(), 1, piece.size(), from)) {
      if (fwrite(piece.data(), 1, got, to) != got) {
        good = false;
        break;
      }
      done += double(got);
      if (done / all - told > 0.01) {
        told = done / all;
        const double now = told;
        dispatch_async(dispatch_get_main_queue(), ^{ progress(now); });
      }
    }
    good = good && !ferror(from) && done == all;
  }
  if (from) {
    fclose(from);
  }
  if (to) {
    good = fclose(to) == 0 && good;
  }
  if (!good || rename(part.fileSystemRepresentation, target.fileSystemRepresentation) != 0) {
    [files removeItemAtPath:part error:nil];
    return @"The file could not be copied. Is there room on the phone?";
  }
  return nil;
}

}  // namespace

namespace xbox {

NSString* Folder(NSString* parent, NSString* name) {
  NSString* path = name.length ? [parent stringByAppendingPathComponent:name] : parent;
  [NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];
  return path;
}

void Trace(NSString* line) {
  NSString* text = [@"xbox: " stringByAppendingString:line];
  if (NSThread.isMainThread) {
    [g_host emulatorLog:text];
  } else {
    dispatch_async(dispatch_get_main_queue(), ^{ [g_host emulatorLog:text]; });
  }
}

UIWindowScene* ActiveScene() {
  UIWindowScene* found = nil;
  for (UIScene* scene in UIApplication.sharedApplication.connectedScenes) {
    if ([scene isKindOfClass:UIWindowScene.class] && [scene.session.role isEqualToString:UIWindowSceneSessionRoleApplication] &&
        (!found || scene.activationState == UISceneActivationStateForegroundActive)) {
      found = (UIWindowScene*)scene;
    }
  }
  return found;
}

}  // namespace xbox

@implementation XenithXbox

+ (void)openWithDocuments:(NSURL*)documents library:(NSURL*)library host:(id<XenithEmulatorHost>)host {
  g_documents = Folder(documents.path, nil);
  g_library = Folder(library.path, nil);
  g_host = host;
  g_games = Rebased([NSArray arrayWithContentsOfFile:GamesFile()] ?: @[]);
}

+ (BOOL)needsJIT { return YES; }

+ (NSArray<NSDictionary<XenithEmulatorGameKey, id>*>*)games {
  NSMutableArray* list = [Tiles() mutableCopy];
  for (NSDictionary* game in g_games) {
    NSMutableDictionary* entry = [NSMutableDictionary dictionary];
    entry[XenithEmulatorGamePath] = game[@"path"];
    entry[XenithEmulatorGameConsoleName] = @"Xbox";
    entry[XenithEmulatorGameTitle] = game[@"title"];
    entry[XenithEmulatorGameID] = game[@"id"];
    entry[XenithEmulatorGameDiscs] = @1;
    entry[XenithEmulatorGameExternal] = @NO;
    if (NSString* picture = game[@"cover"] ?: game[@"own"]) {
      entry[XenithEmulatorGameIcon] = [NSData dataWithContentsOfFile:picture];
    }
    [list addObject:entry];
  }
  return list;
}

+ (void)refreshGames:(void (^)(void))done {
  NSMutableDictionary* known = [NSMutableDictionary dictionary];
  for (NSDictionary* game in g_games) {
    known[game[@"path"]] = game;
  }
  NSString* folder = GamesFolder();
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    NSMutableArray* games = [NSMutableArray array];
    NSArray* names = [[NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil] sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
    for (NSString* name in names) {
      if (![@[ @"iso", @"xiso" ] containsObject:name.pathExtension.lowercaseString]) {
        continue;
      }
      NSString* path = [folder stringByAppendingPathComponent:name];
      NSDictionary* game = known[path];
      if (!game || [game[@"size"] unsignedLongLongValue] != [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil].fileSize) {
        NSMutableDictionary* fresh = [Describe(path) mutableCopy];
        fresh[@"cover"] = [fresh[@"number"] isEqual:game[@"number"]] ? game[@"cover"] : nil;
        game = fresh;
      }
      if (game) {
        [games addObject:game];
      }
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      g_games = games;
      SaveGames();
      FetchCovers();
      if (done) {
        done();
      }
    });
  });
}

+ (void)pictureOf:(NSString*)path wide:(BOOL)wide done:(void (^)(UIImage*))done {
  NSDictionary* game = InfoOf(path);
  NSString* file = wide ? nil : game[@"cover"] ?: game[@"own"];
  UIImage* picture = file ? [UIImage imageWithContentsOfFile:file] : nil;
  if (!wide && !game) {
    for (NSDictionary* tile in Tiles()) {
      picture = [tile[XenithEmulatorGamePath] isEqualToString:path] ? [UIImage imageWithData:tile[XenithEmulatorGameIcon]] : picture;
    }
  }
  dispatch_async(dispatch_get_main_queue(), ^{ done(picture); });
}

// Decided by what is on the disc: a console's other discs, and the Xbox 360's, have the same ending.
+ (BOOL)takesFile:(NSURL*)file {
  if (![@[ @"iso", @"xiso" ] containsObject:file.pathExtension.lowercaseString]) {
    return NO;
  }
  const BOOL reading = [file startAccessingSecurityScopedResource];
  const BOOL takes = ReadGame(Path(file.path), false).has_value();
  if (reading) {
    [file stopAccessingSecurityScopedResource];
  }
  return takes;
}

+ (void)addFile:(NSURL*)file progress:(void (^)(double))progress done:(void (^)(NSString*))done {
  [self add:file as:nil progress:progress done:done];
}

+ (void)addFile:(NSURL*)file forSetup:(NSString*)item progress:(void (^)(double))progress done:(void (^)(NSString*))done {
  [self add:file as:item progress:progress done:done];
}

+ (void)add:(NSURL*)file as:(NSString*)item progress:(void (^)(double))progress done:(void (^)(NSString*))done {
  NSString* folder = GamesFolder();
  NSString* documents = Plain(NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject);
  NSString* path = Plain(file.path);
  void (^tell)(double) = progress ?: ^(double) {};
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    const BOOL reading = [file startAccessingSecurityScopedResource];
    NSString* problem = nil;
    if (item) {
      const bool rom = [item isEqualToString:kBootRomTile];
      const char* wrong = rom ? BootRomProblem(Path(path)) : FlashProblem(Path(path));
      NSData* data = wrong ? nil : [NSData dataWithContentsOfFile:path];
      problem = wrong ? @(wrong) : [data writeToFile:rom ? BootRom() : Bios() atomically:YES] ? nil : @"The file could not be copied.";
    } else if (!ReadGame(Path(path), false)) {
      problem = @"This is not an original Xbox game's disc image.";
    } else if (![path hasPrefix:[Plain(folder) stringByAppendingString:@"/"]]) {
      NSString* target = [folder stringByAppendingPathComponent:path.lastPathComponent];
      const bool inside = [path hasPrefix:[documents stringByAppendingString:@"/"]];
      if (There(target)) {
        NSFileManager* files = NSFileManager.defaultManager;
        if ([files attributesOfItemAtPath:path error:nil].fileSize == [files attributesOfItemAtPath:target error:nil].fileSize) {
          if (inside) {
            [files removeItemAtPath:path error:nil];  // the same game, added before
          }
        } else {
          problem = @"Another game with this file name is there already.";
        }
      } else {
        problem = Bring(file, target, inside, tell);
      }
    }
    if (reading) {
      [file stopAccessingSecurityScopedResource];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      tell(1);
      if (problem || item) {
        done(problem);
      } else {
        [XenithXbox refreshGames:^{ done(nil); }];
      }
    });
  });
}

+ (void)play:(NSString*)path {
  NSDictionary* game = InfoOf(path);
  if (g_game || g_window) {
    return;
  }
  NSString* problem = !game || !There(path) ? @"This game's file is not there any more." : MissingFiles();
  if (!problem && !ActiveScene()) {
    problem = @"The Xbox emulator could not be started.";
  }
  if (problem) {
    [g_host emulatorGame:path needsAttention:problem];
    return;
  }
  ObserveScene();
  g_game = [path copy];
  g_info = game;
  g_screen = [XboxScreen new];
  g_screen.title = game[@"title"];
  g_screen.menuRows = ^(XboxMenu* (^menu)(void)) { return GameRows(menu); };
  g_screen.quit = ^{ End(nil); };
  CAMetalLayer* layer = g_screen.layer;
  ShowWindow(g_screen);
  [g_host emulatorGameStarts:g_game];
  Status(@"Starting…");
  XboxScreen* screen = g_screen;
  auto start = std::make_shared<Start>();
  start->layer = layer;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    NSString* wrong = Prepare(game, *start);
    dispatch_async(dispatch_get_main_queue(), ^{
      if (g_screen != screen || g_ending) {
        return;  // cancelled
      }
      if (wrong) {
        End(wrong);
        return;
      }
      StartConsole(*start, ^(NSString* what) { Status(what); }, ^{
        [screen playing:YES];
        if (UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) {
          PauseConsole(true, false);
        } else {
          SetSound(true);
        }
        Watch();
      }, ^(NSString* why) { End(why); });
    });
  });
}

+ (void)quit { End(nil); }

+ (BOOL)isRunning { return g_game != nil; }

+ (UIInterfaceOrientationMask)orientations { return g_game ? UIInterfaceOrientationMaskAllButUpsideDown : 0; }

+ (void)open:(XboxPage* (^)(XboxMenu* (^menu)(void)))make closed:(void (^)(void))closed {
  void (^ended)(void) = closed ?: ^{};
  if (g_game || g_window || !ActiveScene()) {
    dispatch_async(dispatch_get_main_queue(), ended);
    return;
  }
  XboxScreen* screen = [XboxScreen new];
  __weak XboxScreen* weakly = screen;
  screen.page = make(^{ return weakly.menu; });
  screen.closed = ^{
    HideWindow();
    ended();
  };
  ShowWindow(screen);
}

+ (void)openSettingsClosed:(void (^)(void))closed {
  [self open:^(XboxMenu* (^menu)(void)) {
    return [XboxPage title:@"Xbox" rows:^{
      NSMutableArray<XboxRow*>* rows = [NSMutableArray array];
      [rows addObjectsFromArray:PictureRows(menu, nil)];
      [rows addObjectsFromArray:ConsoleRows(menu)];
      [rows addObject:[XboxRow heading:@"From your own console"]];
      for (const bool rom : {true, false}) {
        NSString* file = rom ? BootRom() : Bios();
        const bool there = There(file);
        XboxRow* row = [XboxRow title:rom ? @"Boot ROM" : @"BIOS" symbol:rom ? @"cpu" : @"memorychip" value:there ? @"Remove" : @"Not imported"
                               action:there ? ^{
          [NSFileManager.defaultManager removeItemAtPath:file error:nil];
          [g_host emulatorGamesChanged];
          [menu() reload];
        } : (void (^)(void))nil];
        row.detail = there ? @"Once removed, another can be imported with its tile in the library." : @"Import it with its tile in the library.";
        [rows addObject:row];
      }
      [rows addObject:[XboxRow heading:@"LB, RB and Menu held together open the menu of a game with a controller. The Black and White buttons are RB and LB."]];
      return rows;
    }];
  } closed:closed];
}

+ (void)openGame:(NSString*)path closed:(void (^)(void))closed {
  NSDictionary* game = InfoOf(path);
  if (!game) {
    if (closed) {
      dispatch_async(dispatch_get_main_queue(), closed);
    }
    return;
  }
  [self open:^(XboxMenu* (^menu)(void)) {
    return [XboxPage title:game[@"title"] rows:^{
      NSMutableArray<XboxRow*>* rows = [NSMutableArray array];
      const uint32_t regions = [game[@"regions"] unsignedIntValue];
      NSMutableArray* places = [NSMutableArray array];
      for (const auto& [bit, name] : std::initializer_list<std::pair<uint32_t, NSString*>>{{kNorthAmerica, @"America"}, {kElsewhere, @"Europe"}, {kJapan, @"Japan"}}) {
        if (regions & bit) {
          [places addObject:name];
        }
      }
      [rows addObject:[XboxRow title:@"Title ID" symbol:nil value:game[@"id"] action:nil]];
      if (places.count) {
        [rows addObject:[XboxRow title:@"Made for" symbol:nil value:[places componentsJoinedByString:@", "] action:nil]];
      }
      const unsigned long long size = [NSFileManager.defaultManager attributesOfItemAtPath:DiskOf(game) error:nil].fileSize;
      NSDictionary* states = [NSDictionary dictionaryWithContentsOfFile:StatesFile(game)];
      [rows addObject:[XboxRow title:@"Hard Disk" symbol:nil
                               value:size ? [NSByteCountFormatter stringFromByteCount:(long long)size countStyle:NSByteCountFormatterCountStyleFile] : @"None yet" action:nil]];
      [rows addObject:[XboxRow title:@"Save States" symbol:nil value:@(states.count).stringValue action:nil]];
      if (size) {
        XboxRow* row = [XboxRow title:@"Delete Saves and Hard Disk" symbol:@"trash" value:nil action:^{
          [menu() push:[XboxPage title:@"Delete all saves of this game?" rows:^{
            XboxRow* sure = [XboxRow title:@"Delete" symbol:@"trash" value:nil action:^{
              const BOOL gone = [NSFileManager.defaultManager removeItemAtPath:SavesOf(game) error:nil];
              [menu() pop];
              [menu() say:gone ? @"Deleted" : @"The saves could not be deleted."];
            }];
            sure.danger = YES;
            return @[ [XboxRow heading:@"Its saves and its save states go for good. The game stays."], sure,
                      [XboxRow title:@"Keep" symbol:nil value:nil action:^{ [menu() pop]; }] ];
          }]];
        }];
        row.danger = YES;
        [rows addObject:row];
      }
      return rows;
    }];
  } closed:closed];
}

@end
