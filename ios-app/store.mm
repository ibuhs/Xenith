#import "store.h"

#include <algorithm>
#include <atomic>
#include <map>
#include <set>

#import "consoles.h"
#import "../emulators/retro/cover_index.h"
#import "dialogs.h"
#import "downloads.h"
#import "drive_pages.h"
#include "drive_shelf.h"
#import "emulators.h"
#import "free_games.h"
#import "game_facts.h"
#import "host.h"
#import "library.h"
#include "net_drive.h"
#import "style.h"
#import "switch_games.h"

using namespace room;
using xenith::FreeGame;
using xenith::FreeProgress;
using xenith::FreeState;
using xenith::Game;
using xenith::ShelfItem;

// ---- My Collection: the folder on the drive, and what was found in it ---

namespace {

NSString* const kPlace = @"StoreShelf";
NSNotificationName const ShelfChanged = @"XenithShelfChanged";
constexpr size_t kMostFolders = 3000, kMostGames = 20000, kDeepest = 8;

struct Shelf {
  std::string drive, share, folder;
  std::vector<ShelfItem> items;  // by title
  double looked = 0;
  explicit operator bool() const { return !drive.empty(); }
};
Shelf g_shelf;       // main thread, as everything below but the walk itself
bool g_open = false;
bool g_looking = false;
size_t g_found = 0;  // so far
NSString* g_problem = nil;
std::atomic<int> g_walk{0};

std::string Text(id value) { return [value isKindOfClass:NSString.class] ? [value UTF8String] : ""; }

NSString* ShelfFile() {
  NSString* folder = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"Store"];
  [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
  return [folder stringByAppendingPathComponent:@"shelf.plist"];
}

const Shelf& TheShelf() {
  if (!g_open) {
    g_open = true;
    NSDictionary* place = [NSUserDefaults.standardUserDefaults dictionaryForKey:kPlace];
    g_shelf = {.drive = Text(place[@"drive"]), .share = Text(place[@"share"]), .folder = Text(place[@"folder"])};
    NSDictionary* kept = [NSDictionary dictionaryWithContentsOfFile:ShelfFile()];
    if (g_shelf && Text(kept[@"drive"]) == g_shelf.drive && Text(kept[@"share"]) == g_shelf.share && Text(kept[@"folder"]) == g_shelf.folder) {
      g_shelf.looked = [kept[@"looked"] doubleValue];
      for (NSArray* one in kept[@"items"]) {
        g_shelf.items.push_back({Text(one[0]), [one[1] unsignedLongLongValue], Text(one[2]), Text(one[3])});
      }
    }
  }
  if (g_shelf && !xenith::DriveNamed(g_shelf.drive)) {
    g_shelf = {};  // the player removed the drive
  }
  return g_shelf;
}

void KeepShelf() {
  NSMutableArray* items = [NSMutableArray array];
  for (const ShelfItem& item : g_shelf.items) {
    [items addObject:@[ Str(item.path), @(item.size), Str(item.console), Str(item.title) ]];
  }
  [@{@"drive" : Str(g_shelf.drive), @"share" : Str(g_shelf.share), @"folder" : Str(g_shelf.folder), @"looked" : @(g_shelf.looked), @"items" : items}
      writeToFile:ShelfFile() atomically:YES];
}

void TellShelf() { [NSNotificationCenter.defaultCenter postNotificationName:ShelfChanged object:nil]; }

// Goes through the folder and those in it. What was found before stays on the shelf until the walk is over.
void LookThrough() {
  const Shelf& shelf = TheShelf();
  const xenith::Drive* drive = xenith::DriveNamed(shelf.drive);
  if (!drive || g_looking) {
    return;
  }
  g_looking = true;
  g_found = 0;
  g_problem = nil;
  TellShelf();
  const int mine = ++g_walk;
  const xenith::DriveLogin login = xenith::LoginFor(*drive);
  const std::string share = shelf.share, top = shelf.folder;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    __block std::vector<ShelfItem> items;
    xenith::NetDrive there;
    xenith::DriveResult result = there.Open(login, share);
    struct Step {
      std::string folder;
      size_t deep;
    };
    std::vector<Step> open{{top, 0}};
    size_t seen = 0, missed = 0;
    CFTimeInterval told = 0;
    while (result && !open.empty() && seen < kMostFolders && items.size() < kMostGames && g_walk == mine) {
      const Step now = open.back();
      open.pop_back();
      std::vector<xenith::RemoteFile> files;
      xenith::DriveResult listed = there.List(now.folder, files);
      if (listed.problem == xenith::DriveProblem::Unreachable) {  // some drives let a connection go
        if (listed = there.Open(login, share); listed) {
          files.clear();
          listed = there.List(now.folder, files);
        }
      }
      ++seen;
      if (!listed) {
        if (listed.problem == xenith::DriveProblem::Unreachable || now.deep == 0) {
          result = listed;
        }
        ++missed;  // a folder this user may not open is no reason to stop
        continue;
      }
      std::vector<xenith::ShelfFile> here;
      std::vector<std::string> folders;
      for (const xenith::RemoteFile& file : files) {
        if (file.folder) {
          folders.push_back(file.name);
        } else {
          here.push_back({file.name, file.size});
        }
      }
      for (ShelfItem& item : xenith::GamesInFolder(now.folder, here)) {
        items.push_back(std::move(item));
      }
      if (now.deep < kDeepest && !xenith::InsideOfAGame(folders)) {
        for (const std::string& folder : folders) {
          if (xenith::WorthALook(folder)) {
            open.push_back({now.folder.empty() ? folder : now.folder + "/" + folder, now.deep + 1});
          }
        }
      }
      if (const CFTimeInterval time = CACurrentMediaTime(); time - told > 0.4) {
        told = time;
        const size_t count = items.size();
        dispatch_async(dispatch_get_main_queue(), ^{
          if (g_walk == mine) {
            g_found = count;
            TellShelf();
          }
        });
      }
    }
    std::ranges::stable_sort(items, [](const ShelfItem& a, const ShelfItem& b) { return xenith::PlainTitle(a.title) < xenith::PlainTitle(b.title); });
    xenith::Log("store: looked through " + std::to_string(seen) + " folders, " + std::to_string(items.size()) + " games, " + std::to_string(missed) +
                " folders not read" + (result ? "" : ", stopped: " + result.text));
    dispatch_async(dispatch_get_main_queue(), ^{
      if (g_walk != mine) {
        return;
      }
      g_looking = false;
      if (result) {
        g_shelf.items = std::move(items);
        g_shelf.looked = NSDate.date.timeIntervalSince1970;
        KeepShelf();
      } else {
        g_problem = Str(result.text);
      }
      TellShelf();
    });
  });
}

