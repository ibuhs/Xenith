#import "added_apps.h"

#include <algorithm>
#include <memory>
#include <string>

#import "dialogs.h"
#import "host.h"
#import "style.h"

namespace xenith {

namespace {

NSString* const kAddedApps = @"XenithAddedApps";  // [{id, title, genre, year, bundle, shortcut, art}]

std::string Text(id value) { return [value isKindOfClass:NSString.class] ? [value UTF8String] : ""; }
NSString* Field(NSDictionary* entry, NSString* key) {
  return [entry[key] isKindOfClass:NSString.class] ? entry[key] : nil;
}

std::unique_ptr<Game> AddTile() {
  auto tile = std::make_unique<Game>();
  tile->id = "add-app";
  tile->app = "add";
  tile->console = "apps";
  tile->title = "Add App";
  tile->genre = "Any app on this iPhone";
  return tile;
}

std::vector<std::unique_ptr<Game>>& Owned() {
  static std::vector<std::unique_ptr<Game>> games;
  return games;
}

std::vector<const Game*>& Listed() {
  static std::vector<const Game*> listed;
  return listed;
}

// Read again after every change. The games of earlier reads are kept, so that a page still showing one stays valid.
void Load() {
  static std::unique_ptr<Game> tile = AddTile();
  Listed() = {tile.get()};
  for (NSDictionary* entry in [NSUserDefaults.standardUserDefaults arrayForKey:kAddedApps]) {
    if (![entry isKindOfClass:NSDictionary.class]) {
      continue;
    }
    auto game = std::make_unique<Game>();
    game->id = Text(entry[@"id"]);
    game->app = "launch";
    game->console = "apps";
    game->title = Text(entry[@"title"]);
    game->genre = Text(entry[@"genre"]);
    game->year = [entry[@"year"] intValue];
    game->launch = Text(entry[@"bundle"]);
    game->shortcut = Text(entry[@"shortcut"]);
    game->art = Text(entry[@"art"]);
    Listed().push_back(game.get());
    Owned().push_back(std::move(game));
  }
}

NSArray<NSDictionary*>* Saved() {
  return [NSUserDefaults.standardUserDefaults arrayForKey:kAddedApps] ?: @[];
}

void Save(NSDictionary* entry) {
  NSMutableArray* all = [NSMutableArray arrayWithArray:Saved()];
  [all filterUsingPredicate:[NSPredicate predicateWithFormat:@"id != %@", entry[@"id"]]];
  [all addObject:entry];
  [NSUserDefaults.standardUserDefaults setObject:all forKey:kAddedApps];
  Load();
  Log("added app " + Text(entry[@"id"]));
}

NSString* CoverFile(const std::string& id) {
  NSString* folder = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject
      stringByAppendingPathComponent:@"AppStoreArt"];
  return [folder stringByAppendingPathComponent:[NSString stringWithFormat:@"%s.jpg", id.c_str()]];
}

void Forget(NSString* id) {
  NSMutableArray* all = [NSMutableArray arrayWithArray:Saved()];
  [all filterUsingPredicate:[NSPredicate predicateWithFormat:@"id != %@", id]];
  [NSUserDefaults.standardUserDefaults setObject:all forKey:kAddedApps];
  [NSFileManager.defaultManager removeItemAtPath:CoverFile(id.UTF8String) error:nil];
  Load();
  Log("removed app " + std::string(id.UTF8String));
}

// The Add App tile's own picture: a plus on a dark card.
UIImage* AddPicture() {
  UIGraphicsImageRenderer* renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(300, 300)];
  return [renderer imageWithActions:^(UIGraphicsImageRendererContext* context) {
    [[UIColor colorWithWhite:0.13 alpha:1] setFill];
    UIRectFill(CGRectMake(0, 0, 300, 300));
    UIImage* plus = [UIImage systemImageNamed:@"plus.app"
                            withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:96 weight:UIImageSymbolWeightLight]];
    plus = [plus imageWithTintColor:[UIColor colorWithWhite:1 alpha:0.85] renderingMode:UIImageRenderingModeAlwaysOriginal];
    [plus drawInRect:CGRectMake(150 - plus.size.width / 2, 150 - plus.size.height / 2, plus.size.width, plus.size.height)];
  }];
}

NSString* Storefront() { return [NSLocale.currentLocale.regionCode lowercaseString] ?: @"us"; }

