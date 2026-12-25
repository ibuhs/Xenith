// DOS programs and ScummVM's games: folders and archives of many files, told apart from consoles' games and kept as one game each.
// A DOS game is a .zip (DOSBox opens it as a drive and keeps what the game writes beside it); one of ScummVM's stays a folder.

#import "discs.h"
#import "retro.h"

#include <dlfcn.h>
#include <zlib.h>

#include <set>

namespace xr {
namespace {

bool Among(NSString* ending, NSArray<NSString*>* all) { return [all containsObject:ending.lowercaseString]; }
bool IsProgram(NSString* name) { return Among(name.pathExtension, @[ @"exe", @"com", @"bat" ]) && ![name.lastPathComponent hasPrefix:@"."]; }
bool Rubbish(NSString* name) {
  return [name hasPrefix:@"__MACOSX"] || [name.lastPathComponent hasPrefix:@"."] || [name hasPrefix:@"/"] || [name.pathComponents containsObject:@".."];
}
bool IsFolder(NSString* path) {
  BOOL folder = NO;
  return [NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&folder] && folder;
}

NSArray<NSString*>* Listed(NSString* folder) {
  NSMutableArray* names = [NSMutableArray array];
  for (NSString* name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil]) {
    if (!Rubbish(name)) {
      [names addObject:name];
    }
  }
  return names;
}

// The folder a game's files are in: what was chosen, or the only thing in it.
NSString* Inner(NSString* folder) {
  for (int depth = 0; depth < 3; ++depth) {
    NSArray<NSString*>* names = Listed(folder);
    NSString* only = names.count == 1 ? [folder stringByAppendingPathComponent:names[0]] : nil;
    if (!only || !IsFolder(only)) {
      break;
    }
    folder = only;
  }
  return folder;
}

// Endings of games ScummVM plays that have no DOS program with them (other systems' versions, or only the data files).
bool MayBeScumm(NSArray<NSString*>* names) {
  static NSSet<NSString*>* const endings = [NSSet setWithArray:@[
    @"000", @"001", @"la0", @"la1", @"lfl", @"sm0", @"sm1", @"he0", @"he1", @"flac", @"sou", @"san", @"bun", @"m4b", @"cup", @"scummvm", @"map", @"vol", @"aud",
    @"pak", @"dat", @"cab", @"clu", @"dsk", @"rsc", @"res", @"mix", @"tlj", @"xarc", @"ags", @"cft", @"dcp", @"mhk", @"clt", @"sci", @"hpf", @"z5", @"z8", @"ulx",
    @"1c", @"1", @"lec", @"gob", @"stk", @"itk", @"blb", @"rl2", @"lab", @"clm", @"toc", @"cat", @"slf", @"arc", @"bix", @"cnv", @"w32", @"dxr", @"dir", @"nfo", @"gam", @"adf",
  ]];
  for (NSString* name in names) {
    if ([endings containsObject:name.pathExtension.lowercaseString]) {
      return true;
    }
  }
  return false;
}

// Nothing in it is a cartridge, a disc or an arcade set: those folders are collections, each file a game.
bool Collection(NSArray<NSString*>* names) {
  for (NSString* name in names) {
    if (MachineFor(name.lastPathComponent) || Among(name.pathExtension, @[ @"cue", @"chd", @"gdi", @"pbp", @"m3u", @"ccd" ])) {
      return true;
    }
  }
  return false;
}

NSArray<NSString*>* NamesInZip(NSData* zip) {
  NSMutableArray* names = [NSMutableArray array];
  for (const Packed& each : FilesInZip(zip)) {
    if (!Rubbish(each.name)) {
      [names addObject:each.name];
    }
  }
  return names;
}

bool HasProgram(NSArray<NSString*>* names) {
  for (NSString* name in names) {
    if (IsProgram(name)) {
      return true;
    }
  }
  return false;
}

bool Packs(NSString* path) { return Among(path.pathExtension, @[ @"zip", @"dosz" ]); }

// A .zip whose files are stored as they are: written at the speed of a copy, and DOSBox reads any part of it at once.
class ZipWriter {
 public:
  explicit ZipWriter(NSString* path) : out_(fopen(path.fileSystemRepresentation, "wb")) {}
  ~ZipWriter() {
    if (out_) {
      fclose(out_);
    }
  }
  bool Add(NSString* name, NSString* file) {
    FILE* in = out_ ? fopen(file.fileSystemRepresentation, "rb") : nullptr;
    if (!in) {
      return false;
    }
    Entry entry{name.UTF8String, 0, 0, uint64_t(ftello(out_))};
    bool good = Head(entry, false);
    std::vector<uint8_t> piece(size_t(4) << 20);
    for (size_t read; good && (read = fread(piece.data(), 1, piece.size(), in)) > 0;) {
      entry.sum = uint32_t(crc32(entry.sum, piece.data(), uInt(read)));
      entry.size += read;
      good = fwrite(piece.data(), 1, read, out_) == read;
    }
    good = good && !ferror(in) && entry.size < kMost && entry.at < kMost;
    fclose(in);
    if (good) {  // now that its sum is known
      good = fseeko(out_, off_t(entry.at), SEEK_SET) == 0 && Head(entry, false) && fseeko(out_, 0, SEEK_END) == 0;
      entries_.push_back(entry);
    }
    return good;
  }
  bool Finish() {
    const uint64_t start = out_ ? uint64_t(ftello(out_)) : kMost;
    bool good = start < kMost && !entries_.empty() && entries_.size() < 0xFFFF;
    for (const Entry& entry : entries_) {
      good = good && Head(entry, true);
    }
    if (good) {
      const uint64_t end = uint64_t(ftello(out_));
      std::vector<uint8_t> last;
      Put(last, 0x06054b50, 4), Put(last, 0, 4), Put(last, entries_.size(), 2), Put(last, entries_.size(), 2);
      Put(last, end - start, 4), Put(last, start, 4), Put(last, 0, 2);
      good = end < kMost && fwrite(last.data(), 1, last.size(), out_) == last.size();
    }
    if (out_) {
      good = fclose(out_) == 0 && good;
      out_ = nullptr;
    }
    return good;
  }