void SetShelf(const std::string& drive, const std::string& share, const std::string& folder) {
  TheShelf();
  ++g_walk;
  g_looking = false;
  g_problem = nil;
  g_shelf = {.drive = drive, .share = share, .folder = folder};
  NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
  if (drive.empty()) {
    [defaults removeObjectForKey:kPlace];
    [NSFileManager.defaultManager removeItemAtPath:ShelfFile() error:nil];
  } else {
    [defaults setObject:@{@"drive" : Str(drive), @"share" : Str(share), @"folder" : Str(folder)} forKey:kPlace];
  }
  TellShelf();
  LookThrough();
}

// Whether this Xenith has something to play it with; one whose console is not known gets the chance.
bool PlaysHere(const ShelfItem& item) {
  return item.console.empty() || std::ranges::contains(xenith::PlayableConsoles(), item.console, &xenith::ConsoleFacts::id);
}

// Which of the shelf's games are on this phone, or on their way. Made once for a page and used for all its tiles.
struct Whereabouts {
  std::map<std::string, const Game*> by_path, by_title;
  std::map<std::string, const xenith::Download*> coming;

  Whereabouts() {
    const Shelf& shelf = TheShelf();
    for (const Game* game : xenith::LibraryGames()) {
      if (!xenith::GameIsReady(*game)) {
        continue;
      }
      const xenith::Source source = xenith::SourceOf(game->id);
      if (source.drive == shelf.drive && source.share == shelf.share) {
        for (const std::string& path : source.paths) {
          by_path[path] = game;
        }
      }
      by_title[game->console + "\n" + xenith::PlainTitle(game->title)] = game;
    }
    for (const xenith::Download& item : xenith::Downloads()) {
      if (!item.up() && item.state != xenith::DownloadState::Done && item.from.drive == shelf.drive && item.from.share == shelf.share) {
        for (const std::string& path : item.from.paths) {
          coming[path] = &item;
        }
      }
    }
  }
  const Game* Here(const ShelfItem& item) const {
    if (const auto at = by_path.find(item.path); at != by_path.end()) {
      return at->second;
    }
    const auto at = by_title.find(item.console + "\n" + xenith::PlainTitle(item.title));
    return at == by_title.end() ? nullptr : at->second;
  }
  const xenith::Download* Coming(const ShelfItem& item) const {
    const auto at = coming.find(item.path);
    return at == coming.end() ? nullptr : at->second;
  }
};

// One folder of the collection after the other, then GameTDB.
void AskFolder(NSArray<NSString*>* folders, NSUInteger at, NSString* console, NSString* title, void (^done)(NSURL*)) {
  if (at >= folders.count) {
    xr::FindInGameTDB(console, title, 1, ^(std::vector<xr::CoverHit> hits) {
      done(hits.empty() || hits[0].score < xr::kSameGame ? nil : xr::GameTDBCovers(console, hits[0].code).lastObject);
    });
    return;
  }
  xr::FindInFolder(folders[at], title, 1, ^(std::vector<xr::CoverHit> hits) {
    if (!hits.empty() && hits[0].score >= xr::kSameGame) {
      done(xr::CoverURL(folders[at], @"Named_Boxarts", hits[0].name));
    } else {
      AskFolder(folders, at + 1, console, title, done);
    }
  });
}

// A button may be tapped after the library was read again, so it keeps a game's id and not the game.
void PlayGame(const std::string& id) {
  if (const Game* game = xenith::LibraryGame(id)) {
    LibraryPlay(*game);
  }
}

// Its name also while the library has no tab for it.
NSString* NameOf(const std::string& console) {
  const auto at = std::ranges::find(xenith::PlayableConsoles(), console, &xenith::ConsoleFacts::id);
  return at == xenith::PlayableConsoles().end() ? ConsoleTitle(console) : at->name;
}

