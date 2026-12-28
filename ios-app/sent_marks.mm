#import "sent_marks.h"

#import <CommonCrypto/CommonDigest.h>

#include <algorithm>
#include <format>

namespace fs = std::filesystem;

namespace xenith {

namespace {

NSString* const kSent = @"SentGames", * const kSources = @"GameSources";

NSString* S(const std::string& text) { return [NSString stringWithUTF8String:text.c_str()] ?: @""; }
std::string T(id value) { return [value isKindOfClass:NSString.class] ? [value UTF8String] : ""; }
NSUserDefaults* Defaults() { return NSUserDefaults.standardUserDefaults; }

SentMark Read(const std::string& game, NSDictionary* one) {
  return {.game = game, .title = T(one[@"title"]), .drive = T(one[@"drive"]), .name = T(one[@"name"]), .share = T(one[@"share"]), .to = T(one[@"to"]),
          .when = [one[@"when"] doubleValue], .copied = bool([one[@"copied"] boolValue]), .found = FoundNamed(one[@"found"]), .detail = T(one[@"detail"]),
          .checked = [one[@"checked"] doubleValue]};
}
NSDictionary* Written(const SentMark& mark) {
  return @{@"title" : S(mark.title), @"drive" : S(mark.drive), @"name" : S(mark.name), @"share" : S(mark.share), @"to" : S(mark.to), @"when" : @(mark.when),
           @"copied" : @(mark.copied), @"found" : FoundName(mark.found), @"detail" : S(mark.detail), @"checked" : @(mark.checked)};
}

std::vector<SentMark> Noted(const std::string& game) {
  std::vector<SentMark> all;
  NSArray* sent = [Defaults() dictionaryForKey:kSent][S(game)];
  for (NSDictionary* one in [sent isKindOfClass:NSArray.class] ? sent : @[]) {
    all.push_back(Read(game, one));
  }
  return all;
}

void Store(const std::string& game, const std::vector<SentMark>& marks) {
  NSMutableDictionary* sent = [[Defaults() dictionaryForKey:kSent] mutableCopy] ?: [NSMutableDictionary dictionary];
  NSMutableArray* all = [NSMutableArray array];
  for (const SentMark& mark : marks) {
    [all addObject:Written(mark)];
  }
  sent[S(game)] = all.count ? all : nil;
  [Defaults() setObject:sent forKey:kSent];
}

fs::path ListOf(const SentMark& mark) {
  const std::string key = mark.Key();
  uint8_t digest[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256(key.data(), CC_LONG(key.size()), digest);
  std::string name;
  for (int i = 0; i < 16; ++i) {
    name += std::format("{:02x}", digest[i]);
  }
  return BackupsFolder() / "files" / (name + ".json");
}

}  // namespace

fs::path BackupsFolder() {
  static const fs::path root = [] {
    NSURL* support = [NSFileManager.defaultManager URLForDirectory:NSApplicationSupportDirectory inDomain:NSUserDomainMask appropriateForURL:nil create:YES error:nil];
    NSURL* folder = [support URLByAppendingPathComponent:@"Backups" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:[folder URLByAppendingPathComponent:@"files"] withIntermediateDirectories:YES attributes:nil error:nil];
    [folder setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
    return fs::path(folder.fileSystemRepresentation);
  }();
  return root;
}

std::vector<SentMark> SentMarksOf(const std::string& game) {
  std::vector<SentMark> all = Noted(game);
  // Copied from a drive, or sent by a version that did not note it.
  NSDictionary* source = [Defaults() dictionaryForKey:kSources][S(game)];
  NSArray* paths = [source isKindOfClass:NSDictionary.class] ? source[@"paths"] : nil;
  if (paths.count && !std::ranges::any_of(all, [&](const SentMark& one) { return one.drive == T(source[@"drive"]) && one.share == T(source[@"share"]); })) {
    all.push_back({.game = game, .drive = T(source[@"drive"]), .share = T(source[@"share"]), .to = fs::path(T(paths[0])).parent_path().string(), .copied = true});
  }
  return all;
}

std::vector<SentMark> SentMarks() {
  NSMutableOrderedSet<NSString*>* games = [NSMutableOrderedSet orderedSet];
  for (NSString* key in @[ kSent, kSources ]) {
    [games addObjectsFromArray:[[Defaults() dictionaryForKey:key].allKeys sortedArrayUsingSelector:@selector(compare:)] ?: @[]];
  }
  std::vector<SentMark> all;
  for (NSString* game in games) {
    for (SentMark& mark : SentMarksOf(game.UTF8String)) {
      all.push_back(std::move(mark));
    }
  }
  return all;
}

void KeepMark(const SentMark& mark) {
  std::vector<SentMark> all = Noted(mark.game);
  std::erase_if(all, [&](const SentMark& one) { return one.Key() == mark.Key(); });
  all.insert(all.begin(), mark);
  Store(mark.game, all);
}

void UpdateMark(const SentMark& mark) {
  std::vector<SentMark> all = Noted(mark.game);
  const auto at = std::ranges::find_if(all, [&](const SentMark& one) { return one.Key() == mark.Key(); });
  if (at != all.end()) {
    *at = mark;
  } else if (std::ranges::any_of(SentMarksOf(mark.game), [&](const SentMark& one) { return one.Key() == mark.Key(); })) {
    all.push_back(mark);  // so far only known by where the game came from
  } else {
    return;  // forgotten meanwhile
  }
  Store(mark.game, all);
}

void ForgetMark(const SentMark& mark) {
  std::vector<SentMark> all = Noted(mark.game);
  std::erase_if(all, [&](const SentMark& one) { return one.Key() == mark.Key(); });
  NSMutableDictionary* sources = [[Defaults() dictionaryForKey:kSources] mutableCopy];
  NSDictionary* source = sources[S(mark.game)];
  if ([source isKindOfClass:NSDictionary.class] && T(source[@"drive"]) == mark.drive && T(source[@"share"]) == mark.share) {
    const std::string front = mark.to.empty() ? "" : mark.to + "/";
    NSArray* paths = source[@"paths"];
    if ([paths indexOfObjectPassingTest:^BOOL(NSString* path, NSUInteger, BOOL*) { return T(path).starts_with(front); }] != NSNotFound) {
      [sources removeObjectForKey:S(mark.game)];
      [Defaults() setObject:sources forKey:kSources];
    }
  }
  Store(mark.game, all);
  std::error_code ec;
  fs::remove(ListOf(mark), ec);
}

std::vector<KeptFile> MarkFiles(const SentMark& mark) {
  NSData* data = [NSData dataWithContentsOfFile:S(ListOf(mark).string())];
  return FilesFromList(data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil);
}

void KeepMarkFiles(const SentMark& mark, const std::vector<KeptFile>& files) {
  [[NSJSONSerialization dataWithJSONObject:FilesToList(files) options:0 error:nil] writeToFile:S(ListOf(mark).string()) atomically:YES];
}

std::string FolderOf(const SentMark& mark, const std::string& name) {
  const std::string front = mark.to.empty() ? "" : mark.to + "/";
  if (const std::vector<KeptFile> files = MarkFiles(mark); !files.empty() && files.front().path.starts_with(front)) {
    if (const size_t end = files.front().path.find('/', front.size()); end != std::string::npos) {
      return files.front().path.substr(0, end);
    }
  }
  return front + name;
}

}  // namespace xenith