 private:
  static constexpr uint64_t kMost = 0xFFFFFFFF;
  struct Entry {
    std::string name;
    uint32_t sum;
    uint64_t size, at;
  };
  static void Put(std::vector<uint8_t>& to, uint64_t value, int bytes) {
    for (int i = 0; i < bytes; ++i) {
      to.push_back(uint8_t(value >> (8 * i)));
    }
  }
  bool Head(const Entry& entry, bool central) {
    std::vector<uint8_t> head;
    Put(head, central ? 0x02014b50 : 0x04034b50, 4);
    if (central) {
      Put(head, 20, 2);
    }
    Put(head, 20, 2), Put(head, 0x800, 2), Put(head, 0, 2), Put(head, 0, 2), Put(head, 0x5021, 2);  // names in UTF-8; stored; 1 January 2020
    Put(head, entry.sum, 4), Put(head, entry.size, 4), Put(head, entry.size, 4), Put(head, entry.name.size(), 2), Put(head, 0, 2);
    if (central) {
      Put(head, 0, 2), Put(head, 0, 2), Put(head, 0, 2), Put(head, 0, 4), Put(head, entry.at, 4);
    }
    head.insert(head.end(), entry.name.begin(), entry.name.end());
    return fwrite(head.data(), 1, head.size(), out_) == head.size();
  }
  FILE* out_;
  std::vector<Entry> entries_;
};

NSArray<NSString*>* AllIn(NSString* folder) {
  NSMutableArray* files = [NSMutableArray array];
  NSDirectoryEnumerator* all = [NSFileManager.defaultManager enumeratorAtPath:folder];
  for (NSString* name in all) {
    if ([name.lastPathComponent hasPrefix:@"."]) {
      [all skipDescendants];
    } else if ([all.fileAttributes.fileType isEqualToString:NSFileTypeRegular]) {
      [files addObject:name];
    }
  }
  return files;
}

double SizeIn(NSString* folder) {
  double all = 0;
  for (NSString* name in AllIn(folder)) {
    all += double([[NSFileManager.defaultManager attributesOfItemAtPath:[folder stringByAppendingPathComponent:name] error:nil] fileSize]);
  }
  return all;
}

NSString* CleanName(NSString* name) {
  name = [[name componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/:\\*?\"<>|"]] componentsJoinedByString:@" "];
  name = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  while ([name hasPrefix:@"."]) {
    name = [name substringFromIndex:1];
  }
  return name.length ? name : @"Game";
}

}  // namespace