// The cover of a game that is not here, by its name in the open collection.
void CoverOf(const ShelfItem& item, void (^done)(UIImage*)) {
  static std::map<std::string, NSURL*> known;  // nil: none was found
  const std::string key = item.console + "\n" + item.title;
  if (const auto at = known.find(key); at != known.end()) {
    xenith::StorePicture(at->second, 520, done);
    return;
  }
  NSArray<NSString*>* folders = xr::CoverFolders(Str(item.console));
  if (item.console == "xbox360") {
    folders = @[ @"Microsoft_-_Xbox_360" ];
  } else if (item.console == "xbox") {
    folders = @[ @"Microsoft_-_Xbox" ];
  } else if (item.console == "vita") {
    folders = @[ @"Sony_-_PlayStation_Vita" ];
  }
  // Without the disc's number, which covers do not have.
  NSString* title = [Str(item.title) componentsSeparatedByString:@" (Disc "].firstObject;
  NSString* console = Str(item.console);
  AskFolder(folders, 0, console, title, ^(NSURL* url) {
    known[key] = url;
    xenith::StorePicture(url, 520, done);
  });
}

// A game without a picture: its console's photo on a dark plate.
UIImage* PlainCover(const std::string& console) {
  static std::map<std::string, UIImage*> made;
  if (const auto at = made.find(console); at != made.end()) {
    return at->second;
  }
  UIImage* photo = xenith::ConsolePhoto(console);
  return made[console] = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(180, 180)] imageWithActions:^(UIGraphicsImageRendererContext* to) {
    [Hex(0x1C2420) setFill];
    UIRectFill(CGRectMake(0, 0, 180, 180));
    if (photo) {
      Centered(photo, CGRectMake(34, 26, 112, 96));
    } else {
      UIImage* disc = [[UIImage systemImageNamed:@"opticaldisc.fill"] imageWithTintColor:[UIColor colorWithWhite:1 alpha:0.25] renderingMode:UIImageRenderingModeAlwaysOriginal];
      Centered(disc, CGRectMake(54, 38, 72, 72));
    }
  }];
}

UIImage* Mark(NSString* symbol, unsigned color) {
  static NSCache<NSString*, UIImage*>* const kept = [NSCache new];
  UIImage* plate = [kept objectForKey:symbol];
  if (!plate) {
    plate = Plate(symbol, Hex(color), 34);
    [kept setObject:plate forKey:symbol];
  }
  return plate;
}

NSString* Percent(double share) { return [NSString stringWithFormat:@"%d%%", int(std::clamp(share, 0.0, 1.0) * 100)]; }

NSString* const kFreeNote = @"Every game here comes from its maker, who lets anyone pass it on. Xenith fetches it from the maker’s page or from Homebrew Hub, "
                            @"the community’s collection, and checks that it is the right file.";

}  // namespace

// ---- One free game ---

@interface FreeGamePage : RoomPage
- (instancetype)initWithGame:(const FreeGame&)game;
@end
@implementation FreeGamePage {
  FreeGame _game;
  RoomCard* _state;
  FreeState _shown;
}
- (instancetype)initWithGame:(const FreeGame&)game {
  self = [super initWithTitle:Str(game.title) color:Hex(0x3DDC97)];
  _game = game;
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed) name:xenith::FreeGamesChanged object:nil];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed) name:xenith::EmulatorGamesChanged object:nil];
  return self;
}
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  [self rebuild];
}
- (void)changed {
  const FreeProgress now = xenith::StateOfFreeGame(_game);
  if (now.state == _shown && _state && now.state == FreeState::Getting) {
    _state.progress = now.share;
    _state.value.text = Percent(now.share);
    return;
  }
  [self rebuild];
}
- (void)build {
  __weak FreeGamePage* weakSelf = self;
  const FreeProgress now = xenith::StateOfFreeGame(_game);
  _shown = now.state;
  _state = nil;
  // Its pictures, side by side.
  const CGFloat tall = MAX(160, MIN(MIN(280, [self wide] * 0.68), self.view.bounds.size.height * 0.5)), each = MIN([self wide], tall * 1.35);
  UIScrollView* row = [[UIScrollView alloc] initWithFrame:CGRectZero];
  row.showsHorizontalScrollIndicator = NO;
  row.clipsToBounds = NO;
  CGFloat x = 0;
  for (const std::string& address : _game.pictures) {
    UIImageView* picture = [[UIImageView alloc] initWithFrame:CGRectMake(x, 0, each, tall)];
    picture.backgroundColor = Hex(0x131814);
    picture.contentMode = UIViewContentModeScaleAspectFit;
    picture.clipsToBounds = YES;
    picture.layer.cornerRadius = 20;
    picture.layer.cornerCurve = kCACornerCurveContinuous;
    picture.layer.borderWidth = 1;
    picture.layer.borderColor = style::Line().CGColor;
    __weak UIImageView* view = picture;
    xenith::StorePicture([NSURL URLWithString:Str(address)], 1200, ^(UIImage* image) {
      view.layer.magnificationFilter = image.size.width < 420 ? kCAFilterNearest : kCAFilterLinear;
      view.image = image;
    });
    [row addSubview:picture];
    x += each + 12;
  }
  row.contentSize = CGSizeMake(MAX(0, x - 12), tall);
  [self put:row height:tall gap:16];

  UILabel* line = Words(15, UIFontWeightSemibold, Lighter(self.color, 0.35), 0);
  line.text = [NSString stringWithFormat:@"%@  ·  %@  ·  %@%@", NameOf(_game.console), Str(_game.genre), ByteText(_game.size), _game.players > 1 ? @"  ·  2 players" : @""];
  [self put:line height:std::ceil([line sizeThatFits:CGSizeMake([self wide], 200)].height) gap:8];
  [self text:Str(_game.about)];

  const std::string id = _game.id;
  if (now.state == FreeState::Here) {
    const std::string here = now.game->id;
    [self buttons:@[ style::Button(@"Play", @"play.fill", true, ^{ PlayGame(here); }), style::Button(@"Details", @"info.circle", false, ^{
      if (const Game* game = xenith::LibraryGame(here)) {
        LibraryShowGame(*game);
      }
    }) ]];
  } else if (now.state == FreeState::Offered || now.state == FreeState::Failed) {
    if (now.problem) {
      [self cards:@[ [[RoomCard alloc] initWithSymbol:@"exclamationmark" color:Hex(0xFF6B5B) title:@"Not added" line:now.problem value:nil action:nil] ]];
    }
    [self buttons:@[ style::Button(now.problem ? @"Try Again" : @"Get", @"arrow.down", true, ^{
      if (FreeGamePage* page = weakSelf) {
        [[UIImpactFeedbackGenerator new] impactOccurred];
        xenith::GetFreeGame(page->_game);
      }
    }) ]];
  } else {
    _state = [[RoomCard alloc] initWithSymbol:@"arrow.down" color:self.color
                                        title:now.state == FreeState::Waiting ? @"Waiting for its turn" : now.state == FreeState::Adding ? @"Adding it to your library" : @"On its way"
                                         line:nil value:now.state == FreeState::Getting ? Percent(now.share) : nil action:nil];
    _state.progress = now.share;
    [self cards:@[ _state ]];
    if (now.state != FreeState::Adding) {
      [self buttons:@[ style::Button(@"Stop", @"xmark", false, ^{ xenith::StopFreeGame(id); }) ]];
    }
  }
  [self heading:@"Its Maker"];
  NSURL* home = [NSURL URLWithString:Str(_game.home)];
  [self cards:@[ [[RoomCard alloc] initWithSymbol:@"person.fill" color:Hex(0xFFC857) title:Str(_game.maker)
                                             line:[NSString stringWithFormat:@"License: %@. Open the maker’s page.", Str(_game.license)] value:nil
                                           action:^{ [UIApplication.sharedApplication openURL:home options:@{} completionHandler:nil]; }] ]];
}
- (void)press:(PadButton)button {
  if (button == PadY) {
    const FreeProgress now = xenith::StateOfFreeGame(_game);
    if (now.state == FreeState::Here) {
      LibraryPlay(*now.game);
    } else if (now.state == FreeState::Offered || now.state == FreeState::Failed) {
      xenith::GetFreeGame(_game);
    }
    return;
  }
  [super press:button];
}
@end