// Asks Apple's public App Store search: `query` is search?term=... or lookup?bundleId=a,b,...
void AskStore(NSString* path, NSArray<NSURLQueryItem*>* items, void (^answered)(NSArray<NSDictionary*>*)) {
  NSURLComponents* url = [NSURLComponents componentsWithString:[@"https://itunes.apple.com/" stringByAppendingString:path]];
  url.queryItems = [items arrayByAddingObject:[NSURLQueryItem queryItemWithName:@"country" value:Storefront()]];
  [[NSURLSession.sharedSession dataTaskWithURL:url.URL completionHandler:^(NSData* data, NSURLResponse*, NSError*) {
    NSDictionary* answer = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSArray* results = [answer isKindOfClass:NSDictionary.class] ? answer[@"results"] : nil;
    dispatch_async(dispatch_get_main_queue(), ^{ answered([results isKindOfClass:NSArray.class] ? results : @[]); });
  }] resume];
}

// What a tile is made from: the App Store's answer for an app.
NSDictionary* EntryFor(NSDictionary* app, NSString* title, NSString* bundle) {
  NSString* released = Field(app, @"releaseDate") ?: @"";
  return @{
    @"id" : [@"app-" stringByAppendingString:bundle],
    @"title" : title,
    @"genre" : Field(app, @"primaryGenreName") ?: @"App",
    @"year" : @(released.length >= 4 ? [released substringToIndex:4].intValue : 0),
    @"bundle" : bundle,
    @"art" : Field(app, @"artworkUrl512") ?: Field(app, @"artworkUrl100") ?: @"",
  };
}