bool IsProgramZip(NSString* path) {
  static NSMutableDictionary<NSString*, NSNumber*>* const known = [NSMutableDictionary dictionary];
  if (!Packs(path) || !MachineNamed(@"dos")) {
    return false;
  }
  if (Among(path.pathExtension, @[ @"dosz" ])) {
    return true;
  }
  NSDictionary* file = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
  NSString* key = [NSString stringWithFormat:@"%@ %llu %@", path, file.fileSize, file.fileModificationDate];
  @synchronized(known) {
    if (NSNumber* before = known[key]) {
      return before.boolValue;
    }
  }
  bool is = false;
  @autoreleasepool {
    NSArray<NSString*>* names = IsArcade(path) ? @[] : NamesInZip([NSData dataWithContentsOfFile:path options:NSDataReadingMappedAlways error:nil]);
    is = !Collection(names) && (HasProgram(names) || MayBeScumm(names));
  }
  @synchronized(known) {
    known[key] = @(is);
  }
  return is;
}

bool TakesFolder(NSURL* folder) {
  if (!MachineNamed(@"dos")) {
    return false;
  }
  if (!IsFolder(folder.path)) {
    return IsProgramZip(folder.path);
  }
  NSArray<NSString*>* names = Listed(Inner(folder.path));
  return !Collection(names) && (HasProgram(names) || MayBeScumm(names));
}

void BringScummFiles() {  // its fonts, themes and what some engines need: read from the system folder
  NSFileManager* files = NSFileManager.defaultManager;
  NSString* from = [Part().bundlePath stringByAppendingPathComponent:@"System/scummvm"];
  NSString* to = Folder(SystemFolder(*MachineNamed(@"scummvm")), @"scummvm");
  NSString* mark = [NSString stringWithFormat:@"%g", SizeIn(from)];
  NSString* made = [to stringByAppendingPathComponent:@".xenith"];
  if (!IsFolder(from) || [[NSString stringWithContentsOfFile:made encoding:NSUTF8StringEncoding error:nil] isEqualToString:mark]) {
    return;
  }
  bool whole = true;
  for (NSString* name in AllIn(from)) {
    NSString* target = [to stringByAppendingPathComponent:name];
    Folder(target.stringByDeletingLastPathComponent, @"");
    [files removeItemAtPath:target error:nil];
    whole = [files copyItemAtPath:[from stringByAppendingPathComponent:name] toPath:target error:nil] && whole;
  }
  if (whole) {
    [mark writeToFile:made atomically:YES encoding:NSUTF8StringEncoding error:nil];
  }
}

ScummGame ScummIn(NSString* folder) {
  ScummGame game{nil, nil};
  if (!MachineNamed(@"scummvm")) {
    return game;
  }
  __block bool asked = false;
  ScummGame* const to = &game;  // this thread waits below
  while (!asked) {
    dispatch_sync(dispatch_get_main_queue(), ^{
      if (g_run) {
        return;  // a game is played, and the core could be the one: this import waits for its end
      }
      asked = true;
      BringScummFiles();
      BorrowCore(*MachineNamed(@"scummvm"), [&, to](Core& core) {
        const auto detect = reinterpret_cast<int (*)(const char*, char*, size_t)>(dlsym(core.library, "xenith_scummvm_detect"));
        std::vector<char> text(size_t(64) << 10);
        const int found = detect ? detect(folder.fileSystemRepresentation, text.data(), text.size()) : -1;
        NSString* lines = found > 0 ? @(text.data()) : @"";
        for (NSString* line in [lines componentsSeparatedByString:@"\n"]) {
          NSArray<NSString*>* parts = [line componentsSeparatedByString:@"\t"];
          if (parts.count < 6 || !Among(parts[5], @[ @"stable", @"testing" ])) {
            continue;
          }
          NSString* notes = parts.count > 6 ? parts[6] : @"";
          if (![notes containsString:@"addon"] && ![notes containsString:@"unknown"]) {
            *to = {parts[0], parts[1]};
            break;
          }
        }
        Trace([NSString stringWithFormat:@"ScummVM knows %d games in %@%@", found, folder.lastPathComponent, to->id ? [@": " stringByAppendingString:to->id] : @""]);
      });
    });
    if (!asked) {
      [NSThread sleepForTimeInterval:1];
    }
  }
  return game;
}