// ---- The games of one console on the player's drive, or all of them ---

@interface ShelfPage : RoomPage <UITextFieldDelegate>
- (instancetype)initWithConsole:(NSString*)console search:(BOOL)search;  // nil: every console
@end
@implementation ShelfPage {
  NSString* _console;
  UITextField* _field;
  std::map<std::string, RoomTile*> _tilesByPath;
  size_t _most;
  BOOL _search, _later;
}
- (instancetype)initWithConsole:(NSString*)console search:(BOOL)search {
  self = [super initWithTitle:!console ? @"My Collection" : console.length ? NameOf(console.UTF8String) : @"Other Games" color:Hex(0x5AB6FF)];
  _console = console;
  _search = search;
  _most = 90;
  _field = [UITextField new];
  _field.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"Search your collection" attributes:@{NSForegroundColorAttributeName : style::Quiet()}];
  _field.font = style::Text(16);
  _field.textColor = UIColor.whiteColor;
  _field.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
  _field.layer.cornerRadius = 14;
  _field.layer.cornerCurve = kCACornerCurveContinuous;
  _field.clearButtonMode = UITextFieldViewModeWhileEditing;
  _field.autocorrectionType = UITextAutocorrectionTypeNo;
  _field.returnKeyType = UIReturnKeyDone;
  _field.delegate = self;
  UIImageView* glass = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"magnifyingglass"]];
  glass.tintColor = style::Quiet();
  glass.contentMode = UIViewContentModeCenter;
  glass.frame = CGRectMake(12, 0, 22, 44);
  UIView* room = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 42, 44)];
  [room addSubview:glass];
  _field.leftView = room;
  _field.leftViewMode = UITextFieldViewModeAlways;
  __weak ShelfPage* weakSelf = self;
  [_field addAction:[UIAction actionWithHandler:^(UIAction*) { [weakSelf typed]; }] forControlEvents:UIControlEventEditingChanged];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(marks) name:xenith::DownloadsChanged object:nil];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(marks) name:xenith::EmulatorGamesChanged object:nil];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(shelfChanged) name:ShelfChanged object:nil];
  return self;
}
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  [self marks];
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  if (_search) {
    _search = NO;
    [_field becomeFirstResponder];
  }
}
- (BOOL)textFieldShouldReturn:(UITextField*)field {
  [field resignFirstResponder];
  return NO;
}
- (void)typed {
  _most = 90;
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(searchNow) object:nil];
  [self performSelector:@selector(searchNow) withObject:nil afterDelay:0.2];
}
// The field leaves the page while it is built again, which would close the keyboard.
- (void)searchNow {
  const BOOL typing = _field.isFirstResponder;
  [UIView performWithoutAnimation:^{
    [self rebuild];
    if (typing) {
      [self->_field becomeFirstResponder];
    }
  }];
}
- (void)shelfChanged {
  if (!g_looking && !_field.isFirstResponder) {
    [self rebuild];
  }
}