void AddByShortcut(UIViewController* from, void (^added)(void)) {
  UIAlertController* ask = [UIAlertController
      alertControllerWithTitle:@"Add by Shortcut"
                       message:@"For an app that is not in the App Store. In the Shortcuts app, make a shortcut with the single "
                               @"action Open App, choosing the app; Xenith runs it by its name."
                preferredStyle:UIAlertControllerStyleAlert];
  [ask addTextFieldWithConfigurationHandler:^(UITextField* field) { field.placeholder = @"Title in Xenith"; }];
  [ask addTextFieldWithConfigurationHandler:^(UITextField* field) { field.placeholder = @"Name of the shortcut"; }];
  [ask addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  __weak UIAlertController* weakAsk = ask;
  [ask addAction:[UIAlertAction actionWithTitle:@"Add" style:UIAlertActionStyleDefault handler:^(UIAlertAction*) {
         NSString* title = [weakAsk.textFields[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
         NSString* shortcut = [weakAsk.textFields[1].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
         if (!shortcut.length) {
           return;
         }
         Save(@{@"id" : [@"shortcut-" stringByAppendingString:NSUUID.UUID.UUIDString], @"title" : title.length ? title : shortcut,
                @"genre" : @"Shortcut", @"shortcut" : shortcut});
         added();
       }]];
  [from presentViewController:ask animated:YES completion:nil];
}

}  // namespace
}  // namespace xenith

// One page for adding: well-known games on the App Store before anything is typed, the App Store's answers after.
// A tap adds an app (or takes it off again) and leaves the page open for more.
@interface AddAppPage : UIViewController <UITableViewDataSource, UITableViewDelegate, UISearchBarDelegate>
@property(nonatomic, copy) void (^changed)(void);
@end

@implementation AddAppPage {
  UISearchBar* _search;
  UITableView* _table;
  UILabel* _note;
  NSArray<NSDictionary*>* _suggested;  // App Store answers, in the order of suggested_apps.json
  NSArray<NSDictionary*>* _found;      // for what is typed; nil when nothing is
  NSCache<NSString*, UIImage*>* _icons;
  NSUInteger _asked;                   // which search an answer belongs to
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Add App";
  self.view.backgroundColor = [UIColor colorWithWhite:0.07 alpha:1];
  self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                                                         target:self
                                                                                         action:@selector(done)];
  _icons = [NSCache new];
  _search = [UISearchBar new];
  _search.placeholder = @"Search the App Store";
  _search.delegate = self;
  _search.searchBarStyle = UISearchBarStyleMinimal;
  _search.returnKeyType = UIReturnKeySearch;
  _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
  _table.dataSource = self;
  _table.delegate = self;
  _table.rowHeight = 68;
  _table.backgroundColor = UIColor.clearColor;
  _table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
  for (UIView* view in @[ _search, _table ]) {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:view];
  }
  UILayoutGuide* safe = self.view.safeAreaLayoutGuide;
  [NSLayoutConstraint activateConstraints:@[
    [_search.topAnchor constraintEqualToAnchor:safe.topAnchor],
    [_search.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:8],
    [_search.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-8],
    [_table.topAnchor constraintEqualToAnchor:_search.bottomAnchor],
    [_table.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
    [_table.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
    [_table.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
  ]];
  [self loadSuggestions];
}

- (void)loadSuggestions {
  NSData* data = [NSData dataWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"suggested_apps" ofType:@"json"]];
  NSArray* wanted = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
  if (![wanted isKindOfClass:NSArray.class] || !wanted.count) {
    return;
  }
  NSMutableOrderedSet* bundles = [NSMutableOrderedSet orderedSet];
  for (NSDictionary* entry in wanted) {
    [bundles addObject:entry[@"bundle"]];
    if (entry[@"art"]) {
      [bundles addObject:entry[@"art"]];
    }
  }
  __weak AddAppPage* weakSelf = self;
  xenith::AskStore(@"lookup", @[ [NSURLQueryItem queryItemWithName:@"bundleId" value:[bundles.array componentsJoinedByString:@","]] ],
                   ^(NSArray<NSDictionary*>* results) {
                     NSMutableDictionary* byBundle = [NSMutableDictionary dictionary];
                     for (NSDictionary* app in results) {
                       if (NSString* bundle = xenith::Field(app, @"bundleId")) {
                         byBundle[bundle] = app;
                       }
                     }
                     // Each suggestion with the store's answer for it, or for the app whose icon it borrows (a Netflix
                     // edition the store does not list); one sold in neither way here is left out.
                     NSMutableArray* rows = [NSMutableArray array];
                     for (NSDictionary* entry in wanted) {
                       NSDictionary* app = byBundle[entry[@"bundle"]] ?: (entry[@"art"] ? byBundle[entry[@"art"]] : nil);
                       if (app) {
                         [rows addObject:@{@"title" : entry[@"title"], @"bundle" : entry[@"bundle"], @"store" : app}];
                       }
                     }
                     AddAppPage* page = weakSelf;
                     if (page) {
                       page->_suggested = rows;
                       [page->_table reloadData];
                     }
                   });
}

- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  [_search becomeFirstResponder];
}

- (void)done {
  [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)searchBar:(UISearchBar*)bar textDidChange:(NSString*)text {
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(searchNow) object:nil];
  if (![text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length) {
    _found = nil;
    _asked++;
    [_table reloadData];
    return;
  }
  [self performSelector:@selector(searchNow) withObject:nil afterDelay:0.35];
}

- (void)searchBarSearchButtonClicked:(UISearchBar*)bar {
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(searchNow) object:nil];
  [self searchNow];
  [bar resignFirstResponder];
}

- (void)searchNow {
  NSString* text = [_search.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  if (!text.length) {
    return;
  }
  const NSUInteger mine = ++_asked;
  __weak AddAppPage* weakSelf = self;
  xenith::AskStore(@"search", @[ [NSURLQueryItem queryItemWithName:@"term" value:text],
                                 [NSURLQueryItem queryItemWithName:@"entity" value:@"software"],
                                 [NSURLQueryItem queryItemWithName:@"limit" value:@"25"] ],
                   ^(NSArray<NSDictionary*>* results) {
                     AddAppPage* page = weakSelf;
                     if (!page || mine != page->_asked) {
                       return;  // a later search is on its way
                     }
                     NSMutableArray* rows = [NSMutableArray array];
                     for (NSDictionary* app in results) {
                       NSString* title = xenith::Field(app, @"trackName"), *bundle = xenith::Field(app, @"bundleId");
                       if (title && bundle) {
                         [rows addObject:@{@"title" : title, @"bundle" : bundle, @"store" : app}];
                       }
                     }
                     page->_found = rows;
                     [page->_table reloadData];
                   });
}

- (NSArray<NSDictionary*>*)rows {
  return _found ?: _suggested ?: @[];
}

- (BOOL)isAdded:(NSDictionary*)row {
  NSString* id = [@"app-" stringByAppendingString:row[@"bundle"]];
  return [xenith::Saved() indexOfObjectPassingTest:^BOOL(NSDictionary* entry, NSUInteger, BOOL*) {
            return [entry isKindOfClass:NSDictionary.class] && [entry[@"id"] isEqual:id];
          }] != NSNotFound;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView*)table {
  return 2;
}

- (NSInteger)tableView:(UITableView*)table numberOfRowsInSection:(NSInteger)section {
  return section == 0 ? NSInteger(self.rows.count) : 1;
}

- (NSString*)tableView:(UITableView*)table titleForHeaderInSection:(NSInteger)section {
  if (section == 1) {
    return nil;
  }
  return _found ? (_found.count ? @"In the App Store" : @"Nothing found") : _suggested.count ? @"Games on the App Store" : nil;
}

- (NSString*)tableView:(UITableView*)table titleForFooterInSection:(NSInteger)section {
  return section == 0 ? @"Add the ones installed on this iPhone. A tap adds one; a second tap takes it off again." : nil;
}

- (UITableViewCell*)tableView:(UITableView*)table cellForRowAtIndexPath:(NSIndexPath*)path {
  UITableViewCell* cell = [table dequeueReusableCellWithIdentifier:@"app"]
                              ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"app"];
  cell.backgroundColor = [UIColor colorWithWhite:0.13 alpha:1];
  UIListContentConfiguration* look = [UIListContentConfiguration subtitleCellConfiguration];
  if (path.section == 1) {
    look.text = @"Add by Shortcut";
    look.secondaryText = @"For an app that is not in the App Store";
    look.image = [UIImage systemImageNamed:@"square.2.layers.3d"];
    look.imageProperties.tintColor = style::Accent();
    cell.contentConfiguration = look;
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
  }
  NSDictionary* row = self.rows[size_t(path.row)];
  NSDictionary* app = row[@"store"];
  look.text = row[@"title"];
  look.secondaryText = xenith::Field(app, @"sellerName") ?: xenith::Field(app, @"artistName");
  look.secondaryTextProperties.color = UIColor.secondaryLabelColor;
  look.imageProperties.maximumSize = CGSizeMake(48, 48);
  look.imageProperties.reservedLayoutSize = CGSizeMake(48, 48);
  look.imageProperties.cornerRadius = 11;
  NSString* art = xenith::Field(app, @"artworkUrl100") ?: xenith::Field(app, @"artworkUrl60");
  UIImage* icon = art ? [_icons objectForKey:art] : nil;
  look.image = icon ?: [UIImage systemImageNamed:@"app"];
  if (art && !icon) {
    __weak AddAppPage* weakSelf = self;
    [[NSURLSession.sharedSession dataTaskWithURL:[NSURL URLWithString:art] completionHandler:^(NSData* data, NSURLResponse*, NSError*) {
      UIImage* image = data ? [UIImage imageWithData:data] : nil;
      dispatch_async(dispatch_get_main_queue(), ^{
        AddAppPage* page = weakSelf;
        if (page && image) {
          [page->_icons setObject:image forKey:art];
          [page->_table reconfigureRowsAtIndexPaths:page->_table.indexPathsForVisibleRows];
        }
      });
    }] resume];
  }
  cell.contentConfiguration = look;
  const BOOL added = [self isAdded:row];
  UIImageView* mark = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:added ? @"checkmark.circle.fill" : @"plus.circle"]];
  mark.tintColor = added ? style::Accent() : UIColor.secondaryLabelColor;
  mark.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:24];
  [mark sizeToFit];
  cell.accessoryView = mark;
  cell.accessibilityValue = added ? @"Added" : nil;
  return cell;
}

