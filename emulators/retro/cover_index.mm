#import "cover_index.h"

#include <algorithm>
#include <cstring>
#include <map>
#include <set>
#include <string>

namespace xr {
namespace {

NSString* Str(const char* text) { return @(text); }

// The words of a title that tell games apart: "Legend of Zelda, The - Majora's Mask 3D (USA)" and
// "The Legend of Zelda: Majora's Mask 3D" have the same ones.
std::set<std::string> Words(NSString* title) {
  NSString* text = [title stringByReplacingOccurrencesOfString:@"[\\(\\[][^\\)\\]]*[\\)\\]]" withString:@" "
                                                       options:NSRegularExpressionSearch range:NSMakeRange(0, title.length)];
  text = [text stringByReplacingOccurrencesOfString:@"^\\s*\\d{4}\\s+-\\s+" withString:@""  // a release list's number
                                            options:NSRegularExpressionSearch range:NSMakeRange(0, text.length)];
  text = [text stringByFoldingWithOptions:NSDiacriticInsensitiveSearch | NSCaseInsensitiveSearch | NSWidthInsensitiveSearch
                                   locale:[NSLocale localeWithLocaleIdentifier:@"en_US"]];
  for (NSString* sign in @[ @"'", @"’", @"." ]) {
    text = [text stringByReplacingOccurrencesOfString:sign withString:@""];
  }
  static const std::set<std::string> small{"the", "a", "an", "of", "and", "for", "in", "to"};
  static const std::map<std::string, std::string> roman{{"ii", "2"}, {"iii", "3"}, {"iv", "4"}, {"vi", "6"}, {"vii", "7"},
                                                        {"viii", "8"}, {"ix", "9"}, {"xi", "11"}, {"xii", "12"}, {"xiii", "13"}};
  std::set<std::string> words, all;
  for (NSString* each in [text componentsSeparatedByCharactersInSet:NSCharacterSet.alphanumericCharacterSet.invertedSet]) {
    if (!each.length) {
      continue;
    }
    std::string word = each.UTF8String;
    if (const auto number = roman.find(word); number != roman.end()) {
      word = number->second;
    }
    all.insert(word);
    if (!small.count(word)) {
      words.insert(word);
    }
  }
  return words.empty() ? all : words;
}

double Alike(const std::set<std::string>& one, const std::set<std::string>& other) {
  if (one.empty() || other.empty()) {
    return 0;
  }
  size_t shared = 0;
  bool numbers = true;
  const auto number = [](const std::string& word) { return std::all_of(word.begin(), word.end(), [](char c) { return c >= '0' && c <= '9'; }); };
  for (const std::string& word : one) {
    other.count(word) ? void(++shared) : void(numbers = numbers && !number(word));
  }
  for (const std::string& word : other) {
    numbers = numbers && (one.count(word) || !number(word));
  }
  const double alike = 2.0 * double(shared) / double(one.size() + other.size());
  return numbers ? alike : alike * 0.7;
}

// Between editions of one game: the American one, then the European; no demo, no pirate copy.
int Edition(NSString* name) {
  for (NSString* tag in @[ @"(Demo", @"(Beta", @"(Proto", @"(Sample", @"(Pirate", @"(Unl", @"(Hack", @"(Kiosk" ]) {
    if ([name containsString:tag]) {
      return 4;
    }
  }
  return [name containsString:@"USA"] ? 0 : [name containsString:@"World"] ? 1 : [name containsString:@"Europe"] ? 2 : 3;
}

dispatch_queue_t Queue() {
  static dispatch_queue_t queue = dispatch_queue_create("xenith.covers", dispatch_queue_attr_make_with_qos_class(
      DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
  return queue;
}

struct Entry {
  NSString* name;
  NSString* code;
  std::set<std::string> words;
};

// A list, one name a line, `code\tname` in GameTDB's: from Caches, or from where it is made of an answer by `read`.
void List(NSString* id, NSURL* url, NSString* (^read)(NSData*), void (^done)(const std::vector<Entry>&)) {
  static std::map<std::string, std::vector<Entry>> kept;  // on the queue
  dispatch_async(Queue(), ^{
    const std::string key = id.UTF8String;
    if (const auto found = kept.find(key); found != kept.end()) {
      done(found->second);
      return;
    }
    NSString* folder = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject
        stringByAppendingPathComponent:@"CoverLists"];
    NSString* file = [folder stringByAppendingPathComponent:[id stringByAppendingString:@".txt"]];
    void (^use)(NSString*) = ^(NSString* text) {
      std::vector<Entry> entries;
      for (NSString* line in [text componentsSeparatedByString:@"\n"]) {
        const NSRange tab = [line rangeOfString:@"\t"];
        NSString* name = tab.location == NSNotFound ? line : [line substringFromIndex:NSMaxRange(tab)];
        if (name.length) {
          entries.push_back({name, tab.location == NSNotFound ? nil : [line substringToIndex:tab.location], Words(name)});
        }
      }
      if (!entries.empty()) {
        if (kept.size() > 3) {
          kept.clear();
        }
        kept[key] = entries;
      }
      done(entries);
    };
    NSString* old = [NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:nil];
    NSDate* made = [NSFileManager.defaultManager attributesOfItemAtPath:file error:nil].fileModificationDate;
    if (old.length && -made.timeIntervalSinceNow < 14 * 86400) {
      use(old);
      return;
    }
    [[NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData* data, NSURLResponse* response, NSError*) {
      const bool good = [response isKindOfClass:NSHTTPURLResponse.class] && ((NSHTTPURLResponse*)response).statusCode == 200;
      dispatch_async(Queue(), ^{
        NSString* text = good && data ? read(data) : nil;
        if (text.length) {
          [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
          [text writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
        use(text.length ? text : old ?: @"");
      });
    }] resume];
  });
}

void Find(const std::vector<Entry>& entries, NSString* title, size_t most, void (^done)(std::vector<CoverHit>)) {
  const std::set<std::string> wanted = Words(title);
  std::vector<CoverHit> hits;
  for (const Entry& entry : entries) {
    if (const double score = Alike(wanted, entry.words); score > 0.45) {
      hits.push_back({entry.name, entry.code, score});
    }
  }
  std::stable_sort(hits.begin(), hits.end(), [](const CoverHit& a, const CoverHit& b) {
    return a.score != b.score ? a.score > b.score : Edition(a.name) < Edition(b.name);
  });
  if (hits.size() > most) {
    hits.resize(most);
  }
  dispatch_async(dispatch_get_main_queue(), ^{ done(hits); });
}

NSString* Shelf(NSString* console) {  // GameTDB's word for it
  return @{@"nds" : @"ds", @"3ds" : @"3ds", @"wii" : @"wii", @"gamecube" : @"wii", @"wiiu" : @"wiiu", @"switch" : @"switch"}[console];
}

}  // namespace

double Alike(NSString* one, NSString* other) { return Alike(Words(one), Words(other)); }

NSString* GameCode(NSString* console, NSString* file) {
  NSFileHandle* handle = [NSFileHandle fileHandleForReadingAtPath:file];
  const auto read = [&](uint64_t at, NSUInteger size) -> NSData* {
    if (!handle || ![handle seekToOffset:at error:nil]) {
      return nil;
    }
    NSData* data = [handle readDataUpToLength:size error:nil];
    return data.length == size ? data : nil;
  };
  NSData* head = read(0, 0x200);
  if (!head) {
    return nil;
  }
  const auto* bytes = static_cast<const uint8_t*>(head.bytes);
  char code[5] = {};
  if ([console isEqualToString:@"nds"]) {
    std::memcpy(code, bytes + 0x0C, 4);
  } else if ([console isEqualToString:@"3ds"]) {
    NSData* part = head;  // an NCCH by itself, or the first one of a card
    if (std::memcmp(bytes + 0x100, "NCSD", 4) == 0) {
      uint32_t start;
      std::memcpy(&start, bytes + 0x120, 4);
      part = read(uint64_t(start) * 0x200, 0x200);
    }
    const auto* own = static_cast<const uint8_t*>(part.bytes);
    if (!own || std::memcmp(own + 0x100, "NCCH", 4) != 0 || std::memcmp(own + 0x153, "-", 1) != 0) {
      return nil;
    }
    std::memcpy(code, own + 0x156, 4);  // of "CTR-P-AREE"
  }
  for (int i = 0; i < 4; ++i) {
    if (!((code[i] >= 'A' && code[i] <= 'Z') || (code[i] >= '0' && code[i] <= '9'))) {
      return nil;
    }
  }
  return std::strcmp(code, "####") ? Str(code) : nil;
}

NSArray<NSURL*>* GameTDBCovers(NSString* console, NSString* code) {
  NSString* shelf = Shelf(console);
  if (!shelf || code.length < 4) {
    return @[];
  }
  const bool region = ![console isEqualToString:@"switch"];
  const unichar letter = [code characterAtIndex:3];
  NSString* home = letter == 'J' ? @"JA" : letter == 'K' ? @"KO" : letter == 'F' ? @"FR" : letter == 'D' ? @"DE" : letter == 'S' ? @"ES"
                 : letter == 'I' ? @"IT" : letter == 'E' || !region ? @"US" : @"EN";
  NSMutableOrderedSet<NSString*>* paths = [NSMutableOrderedSet orderedSet];
  NSArray<NSArray<NSString*>*>* kinds = [shelf isEqualToString:@"wii"] ? @[ @[ @"cover", @"png" ] ] : @[ @[ @"coverHQ", @"jpg" ], @[ @"coverM", @"jpg" ] ];
  const auto add = [&](NSString* id, NSArray<NSString*>* places) {
    for (NSString* place in places) {
      for (NSArray<NSString*>* kind in kinds) {
        [paths addObject:[NSString stringWithFormat:@"%@/%@/%@/%@.%@", shelf, kind[0], place, id, kind[1]]];
      }
    }
  };
  add(code, @[ home, @"US", @"EN" ]);
  if (region && code.length == 4) {  // the same game sold elsewhere has the other last letter
    for (NSString* other in @[ @"E", @"P" ]) {
      add([[code substringToIndex:3] stringByAppendingString:other], @[ [other isEqualToString:@"E"] ? @"US" : @"EN" ]);
    }
  }
  NSMutableArray<NSURL*>* urls = [NSMutableArray array];
  for (NSString* path in paths) {
    [urls addObject:[NSURL URLWithString:[@"https://art.gametdb.com/" stringByAppendingString:path]]];
  }
  return urls;
}

NSArray<NSString*>* CoverFolders(NSString* console) {
  static NSDictionary<NSString*, NSArray<NSString*>*>* const folders = @{
    @"nes" : @[ @"Nintendo_-_Nintendo_Entertainment_System" ],
    @"snes" : @[ @"Nintendo_-_Super_Nintendo_Entertainment_System" ],
    @"gb" : @[ @"Nintendo_-_Game_Boy" ],
    @"gbc" : @[ @"Nintendo_-_Game_Boy_Color", @"Nintendo_-_Game_Boy" ],
    @"gba" : @[ @"Nintendo_-_Game_Boy_Advance" ],
    @"nds" : @[ @"Nintendo_-_Nintendo_DS" ],
    @"3ds" : @[ @"Nintendo_-_Nintendo_3DS" ],
    @"gamecube" : @[ @"Nintendo_-_GameCube" ],
    @"wii" : @[ @"Nintendo_-_Wii" ],
    @"wiiu" : @[ @"Nintendo_-_Wii_U" ],
    @"ps1" : @[ @"Sony_-_PlayStation" ],
    @"ps2" : @[ @"Sony_-_PlayStation_2" ],
    @"psp" : @[ @"Sony_-_PlayStation_Portable" ],
    @"md" : @[ @"Sega_-_Mega_Drive_-_Genesis" ],
    @"ms" : @[ @"Sega_-_Master_System_-_Mark_III", @"Sega_-_SG-1000" ],
    @"gg" : @[ @"Sega_-_Game_Gear" ],
    @"pce" : @[ @"NEC_-_PC_Engine_-_TurboGrafx_16", @"NEC_-_PC_Engine_CD_-_TurboGrafx-CD" ],
    @"arcade" : @[ @"FBNeo_-_Arcade_Games", @"MAME" ],
    @"n64" : @[ @"Nintendo_-_Nintendo_64" ],
    @"dc" : @[ @"Sega_-_Dreamcast" ],
    @"saturn" : @[ @"Sega_-_Saturn" ],
    @"ws" : @[ @"Bandai_-_WonderSwan", @"Bandai_-_WonderSwan_Color" ],
    @"ngp" : @[ @"SNK_-_Neo_Geo_Pocket", @"SNK_-_Neo_Geo_Pocket_Color" ],
    @"vb" : @[ @"Nintendo_-_Virtual_Boy" ],
    @"lynx" : @[ @"Atari_-_Lynx" ],
    @"a26" : @[ @"Atari_-_2600" ],
    @"a78" : @[ @"Atari_-_7800" ],
    @"dos" : @[ @"DOS" ],
    @"scummvm" : @[ @"ScummVM", @"DOS" ],
  };
  return folders[console] ?: @[];
}

void FindInFolder(NSString* folder, NSString* title, size_t most, void (^done)(std::vector<CoverHit>)) {
  NSURL* url = [NSURL URLWithString:[NSString stringWithFormat:@"https://api.github.com/repos/libretro-thumbnails/%@/git/trees/"
                                                               @"master:Named_Boxarts", folder]];
  List(folder, url, ^NSString*(NSData* data) {
    NSDictionary* answer = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    NSArray* files = [answer isKindOfClass:NSDictionary.class] ? answer[@"tree"] : nil;
    NSMutableArray<NSString*>* names = [NSMutableArray array];
    for (NSDictionary* each in [files isKindOfClass:NSArray.class] ? files : @[]) {
      NSString* path = [each isKindOfClass:NSDictionary.class] ? each[@"path"] : nil;
      if ([path isKindOfClass:NSString.class] && [path hasSuffix:@".png"]) {
        [names addObject:path.stringByDeletingPathExtension];
      }
    }
    return [names componentsJoinedByString:@"\n"];
  }, ^(const std::vector<Entry>& entries) { Find(entries, title, most, done); });
}

void FindInGameTDB(NSString* console, NSString* title, size_t most, void (^done)(std::vector<CoverHit>)) {
  NSString* shelf = Shelf(console);
  if (!shelf) {
    dispatch_async(dispatch_get_main_queue(), ^{ done({}); });
    return;
  }
  NSURL* url = [NSURL URLWithString:[NSString stringWithFormat:@"https://www.gametdb.com/%@tdb.txt?LANG=EN", shelf]];
  List([@"GameTDB " stringByAppendingString:shelf], url, ^NSString*(NSData* data) {
    NSString* text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    NSMutableArray<NSString*>* lines = [NSMutableArray array];
    for (NSString* line in [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
      const NSRange is = [line rangeOfString:@" = "];
      if (is.location != NSNotFound && is.location >= 4 && is.location <= 6 && ![line hasPrefix:@"TITLES"]) {
        [lines addObject:[NSString stringWithFormat:@"%@\t%@", [line substringToIndex:is.location], [line substringFromIndex:NSMaxRange(is)]]];
      }
    }
    return [lines componentsJoinedByString:@"\n"];
  }, ^(const std::vector<Entry>& entries) { Find(entries, title, most, done); });
}

NSURL* CoverURL(NSString* folder, NSString* kind, NSString* name) {
  name = [[name componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"&*/:`<>?\\|\""]]
      componentsJoinedByString:@"_"];
  NSMutableCharacterSet* plain = [NSCharacterSet.URLPathAllowedCharacterSet mutableCopy];
  [plain removeCharactersInString:@";/"];
  return [NSURL URLWithString:[NSString stringWithFormat:@"https://raw.githubusercontent.com/libretro-thumbnails/%@/master/%@/%@.png",
                                                         folder, kind, [name stringByAddingPercentEncodingWithAllowedCharacters:plain]]];
}

UIImage* WithoutSpine(NSString* console, UIImage* picture) {
  const bool ds = [console isEqualToString:@"nds"];
  CGImageRef image = picture.CGImage;
  if (!image || (!ds && ![console isEqualToString:@"3ds"])) {
    return picture;
  }
  const size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
  if (double(w) < 1.04 * double(h) || double(w) > 1.25 * double(h)) {
    return picture;
  }
  CGImageRef front = CGImageCreateWithImageInRect(image, CGRectMake(ds ? CGFloat(w - h) : 0, 0, CGFloat(h), CGFloat(h)));
  UIImage* cut = front ? [UIImage imageWithCGImage:front] : picture;
  CGImageRelease(front);
  return cut;
}

static void Get(NSURL* url, int links, void (^done)(NSData*, UIImage*)) {
  [[NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData* data, NSURLResponse* response, NSError*) {
    const bool good = [response isKindOfClass:NSHTTPURLResponse.class] && ((NSHTTPURLResponse*)response).statusCode == 200;
    if (good && data.length < 300 && links < 4) {
      NSString* other = [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
          stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
      if ([other hasSuffix:@".png"]) {
        NSString* escaped = [other.lastPathComponent stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet];
        if (NSURL* next = escaped ? [NSURL URLWithString:escaped relativeToURL:url].absoluteURL : nil) {
          Get(next, links + 1, done);
          return;
        }
      }
    }
    UIImage* picture = good ? [UIImage imageWithData:data] : nil;
    dispatch_async(dispatch_get_main_queue(), ^{ done(picture ? data : nil, picture); });
  }] resume];
}

void GetPicture(NSURL* url, void (^done)(NSData*, UIImage*)) { Get(url, 0, done); }

}  // namespace xr