- (std::vector<const ShelfItem*>)found {
  std::vector<const ShelfItem*> found;
  std::vector<std::string> words;
  for (NSString* word in [_field.text componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet]) {
    if (std::string plain = xenith::PlainTitle(word.UTF8String); !plain.empty()) {
      words.push_back(plain);
    }
  }
  for (const ShelfItem& item : TheShelf().items) {
    if ((_console && item.console != _console.UTF8String) || !PlaysHere(item)) {
      continue;
    }
    const std::string title = words.empty() ? "" : xenith::PlainTitle(item.title);
    if (std::ranges::all_of(words, [&](const std::string& word) { return title.contains(word); })) {
      found.push_back(&item);
    }
  }
  return found;
}

- (void)mark:(RoomTile*)tile of:(const ShelfItem&)item in:(const Whereabouts&)where {
  NSString* front = _console || item.console.empty() ? @"" : [NameOf(item.console) stringByAppendingString:@"  ·  "];
  if (const xenith::Download* coming = where.Coming(item)) {
    const bool failed = coming->state == xenith::DownloadState::Failed;
    tile.badge = failed ? Mark(@"exclamationmark", 0xFF6B5B) : Mark(@"arrow.down", 0xFFB937);
    tile.tint = Hex(failed ? 0xFF8A7B : 0xFFC857);
    tile.words = failed ? @"Not copied" : coming->state == xenith::DownloadState::Copying && coming->size ? [@"On its way  ·  " stringByAppendingString:Percent(double(coming->here) / double(coming->size))]
        : coming->state == xenith::DownloadState::Importing ? @"Adding it" : coming->state == xenith::DownloadState::Paused ? @"Paused" : @"Waiting for its turn";
  } else if (where.Here(item)) {
    tile.badge = Mark(@"checkmark", 0x8CFA1A);
    tile.tint = Hex(0xB6F46A);
    tile.words = [front stringByAppendingString:@"On this phone"];
  } else {
    tile.badge = nil;
    tile.tint = style::Quiet();
    tile.words = [front stringByAppendingString:ByteText(item.size)];
  }
}
- (void)marks {
  if (_later) {
    return;
  }
  _later = YES;  // a copy tells several times a second
  __weak ShelfPage* weakSelf = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 3), dispatch_get_main_queue(), ^{
    ShelfPage* page = weakSelf;
    if (!page) {
      return;
    }
    page->_later = NO;
    const Whereabouts where;
    for (const ShelfItem& item : TheShelf().items) {
      if (const auto at = page->_tilesByPath.find(item.path); at != page->_tilesByPath.end()) {
        [page mark:at->second of:item in:where];
      }
    }
  });
}

- (void)tap:(const ShelfItem&)item {
  const Whereabouts where;
  if (where.Coming(item)) {
    [self presentViewController:[DownloadsPage new] animated:YES completion:nil];
  } else if (const Game* game = where.Here(item)) {
    LibraryShowGame(*game);
  } else if (const xenith::Drive* drive = xenith::DriveNamed(TheShelf().drive)) {
    [[UIImpactFeedbackGenerator new] impactOccurred];
    xenith::AddDownload(*drive, TheShelf().share, item.path, 0);
    [self marks];
  }
}

- (void)remove:(const std::string&)which {
  const Game* game = xenith::LibraryGame(which);
  if (!game) {
    return;
  }
  __weak ShelfPage* weakSelf = self;
  const std::string id = game->id;
  Ask(self, [NSString stringWithFormat:@"Remove %@ from this phone?", Str(game->title)],
      WithControllerHint(@"It stays on your drive, one tap away. Its saves stay on this phone.", @"Remove", @"Keep"), @"Remove", @"Keep", true, ^{
        const Game* now = xenith::LibraryGame(id);
        const std::string problem = now ? xenith::RemoveGameFiles(*now) : "";
        if (!problem.empty()) {
          ShowText(weakSelf, @"Not removed", Str(problem));
        }
        LibraryRefresh();
        [weakSelf rebuild];
      });
}

- (UIMenu*)menuOf:(const ShelfItem&)item {
  const Whereabouts where;
  __weak ShelfPage* weakSelf = self;
  if (const Game* game = where.Here(item); game && !where.Coming(item)) {
    const std::string here = game->id;
    NSMutableArray* actions = [NSMutableArray arrayWithObject:[UIAction actionWithTitle:@"Play" image:[UIImage systemImageNamed:@"play.fill"] identifier:nil
                                                                                 handler:^(UIAction*) { PlayGame(here); }]];
    // Only one that came from here: another copy may be the only one there is.
    if (where.by_path.contains(item.path)) {
      UIAction* gone = [UIAction actionWithTitle:@"Remove from This Phone" image:[UIImage systemImageNamed:@"iphone.slash"] identifier:nil
                                         handler:^(UIAction*) { [weakSelf remove:here]; }];
      gone.attributes = UIMenuElementAttributesDestructive;
      [actions addObject:gone];
    }
    return [UIMenu menuWithTitle:Str(item.path) children:actions];
  }
  const ShelfItem one = item;
  return [UIMenu menuWithTitle:Str(item.path) children:@[ [UIAction actionWithTitle:where.Coming(item) ? @"Show Downloads" : @"Get" image:[UIImage systemImageNamed:@"arrow.down"]
                                                                          identifier:nil handler:^(UIAction*) { [weakSelf tap:one]; }] ]];
}

