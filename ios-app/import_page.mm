#import "import_page.h"

#include <algorithm>
#include <filesystem>
#include <set>

#import "dialogs.h"
#import "host.h"
#import "style.h"

namespace fs = std::filesystem;

NSNotificationName const ImportFilesRequested = @"XenithImportFilesRequested";

// Xenith's own files and folders in Documents.
static bool IsOwn(const fs::path& file) {
  static const std::set<std::string> kFolders = {"Games", "Emulators", "Switch", "Inbox", "logs", "Downloads"};
  static const std::set<std::string> kEndings = {".log", ".txt", ".part"};
  const std::string name = file.filename().string();
  return name.starts_with(".") || kFolders.contains(name) || kEndings.contains(file.extension().string());
}

@implementation ImportPage {
  void (^_import)(NSArray<NSURL*>*);
}

- (instancetype)initWithImport:(void (^)(NSArray<NSURL*>*))import {
  self = [super initWithTitle:@"Import"];
  _import = import;
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reload) name:UIApplicationDidBecomeActiveNotification object:nil];
  return self;
}

- (void)dealloc {
  [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)take:(NSArray<NSURL*>*)files {
  void (^import)(NSArray<NSURL*>*) = _import;
  [self dismissViewControllerAnimated:YES completion:^{ import(files); }];
}

- (void)build {
  __weak ImportPage* weakSelf = self;
  NSMutableArray<NSURL*>* files = [NSMutableArray array];
  std::error_code ec;
  std::vector<fs::path> found;
  for (const auto& entry : fs::directory_iterator(xenith::DocumentsFolder(), ec)) {
    if (!IsOwn(entry.path())) {
      found.push_back(entry.path());
    }
  }
  std::ranges::sort(found);
  [self section:@"In Xenith’s Folder" note:found.empty() ? @"Nothing to import there yet." : @"Tap one to import it."];
  for (const fs::path& file : found) {
    std::error_code gone;
    const bool folder = fs::is_directory(file, gone);
    NSURL* url = [NSURL fileURLWithPath:Str(file.string()) isDirectory:folder];
    [files addObject:url];
    [self item:Str(file.filename().string()) line:nil value:folder ? @"Folder" : ByteText(fs::file_size(file, gone)) image:nil
        action:^{ [weakSelf take:@[ url ]]; }];
  }
  NSMutableArray<UIButton*>* buttons = [NSMutableArray array];
  if (files.count > 1) {
    [buttons addObject:style::Button(@"Import All", @"square.and.arrow.down", true, ^{ [weakSelf take:files]; })];
  }
  [buttons addObject:style::Button(@"Look Again", @"arrow.clockwise", false, ^{ [weakSelf reload]; })];
  [self buttons:buttons];

  NSString* phone = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad ? @"On My iPad" : @"On My iPhone";
  NSString* name = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: @"Xenith";
  [self section:@"If Choosing Files Shows a Blank Page" note:[NSString stringWithFormat:
      @"1. Open the Files app and find your disc image, BIOS, keys or saves backup.\n"
      @"2. Hold it, tap Share and choose %@. Or tap Copy and paste it into %@ → %@.\n"
      @"3. Come back here. What you pasted is listed above.\n\n"
      @"A computer can put files there too: with a cable, in Finder or iTunes under Files.", name, phone, name]];
}
@end