- (void)tableView:(UITableView*)table didSelectRowAtIndexPath:(NSIndexPath*)path {
  [table deselectRowAtIndexPath:path animated:YES];
  if (path.section == 1) {
    __weak AddAppPage* weakSelf = self;
    xenith::AddByShortcut(self, ^{
      AddAppPage* page = weakSelf;
      if (page.changed) {
        page.changed();
      }
      [page done];
    });
    return;
  }
  NSDictionary* row = self.rows[size_t(path.row)];
  if ([self isAdded:row]) {
    xenith::Forget([@"app-" stringByAppendingString:row[@"bundle"]]);
  } else {
    xenith::Save(xenith::EntryFor(row[@"store"], row[@"title"], row[@"bundle"]));
  }
  [table reconfigureRowsAtIndexPaths:@[ path ]];
  if (self.changed) {
    self.changed();  // the library behind the page shows it at once
  }
}
@end

namespace xenith {

const std::vector<const Game*>& AddedApps() {
  static const bool loaded = (Load(), true);
  (void)loaded;
  return Listed();
}

bool IsAddAppTile(const Game& game) { return game.app == "add"; }

bool IsAddedApp(const Game& game) { return game.console == "apps" && !IsAddAppTile(game); }

void AddApp(UIViewController* from, void (^added)(void)) {
  AddAppPage* page = [AddAppPage new];
  page.changed = added;
  UINavigationController* sheet = [[UINavigationController alloc] initWithRootViewController:page];
  sheet.modalPresentationStyle = UIModalPresentationPageSheet;
  sheet.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  [from presentViewController:sheet animated:YES completion:nil];
}

void AskToRemoveAddedApp(UIViewController* from, const Game& game, void (^removed)(void)) {
  NSString* id = Str(game.id);
  Ask(from, [NSString stringWithFormat:@"Remove %@?", Str(game.title)],
      @"It is taken off the App Store tab. The app itself stays on this iPhone.", @"Remove", @"Keep", true, ^{
        Forget(id);
        removed();
      });
}

namespace {
NSString* const kHiddenAppTiles = @"XenithHiddenAppTiles";  // ids of built-in app tiles the player removed

NSArray<NSString*>* HiddenIds() {
  NSArray* hidden = [NSUserDefaults.standardUserDefaults arrayForKey:kHiddenAppTiles];
  return hidden ? hidden : @[];
}
}  // namespace

bool IsAppTile(const Game& game) { return game.app == "launch"; }

bool IsHiddenAppTile(const Game& game) {
  return IsAppTile(game) && [HiddenIds() containsObject:Str(game.id)];
}

std::vector<const Game*> HiddenAppTiles() {
  std::vector<const Game*> hidden;
  for (const auto* list : {&Apps(), &Games()}) {
    for (const Game& game : *list) {
      if (IsHiddenAppTile(game)) {
        hidden.push_back(&game);
      }
    }
  }
  std::sort(hidden.begin(), hidden.end(), [](const Game* a, const Game* b) {
    return [Str(a->title) localizedStandardCompare:Str(b->title)] == NSOrderedAscending;
  });
  return hidden;
}

void RestoreAppTile(const Game& game) {
  NSMutableArray* hidden = [NSMutableArray arrayWithArray:HiddenIds()];
  [hidden removeObject:Str(game.id)];
  [NSUserDefaults.standardUserDefaults setObject:hidden forKey:kHiddenAppTiles];
  Log("restored app tile " + game.id);
}

void RestoreAppTiles() {
  [NSUserDefaults.standardUserDefaults removeObjectForKey:kHiddenAppTiles];
  Log("removed app tiles restored");
}

bool IsRemovableApp(const Game& game) { return IsAddedApp(game) || IsAppTile(game); }

void AskToRemoveApp(UIViewController* from, const Game& game, void (^removed)(void)) {
  if (IsAddedApp(game)) {
    AskToRemoveAddedApp(from, game, removed);
    return;
  }
  NSString* id = Str(game.id);
  Ask(from, [NSString stringWithFormat:@"Remove %@?", Str(game.title)],
      @"It is taken off the library. The app itself stays on this iPhone. Settings → Library → Removed Apps brings it back.",
      @"Remove", @"Keep", true, ^{
        NSMutableArray* hidden = [NSMutableArray arrayWithArray:HiddenIds()];
        if (![hidden containsObject:id]) [hidden addObject:id];
        [NSUserDefaults.standardUserDefaults setObject:hidden forKey:kHiddenAppTiles];
        Log("removed app tile " + std::string(id.UTF8String));
        removed();
      });
}

UIImage* AddedAppCover(const Game& game) {
  if (IsAddAppTile(game)) {
    static UIImage* const plus = AddPicture();
    return plus;
  }
  NSString* file = CoverFile(game.id);
  if (UIImage* saved = [UIImage imageWithContentsOfFile:file]) {
    return saved;
  }
  static NSMutableSet<NSString*>* const asked = [NSMutableSet set];
  if (game.art.empty() || [asked containsObject:file]) {
    return nil;  // a shortcut's tile: its title card
  }
  [asked addObject:file];
  NSString* name = Str(game.id);
  [[NSURLSession.sharedSession dataTaskWithURL:[NSURL URLWithString:Str(game.art)] completionHandler:^(NSData* data, NSURLResponse*, NSError*) {
    UIImage* image = data ? [UIImage imageWithData:data] : nil;
    if (!image) {
      return;
    }
    [NSFileManager.defaultManager createDirectoryAtPath:file.stringByDeletingLastPathComponent withIntermediateDirectories:YES
                                             attributes:nil error:nil];
    [UIImageJPEGRepresentation(image, 0.9) writeToFile:file atomically:YES];
    dispatch_async(dispatch_get_main_queue(), ^{
      [NSNotificationCenter.defaultCenter postNotificationName:@"XenithCoverChanged" object:name];
    });
  }] resume];
  return nil;
}

}  // namespace xenith