- (void)build {
  __weak ShelfPage* weakSelf = self;
  _tilesByPath.clear();
  [self put:_field height:44 gap:14];
  const std::vector<const ShelfItem*> found = [self found];
  uint64_t size = 0;
  for (const ShelfItem* item : found) {
    size += item->size;
  }
  if (found.empty()) {
    [self text:_field.text.length ? @"Nothing in your collection has that name." : @"No games here."];
    return;
  }
  [self text:[NSString stringWithFormat:@"%@ %@, %@. Tap one to copy it to this phone.", Number(NSInteger(found.size())), found.size() == 1 ? @"game" : @"games", ByteText(size)]];
  const Whereabouts where;
  NSMutableArray<RoomTile*>* tiles = [NSMutableArray array];
  for (size_t i = 0; i < std::min(found.size(), _most); ++i) {
    const ShelfItem item = *found[i];
    RoomTile* tile = [[RoomTile alloc] initWithTitle:Str(item.title) line:nil load:^(void (^show)(UIImage*)) {
      show(PlainCover(item.console));
      CoverOf(item, ^(UIImage* cover) {
        if (cover) {
          show(cover);
        }
      });
    } action:^{ [weakSelf tap:item]; }];
    [self mark:tile of:item in:where];
    tile.menuFor = ^UIMenu* { return [weakSelf menuOf:item]; };
    _tilesByPath[item.path] = tile;
    [tiles addObject:tile];
  }
  [self tiles:tiles];
  if (found.size() > _most) {
    [self buttons:@[ style::Button([NSString stringWithFormat:@"Show More (%@)", Number(NSInteger(found.size() - _most))], @"chevron.down", false, ^{
      if (ShelfPage* page = weakSelf) {
        page->_most += 180;
        [page rebuild];
      }
    }) ]];
  }
}
@end

// ---- The Store ---

@implementation StorePage {
  BOOL _mine;
  std::map<std::string, RoomTile*> _free;
  RoomCard* _looking;
}

- (instancetype)init {
  self = [super initWithTitle:@"Store" color:Hex(0x3DDC97)];
  _mine = [NSUserDefaults.standardUserDefaults boolForKey:@"StoreMine"];
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  [center addObserver:self selector:@selector(freeChanged) name:xenith::FreeGamesChanged object:nil];
  [center addObserver:self selector:@selector(shelfChanged) name:ShelfChanged object:nil];
  [center addObserver:self selector:@selector(freeChanged) name:xenith::EmulatorGamesChanged object:nil];
  [center addObserver:self selector:@selector(shelfChanged) name:xenith::EmulatorGamesChanged object:nil];
  return self;
}
- (instancetype)initWithCollection {
  self = [self init];
  _mine = YES;
  return self;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  xenith::LookForMoreFreeGames();
  if (_mine) {
    [self lookAgain];
  }
}
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  [self rebuild];
}

// By itself when the last look was half a day ago.
- (void)lookAgain {
  if (const Shelf& shelf = TheShelf(); shelf && NSDate.date.timeIntervalSince1970 - shelf.looked > 43200) {
    LookThrough();
  }
}

- (void)freeChanged {
  if (_mine) {
    return;
  }
  const auto& games = xenith::FreeGames();
  if (_free.size() != games.size()) {
    [self rebuild];
    return;
  }
  for (const FreeGame& game : games) {
    if (const auto at = _free.find(game.id); at != _free.end()) {
      [self mark:at->second of:game];
    }
  }
}
- (void)shelfChanged {
  if (!_mine) {
    return;
  }
  if (g_looking && _looking) {
    _looking.value.text = g_found ? Number(NSInteger(g_found)) : nil;
    return;
  }
  [self rebuild];
}

- (void)mark:(RoomTile*)tile of:(const FreeGame&)game {
  const FreeProgress now = xenith::StateOfFreeGame(game);
  tile.tint = style::Quiet();
  switch (now.state) {
    case FreeState::Offered:
      tile.badge = nil;
      tile.words = [NSString stringWithFormat:@"%@  ·  %@", Str(game.genre), ByteText(game.size)];
      break;
    case FreeState::Here:
      tile.badge = Mark(@"checkmark", 0x8CFA1A);
      tile.tint = Hex(0xB6F46A);
      tile.words = @"On this phone";
      break;
    case FreeState::Failed:
      tile.badge = Mark(@"exclamationmark", 0xFF6B5B);
      tile.tint = Hex(0xFF8A7B);
      tile.words = @"Not added";
      break;
    default:
      tile.badge = Mark(@"arrow.down", 0xFFB937);
      tile.tint = Hex(0xFFC857);
      tile.words = now.state == FreeState::Waiting ? @"Waiting for its turn" : now.state == FreeState::Adding ? @"Adding it"
          : [@"On its way  ·  " stringByAppendingString:Percent(now.share)];
  }
}

- (void)open:(const FreeGame&)game { [self presentViewController:[[FreeGamePage alloc] initWithGame:game] animated:YES completion:nil]; }