bool ImportProgram(NSURL* file, Import& result, void (^tell)(double share)) {
  if (!TakesFolder(file)) {
    return false;
  }
  NSFileManager* files = NSFileManager.defaultManager;
  NSString* roms = Folder(g_documents, @"ROMs");
  NSString* aside = Folder(roms, [@"." stringByAppendingString:NSUUID.UUID.UUIDString]);
  NSString* name = CleanName(IsFolder(file.path) ? file.lastPathComponent : file.lastPathComponent.stringByDeletingPathExtension);
  const auto finish = [&](NSString* problem) {
    [files removeItemAtPath:aside error:nil];
    if (problem) {
      [result.problems addObject:problem];
    }
    return true;
  };
  NSString* const no_room = [NSString stringWithFormat:@"%@ could not be copied. Is there room for it?", file.lastPathComponent];

  // Its files in a folder: ScummVM looks at them there.
  NSString* source = file.path;
  const bool packed = !IsFolder(file.path);
  if (packed) {
    source = Folder(aside, @"files");
    NSData* zip = [NSData dataWithContentsOfURL:file options:NSDataReadingMappedAlways error:nil];
    const std::vector<Packed> inside = FilesInZip(zip);
    double all = 0, done = 0;
    for (const Packed& each : inside) {
      all += double(each.size);
    }
    NSNumber* room = nil;
    [[NSURL fileURLWithPath:roms] getResourceValue:&room forKey:NSURLVolumeAvailableCapacityForImportantUsageKey error:nil];
    if (room && all + (100 << 20) > room.doubleValue) {
      return finish(no_room);
    }
    for (const Packed& each : inside) {
      @autoreleasepool {
        if (Rubbish(each.name)) {
          continue;
        }
        NSString* to = [source stringByAppendingPathComponent:each.name];
        Folder(to.stringByDeletingLastPathComponent, @"");
        if (!UnpackTo(zip, each, to)) {
          return finish([NSString stringWithFormat:@"%@ could not be unpacked. It may be damaged, or there is no room for it.", file.lastPathComponent]);
        }
        tell((done += double(each.size)) / MAX(1.0, all) * 0.7);
      }
    }
  }
  source = Inner(source);
  const ScummGame scumm = ScummIn(source);
  if (scumm.id) {
    NSString* title = CleanName(scumm.title.length ? scumm.title : name);
    NSString* target = [Folder(roms, @"scummvm") stringByAppendingPathComponent:title];
    if ([files fileExistsAtPath:target]) {
      return finish([NSString stringWithFormat:@"%@ is already there.", title]);
    }
    NSString* made = [aside stringByAppendingPathComponent:@"game"];
    const bool moved = packed ? [files moveItemAtPath:source toPath:made error:nil] : [files copyItemAtPath:source toPath:made error:nil];
    NSString* start = [made stringByAppendingPathComponent:[title stringByAppendingPathExtension:@"scummvm"]];
    if (!moved || ![scumm.id writeToFile:start atomically:YES encoding:NSUTF8StringEncoding error:nil] || ![files moveItemAtPath:made toPath:target error:nil]) {
      return finish(no_room);
    }
    ++result.added;
    tell(1);
    return finish(nil);
  }
  NSArray<NSString*>* all = AllIn(source);
  if (!HasProgram(all)) {
    return finish([NSString stringWithFormat:@"%@ has no DOS program in it, and ScummVM does not know it as a game.", file.lastPathComponent]);
  }
  NSString* target = [Folder(roms, @"dos") stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"zip"]];
  if ([files fileExistsAtPath:target]) {
    return finish([NSString stringWithFormat:@"Another game is already called %@. Rename the file first.", target.lastPathComponent]);
  }
  NSString* made = [aside stringByAppendingPathComponent:@"game.zip"];
  bool good = true;
  if (packed) {
    good = Copy(file.path, made, ^(double share) { tell(0.7 + share * 0.3); });
  } else {
    ZipWriter zip(made);
    double done = 0;
    for (NSString* each in all) {
      @autoreleasepool {
        good = good && zip.Add(each, [source stringByAppendingPathComponent:each]);
        tell(++done / double(all.count));
      }
    }
    good = zip.Finish() && good;
  }
  if (!good || ![files moveItemAtPath:made toPath:target error:nil]) {
    return finish(no_room);
  }
  ++result.added;
  tell(1);
  return finish(nil);
}

}  // namespace xr