- (void)build {
  __weak StorePage* weakSelf = self;
  _free.clear();
  _looking = nil;
  [self choices:@[ @"Free Games", @"My Collection" ] symbols:@[ @"gift.fill", @"books.vertical.fill" ] chosen:_mine ? 1 : 0 action:^(NSInteger index) {
    if (StorePage* page = weakSelf) {
      page->_mine = index == 1;
      [NSUserDefaults.standardUserDefaults setBool:page->_mine forKey:@"StoreMine"];
      page.scroll.contentOffset = CGPointZero;
      [page rebuild];
      if (page->_mine) {
        [page lookAgain];
      }
    }
  }];
  _mine ? [self buildMine] : [self buildFree];
}

- (void)buildFree {
  __weak StorePage* weakSelf = self;
  const auto& games = xenith::FreeGames();
  if (games.empty()) {
    [self text:@"This version of Xenith has no emulator for the free games."];
    return;
  }
  // Another one in front each day, of the first dozen: the list begins with the best.
  const FreeGame first = games[size_t(NSDate.date.timeIntervalSince1970 / 86400) % std::min<size_t>(12, games.size())];
  UIButton* hero = [UIButton buttonWithType:UIButtonTypeCustom primaryAction:[UIAction actionWithHandler:^(UIAction*) { [weakSelf open:first]; }]];
  const CGFloat tall = MAX(170, MIN(MIN(320, [self wide] * 0.62), self.view.bounds.size.height * 0.5));
  hero.backgroundColor = Hex(0x131814);
  hero.clipsToBounds = YES;
  hero.layer.cornerRadius = 26;
  hero.layer.cornerCurve = kCACornerCurveContinuous;
  hero.accessibilityLabel = [NSString stringWithFormat:@"Today: %@. %@", Str(first.title), Str(first.about)];
  [self put:hero height:tall gap:16];
  UIImageView* back = [[UIImageView alloc] initWithFrame:hero.bounds];
  back.contentMode = UIViewContentModeScaleAspectFill;
  UIVisualEffectView* soft = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark]];
  soft.frame = hero.bounds;
  const CGFloat high = tall - 32, half = MIN(high * 1.3, hero.bounds.size.width * 0.46);
  UIImageView* front = [[UIImageView alloc] initWithFrame:CGRectMake(hero.bounds.size.width - half - 16, 16, half, high)];
  front.contentMode = UIViewContentModeScaleAspectFit;
  Glow(front.layer, UIColor.blackColor, 22, 0.8f);
  if (!first.pictures.empty()) {
    xenith::StorePicture([NSURL URLWithString:Str(first.pictures[0])], 1200, ^(UIImage* picture) {
      back.image = front.image = picture;
      front.layer.magnificationFilter = picture.size.width < 420 ? kCAFilterNearest : kCAFilterLinear;
    });
  }
  const CGFloat text = hero.bounds.size.width - half - 52;
  UILabel* today = Words(12, UIFontWeightHeavy, Lighter(self.color, 0.35));
  today.text = @"TODAY";
  UILabel* title = style::Label(style::Display(22), UIColor.whiteColor, 3);
  title.translatesAutoresizingMaskIntoConstraints = YES;
  title.adjustsFontSizeToFitWidth = YES;
  title.minimumScaleFactor = 0.6;
  title.text = Str(first.title);
  UILabel* about = Words(13, UIFontWeightMedium, [UIColor colorWithWhite:1 alpha:0.75], 0);
  about.text = Str(first.about);
  const CGFloat a = std::ceil(MIN(96, [title sizeThatFits:CGSizeMake(text, 300)].height)), b = MIN(high - a - 30, std::ceil([about sizeThatFits:CGSizeMake(text, 400)].height));
  CGFloat y = (tall - a - b - 28) / 2;
  today.frame = CGRectMake(20, y, text, 16);
  title.frame = CGRectMake(20, y + 20, text, a);
  about.frame = CGRectMake(20, y + 28 + a, text, b);
  for (UIView* view in @[ back, soft, front, today, title, about ]) {
    view.userInteractionEnabled = NO;
    [hero addSubview:view];
  }
  [self text:kFreeNote];
  for (const xenith::ConsoleFacts& console : xenith::PlayableConsoles()) {
    NSMutableArray<RoomTile*>* tiles = [NSMutableArray array];
    for (const FreeGame& each : games) {
      if (each.console != console.id) {
        continue;
      }
      const FreeGame game = each;
      RoomTile* tile = [[RoomTile alloc] initWithTitle:Str(game.title) line:nil load:^(void (^show)(UIImage*)) {
        if (!game.pictures.empty()) {
          xenith::StorePicture([NSURL URLWithString:Str(game.pictures[0])], 520, show);
        }
      } action:^{ [weakSelf open:game]; }];
      [self mark:tile of:game];
      _free[game.id] = tile;
      [tiles addObject:tile];
    }
    if (tiles.count) {
      [self heading:console.name];
      [self tiles:tiles];
    }
  }
}

- (void)choose {
  __weak StorePage* weakSelf = self;
  [self presentViewController:[[DrivesPage alloc] initToChoose:^(const xenith::Drive& drive, const std::string& share, const std::string& folder) {
    if (StorePage* page = weakSelf) {
      const std::string id = drive.id, on = share, in = folder;
      [page dismissViewControllerAnimated:YES completion:^{ SetShelf(id, on, in); }];
    }
  } title:@"Where Are Your Games?" here:@"Use This Folder"] animated:YES completion:nil];
}

- (void)buildMine {
  __weak StorePage* weakSelf = self;
  const Shelf& shelf = TheShelf();
  if (!shelf) {
    [self text:@"Your own games on a drive in your home, as a shelf with covers. Choose the folder they are in: Xenith looks through it, sorts them by "
               @"console, and copies the ones you tap to this phone. Nothing on the drive is changed."];
    [self buttons:@[ style::Button(@"Choose a Folder", @"folder.fill", true, ^{ [weakSelf choose]; }) ]];
    [self text:@"Folders named after a console help with disc images, for example “PlayStation 2” or “GameCube”. Covers are looked up by the games’ names."];
    return;
  }
  const xenith::Drive* drive = xenith::DriveNamed(shelf.drive);
  std::map<std::string, std::pair<size_t, uint64_t>> consoles;
  uint64_t size = 0;
  size_t here = 0, all = 0, strange = 0;
  const Whereabouts where;
  for (const ShelfItem& item : shelf.items) {
    if (!PlaysHere(item)) {
      ++strange;
      continue;
    }
    ++all;
    auto& [count, bytes] = consoles[item.console];
    ++count;
    bytes += item.size;
    size += item.size;
    here += where.Here(item) != nullptr;
  }
  if (all) {
    [self figures:@[ Number(NSInteger(all)), Number(NSInteger(here)), ByteText(size) ] names:@[ @"Games", @"On This Phone", @"On the Drive" ]
           symbols:@[ @"books.vertical.fill", @"iphone", @"externaldrive.fill" ] colors:@[ Hex(0x5AB6FF), Hex(0x8CFA1A), Hex(0xFF8A5B) ]
            action:^(NSInteger) { [weakSelf presentViewController:[[ShelfPage alloc] initWithConsole:nil search:NO] animated:YES completion:nil]; }];
  }
  if (g_looking) {
    _looking = [[RoomCard alloc] initWithSymbol:@"magnifyingglass" color:Hex(0x5AB6FF) title:@"Looking through your drive"
                                           line:@"You can go on using Xenith meanwhile." value:g_found ? Number(NSInteger(g_found)) : @" " action:nil];
    [self cards:@[ _looking ]];
  } else if (g_problem) {
    [self cards:@[ [[RoomCard alloc] initWithSymbol:@"exclamationmark" color:Hex(0xFF6B5B) title:@"The drive could not be looked through"
                                               line:shelf.items.empty() ? g_problem : [g_problem stringByAppendingString:@" Your shelf is shown as it was before."] value:nil action:nil] ]];
  } else if (shelf.items.empty()) {
    [self text:@"No games were found in this folder. Archives such as .zip count only inside a folder named after their console."];
  }
  if (all) {
    [self buttons:@[ style::Button(@"Search", @"magnifyingglass", true, ^{
      [weakSelf presentViewController:[[ShelfPage alloc] initWithConsole:nil search:YES] animated:YES completion:nil];
    }) ]];
    [self heading:@"By Console"];
    NSMutableArray<RoomCard*>* cards = [NSMutableArray array];
    const auto add = [&](const std::string console, NSString* name) {  // a copy: the card keeps it
      const auto at = consoles.find(console);
      if (at == consoles.end()) {
        return;
      }
      __weak StorePage* page = weakSelf;  // its own: the card outlives this function's view of the outer one
      RoomCard* card = [[RoomCard alloc] initWithSymbol:@"opticaldisc.fill" color:Hex(0x5AB6FF) title:name line:ByteText(at->second.second)
                                                  value:Number(NSInteger(at->second.first)) action:^{
                                                    [page presentViewController:[[ShelfPage alloc] initWithConsole:Str(console) search:NO] animated:YES completion:nil];
                                                  }];
      if (UIImage* photo = xenith::ConsolePhoto(console)) {
        card.picture = photo;
      }
      [cards addObject:card];
      consoles.erase(at);
    };
    for (const xenith::ConsoleFacts& console : xenith::PlayableConsoles()) {
      add(console.id, console.name);
    }
    const size_t other = consoles.contains("") ? consoles[""].first : 0;
    if (other) {
      add("", @"Other Games");
    }
    [self cards:cards];
    if (other) {
      [self text:@"Xenith cannot tell the console of the other games before they are copied. Put them in a folder named after it."];
    }
  }
  if (strange) {
    [self text:[NSString stringWithFormat:@"%@ more %@ for consoles this version of Xenith does not play.", Number(NSInteger(strange)), strange == 1 ? @"is" : @"are"]];
  }
  [self heading:@"Your Drive"];
  NSString* place = Str((drive ? drive->name : "") + "  ·  " + shelf.share + (shelf.folder.empty() ? "" : "/" + shelf.folder));
  [self cards:@[ [[RoomCard alloc] initWithSymbol:@"externaldrive.fill.badge.wifi" color:Hex(0xFF8A5B) title:place
                                             line:shelf.looked ? [@"Looked through " stringByAppendingString:Ago(shelf.looked)] : @"Not looked through yet" value:nil action:nil] ]];
  NSMutableArray<UIButton*>* buttons = [NSMutableArray array];
  if (!g_looking) {
    [buttons addObject:style::Button(@"Look Again", @"arrow.clockwise", shelf.items.empty(), ^{ LookThrough(); })];
  }
  [buttons addObject:style::Button(@"Another Folder", @"folder", false, ^{ [weakSelf choose]; })];
  [buttons addObject:style::Button(@"Downloads", @"arrow.down.circle", false, ^{ [weakSelf presentViewController:[DownloadsPage new] animated:YES completion:nil]; })];
  [self buttons:buttons];
}
@end
