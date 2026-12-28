#import "drive_pages.h"

#include <algorithm>
#include <map>
#include <memory>
#include <set>

#include "unpack/unpack.h"
#import "archives.h"
#import "backup.h"
#import "backup_pages.h"
#import "controller_input.h"
#import "dialogs.h"
#import "downloads.h"
#import "emulators.h"
#import "game_facts.h"
#import "switch_games.h"
#import "host.h"
#import "style.h"

namespace fs = std::filesystem;
using namespace room;
using xenith::Drive;
using xenith::DriveProblem;
using xenith::RemoteFile;

using Chosen = void (^)(const Drive& drive, const std::string& share, const std::string& folder);

namespace {

// What Xenith and its emulators play. Archives are here for cartridge games, which are small.
bool Playable(const RemoteFile& file) {
  static const std::set<std::string> kEndings = {
      ".iso", ".zar", ".chd", ".cso", ".pbp", ".rvz", ".wbfs", ".gcm", ".gcz", ".ciso", ".wia", ".wad", ".nsp", ".xci", ".nca", ".wua", ".wud", ".wux",
      ".vpk", ".cue", ".m3u", ".ccd", ".gdi", ".nes", ".sfc", ".smc", ".gb", ".gbc", ".gba", ".nds", ".3ds", ".cci", ".cxi", ".3dsx", ".md", ".gen",
      ".smd", ".sms", ".sg", ".gg", ".pce", ".sgx", ".bin"};
  std::string ending = fs::path(file.name).extension().string();
  std::ranges::transform(ending, ending.begin(), [](unsigned char c) { return char(std::tolower(c)); });
  return kEndings.contains(ending) || xenith::IsArchiveName(file.name);
}

// Of an archive in several parts only the one that stands for it stays in the list, with the size of all.
void JoinParts(std::vector<RemoteFile>& files, std::map<std::string, size_t>& parts) {
  std::vector<std::string> names;
  std::map<std::string, uint64_t> sizes;
  for (const RemoteFile& file : files) {
    if (!file.folder) {
      names.push_back(file.name);
      sizes[file.name] = file.size;
    }
  }
  parts.clear();
  std::set<std::string> others;
  for (RemoteFile& file : files) {
    if (file.folder || !xenith::IsArchiveName(file.name) || others.contains(file.name)) {
      continue;
    }
    const xenith::ArchiveSet set = xenith::PartsOf(file.name, names);
    if (set.parts.size() < 2) {
      continue;
    }
    const std::string face = xenith::FaceOf(set);
    uint64_t size = 0;
    for (const std::string& part : set.parts) {
      size += sizes[part];
      if (part != face) {
        others.insert(part);
      }
    }
    parts[face] = set.parts.size();
    std::ranges::find(files, face, &RemoteFile::name)->size = size;
  }
  std::erase_if(files, [&](const RemoteFile& file) { return !file.folder && others.contains(file.name); });
}

NSString* DateText(uint64_t when) {
  static NSDateFormatter* const format = [] {
    NSDateFormatter* made = [NSDateFormatter new];
    made.dateStyle = NSDateFormatterMediumStyle;
    return made;
  }();
  return when ? [format stringFromDate:[NSDate dateWithTimeIntervalSince1970:double(when)]] : @"";
}

dispatch_queue_t Worker() {
  static const dispatch_queue_t queue = dispatch_queue_create("org.xenith.drive", DISPATCH_QUEUE_SERIAL);
  return queue;
}

}  // namespace

// ---- A folder ---

@interface FileRow : UITableViewCell
@end
@implementation FileRow {
@public
  RoomCard* _card;
}
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString*)name {
  self = [super initWithStyle:style reuseIdentifier:name];
  self.backgroundColor = UIColor.clearColor;
  self.selectionStyle = UITableViewCellSelectionStyleNone;
  return self;
}
- (void)show:(RoomCard*)card {
  [_card removeFromSuperview];
  _card = card;
  card.userInteractionEnabled = NO;  // the row takes the tap
  card.frame = CGRectInset(self.contentView.bounds, 0, 4);
  card.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self.contentView addSubview:card];
  self.isAccessibilityElement = YES;
  self.accessibilityLabel = card.accessibilityLabel;
  self.accessibilityTraits = card.accessibilityTraits;
}
- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated {
  [super setHighlighted:highlighted animated:animated];
  _card.highlighted = highlighted;
}
@end

@interface FolderPage : UIViewController <ControllerPage, UITableViewDataSource, UITableViewDelegate>
@property(nonatomic, copy) NSString* hereText;  // what the button says that takes this folder, "Send Here" when nil
- (instancetype)initWithDrive:(const Drive&)drive share:(const std::string&)share folder:(const std::string&)folder chosen:(Chosen)chosen;
@end

@implementation FolderPage {
  Chosen _chosen;  // set when a folder is looked for
  Drive _drive;
  std::string _share, _folder;
  std::vector<std::string> _shares;  // while no share is chosen
  std::vector<RemoteFile> _files;
  std::map<std::string, size_t> _parts;  // of the archives that have several
  NSString* _problem;
  BOOL _loading, _refused;
  UITableView* _list;
  UILabel *_title, *_note;
  UIButton *_close, *_queue, *_all, *_again, *_here, *_make, *_send;
  UIActivityIndicatorView* _busy;
  TrophyLight* _light;
  NSInteger _focus;
}

- (instancetype)initWithDrive:(const Drive&)drive share:(const std::string&)share folder:(const std::string&)folder chosen:(Chosen)chosen {
  self = [super initWithNibName:nil bundle:nil];
  _chosen = [chosen copy];
  _drive = drive;
  _share = share;
  _folder = folder;
  self.modalPresentationStyle = UIModalPresentationFullScreen;
  self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
  self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(downloads) name:xenith::DownloadsChanged object:nil];
  return self;
}
- (FolderPage*)saying:(NSString*)here {
  self.hereText = here;
  return self;
}
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAllButUpsideDown; }
- (BOOL)prefersStatusBarHidden { return YES; }

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.blackColor;
  self.view.tintColor = style::Accent();
  _light = [[TrophyLight alloc] initWithColor:Hex(0xFF8A5B)];
  _title = style::Label(style::Display(24), UIColor.whiteColor);
  _title.translatesAutoresizingMaskIntoConstraints = YES;
  _title.adjustsFontSizeToFitWidth = YES;
  _title.minimumScaleFactor = 0.5;
  _title.text = Str(_share.empty() ? _drive.name : _folder.empty() ? _share : fs::path(_folder).filename().string());
  _note = Words(14, UIFontWeightMedium, style::Quiet(), 0);
  _list = [UITableView new];
  _list.backgroundColor = UIColor.clearColor;
  _list.separatorStyle = UITableViewCellSeparatorStyleNone;
  _list.rowHeight = 76;
  _list.showsVerticalScrollIndicator = NO;
  _list.dataSource = self;
  _list.delegate = self;
  [_list registerClass:FileRow.class forCellReuseIdentifier:@"file"];
  _busy = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
  _busy.color = Hex(0xFF8A5B);
  __weak FolderPage* weakSelf = self;
  _close = CloseButton(^{ [weakSelf dismissViewControllerAnimated:YES completion:nil]; });
  _close.accessibilityLabel = _share.empty() ? @"Close" : @"Back";
  _queue = style::Button(@"Downloads", @"arrow.down.circle", false, ^{
    [weakSelf presentViewController:[DownloadsPage new] animated:YES completion:nil];
  });
  _all = style::Button(@"Get All", @"square.and.arrow.down.on.square", false, ^{ [weakSelf getAll]; });
  _again = style::Button(@"Try Again", @"arrow.clockwise", true, ^{ [weakSelf load]; });
  _here = style::Button(self.hereText ?: @"Send Here", self.hereText ? @"checkmark" : @"arrow.up", true, ^{ [weakSelf sendHere]; });
  _make = style::Button(@"New Folder", @"folder.badge.plus", false, ^{ [weakSelf makeFolder]; });
  _send = style::Button(@"Send Games Here", @"arrow.up", false, ^{
    if (FolderPage* page = weakSelf) {
      [page presentViewController:[[SendPage alloc] initWithPlace:[[DrivePlace alloc] initWithDrive:page->_drive share:page->_share folder:page->_folder]]
                         animated:YES completion:nil];
    }
  });
  for (UIButton* button in @[ _queue, _all, _again, _here, _make, _send ]) {
    button.translatesAutoresizingMaskIntoConstraints = YES;
  }
  for (UIView* view in @[ _light, _list, _title, _note, _busy, _queue, _all, _again, _here, _make, _send, _close ]) {
    [self.view addSubview:view];
  }
  [self load];
}

- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  const UIEdgeInsets safe = self.view.safeAreaInsets;
  const CGFloat w = self.view.bounds.size.width, left = MAX(20, safe.left + 8), right = MAX(20, safe.right + 8), wide = w - left - right;
  CGFloat y = MAX(safe.top, 16);
  _light.frame = self.view.bounds;
  _close.frame = CGRectMake(w - MAX(safe.right, 16) - 38, y - 2, 38, 38);
  _title.frame = CGRectMake(left, y, wide - 50, 34);
  y += 50;
  CGFloat x = left;
  for (UIButton* button in @[ _again, _here, _make, _queue, _all, _send ]) {
    if (button.hidden) {
      continue;
    }
    const CGFloat one = style::ButtonWidth(button.configuration.title, true) + 8;
    if (x > left && x + one > w - right) {
      x = left;
      y += 52;
    }
    button.frame = CGRectMake(x, y, one, 44);
    x += one + 10;
  }
  y += 54;
  const CGFloat tall = _note.text.length ? std::ceil([_note sizeThatFits:CGSizeMake(wide, 400)].height) : 0;
  _note.frame = CGRectMake(left, y, wide, tall);
  y += tall ? tall + 8 : 0;
  _list.frame = CGRectMake(left, y, wide, self.view.bounds.size.height - y);
  _list.contentInset = UIEdgeInsetsMake(0, 0, safe.bottom + 16, 0);
  _busy.center = CGPointMake(w / 2, self.view.bounds.size.height / 2);
}

- (void)load {
  _loading = YES;
  _problem = nil;
  [self show];
  const xenith::DriveLogin login = xenith::LoginFor(_drive);
  const std::string share = _share, folder = _folder;
  __weak FolderPage* weakSelf = self;
  dispatch_async(Worker(), ^{
    // The last share stays connected: going through folders then takes one question each.
    static std::unique_ptr<xenith::NetDrive> drive;
    static std::string connected;
    const std::string key = login.host + "\n" + login.user + "\n" + login.password + "\n" + share;
    __block std::vector<std::string> shares;
    __block std::vector<RemoteFile> files;
    xenith::DriveResult result;
    if (share.empty()) {
      result = xenith::NetDrive().Shares(login, shares);
    } else {
      result = {DriveProblem::Unreachable, ""};
      if (drive && connected == key) {
        result = drive->List(folder, files);
      }
      if (result.problem == DriveProblem::Unreachable) {  // not connected yet, or no longer
        drive = std::make_unique<xenith::NetDrive>();
        connected = key;
        if (result = drive->Open(login, share); result) {
          result = drive->List(folder, files);
        }
        if (!result) {
          drive.reset();
        }
      }
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      if (FolderPage* page = weakSelf) {
        page->_loading = NO;
        page->_problem = result ? nil : Str(result.text);
        page->_refused = result.problem == DriveProblem::Refused;
        if (result.problem == DriveProblem::Unreachable) {
          page->_problem = [page->_problem stringByAppendingString:@"\n\nIs the drive on? One at home also needs the phone in the same Wi-Fi, and Xenith has to be allowed to use the "
                                                                   @"local network: Settings app → Privacy & Security → Local Network."];
        }
        page->_shares = shares;
        page->_files = files;
        JoinParts(page->_files, page->_parts);
        std::erase_if(page->_files, [choosing = page->_chosen != nil](const RemoteFile& file) { return !file.folder && (choosing || !Playable(file)); });
        [page show];
      }
    });
  });
}

- (NSInteger)playable {
  return std::ranges::count_if(_files, [](const RemoteFile& file) { return !file.folder; });
}

- (void)show {
  const size_t count = _share.empty() ? _shares.size() : _files.size();
  _loading ? [_busy startAnimating] : [_busy stopAnimating];
  _again.hidden = !_problem;
  _all.hidden = _loading || _chosen || [self playable] < 2;
  _queue.hidden = _chosen != nil;
  _here.hidden = _make.hidden = !_chosen || _share.empty() || _loading || _problem;
  _send.hidden = _chosen || _share.empty() || _loading || _problem;
  _note.text = _problem ?: _loading || count ? nil : _share.empty() ? @"The drive shares no folders." : _chosen ? @"No folders in this one." : @"No games in this folder.";
  if (_problem) {
    _note.text = _problem;
  }
  [self downloads];
  [_list reloadData];
  [self.view setNeedsLayout];
}

- (void)downloads {
  const size_t active = xenith::ActiveDownloads();
  UIButtonConfiguration* look = _queue.configuration;
  NSString* title = active ? [NSString stringWithFormat:@"Downloads (%zu)", active] : @"Downloads";
  if (![look.title isEqualToString:title]) {
    look.title = title;
    _queue.configuration = look;
    [self.view setNeedsLayout];
    [_list reloadData];
  }
}

- (std::string)pathOf:(const RemoteFile&)file { return _folder.empty() ? file.name : _folder + "/" + file.name; }

- (bool)isQueued:(const RemoteFile&)file {
  const std::string path = [self pathOf:file];
  return std::ranges::any_of(xenith::Downloads(), [&](const xenith::Download& item) {
    return item.from.drive == self->_drive.id && item.from.share == self->_share && std::ranges::find(item.from.paths, path) != item.from.paths.end();
  });
}

- (void)sendHere { _chosen(_drive, _share, _folder); }

- (void)makeFolder {
  UIAlertController* ask = [UIAlertController alertControllerWithTitle:@"New Folder" message:nil preferredStyle:UIAlertControllerStyleAlert];
  ask.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  [ask addTextFieldWithConfigurationHandler:^(UITextField* field) {
    field.placeholder = @"Name";
    field.autocapitalizationType = UITextAutocapitalizationTypeWords;
  }];
  __weak FolderPage* weakSelf = self;
  __weak UIAlertController* weakAsk = ask;
  [ask addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  [ask addAction:[UIAlertAction actionWithTitle:@"Make" style:UIAlertActionStyleDefault handler:^(UIAlertAction*) {
    FolderPage* page = weakSelf;
    NSString* typed = [weakAsk.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!page || !typed.length) {
      return;
    }
    const std::string name = xenith::CleanName(typed.UTF8String), path = page->_folder.empty() ? name : page->_folder + "/" + name, share = page->_share;
    const Drive drive = page->_drive;
    const xenith::DriveLogin login = xenith::LoginFor(drive);
    dispatch_async(Worker(), ^{
      xenith::NetDrive there;
      xenith::DriveResult result = there.Open(login, share);
      if (result) {
        result = there.MakeFolder(path);
      }
      dispatch_async(dispatch_get_main_queue(), ^{
        FolderPage* shown = weakSelf;
        if (!shown) {
          return;
        }
        if (!result) {
          ShowText(shown, @"The folder was not made", Str(result.text));
          return;
        }
        [shown load];
        [shown presentViewController:[[[FolderPage alloc] initWithDrive:drive share:share folder:path chosen:shown->_chosen] saying:shown.hereText] animated:YES completion:nil];
      });
    });
  }]];
  [self presentViewController:ask animated:YES completion:nil];
}

- (void)getAll {
  // Files that belong to a .cue come with it.
  std::vector<RemoteFile> wanted;
  const bool sheets = std::ranges::any_of(_files, [](const RemoteFile& file) { return file.name.ends_with(".cue") || file.name.ends_with(".gdi"); });
  uint64_t size = 0;
  bool packed = false;
  for (const RemoteFile& file : _files) {
    if (!file.folder && !(sheets && file.name.ends_with(".bin")) && ![self isQueued:file]) {
      wanted.push_back(file);
      size += file.size;
      packed = packed || xenith::WillBeUnpacked(file.name, file.size);
    }
  }
  if (wanted.empty()) {
    ShowText(self, @"Nothing to add", @"All of them are in the queue already.");
    return;
  }
  Ask(self, wanted.size() == 1 ? @"Copy this game?" : [NSString stringWithFormat:@"Copy these %zu games?", wanted.size()],
      [NSString stringWithFormat:packed ? @"They are %@ to copy. The archives among them are unpacked here and take more room then." : @"They take %@ on this phone.", ByteText(size)], @"Copy", @"Cancel", false, ^{
        for (const RemoteFile& file : wanted) {
          xenith::AddDownload(self->_drive, self->_share, [self pathOf:file], file.size);
        }
        [self->_list reloadData];
      });
}

- (NSInteger)tableView:(UITableView*)list numberOfRowsInSection:(NSInteger)section {
  return _loading ? 0 : NSInteger(_share.empty() ? _shares.size() : _files.size());
}

- (UITableViewCell*)tableView:(UITableView*)list cellForRowAtIndexPath:(NSIndexPath*)path {
  FileRow* row = [list dequeueReusableCellWithIdentifier:@"file" forIndexPath:path];
  RoomCard* card;
  void (^nothing)(void) = ^{};
  if (_share.empty()) {
    card = [[RoomCard alloc] initWithSymbol:@"externaldrive.fill" color:Hex(0xFF8A5B) title:Str(_shares[size_t(path.row)]) line:nil value:nil action:nothing];
  } else {
    const RemoteFile& file = _files[size_t(path.row)];
    const bool queued = !file.folder && [self isQueued:file], archive = !file.folder && (xenith::WillBeUnpacked(file.name, file.size) || _parts.contains(file.name));
    NSString* size = _parts.contains(file.name) ? [NSString stringWithFormat:@"%zu parts  ·  %@", _parts[file.name], ByteText(file.size)] : ByteText(file.size);
    card = [[RoomCard alloc] initWithSymbol:file.folder ? @"folder.fill" : queued ? @"checkmark" : archive ? @"doc.zipper" : @"opticaldisc.fill"
                                      color:Hex(file.folder ? 0xFFB937 : queued ? 0x8CFA1A : 0x5AB6FF) title:Str(file.name)
                                       line:file.folder ? nil : [NSString stringWithFormat:@"%@  ·  %@", size, queued ? @"In your downloads" : archive ? @"Unpacked on this phone" : DateText(file.changed)]
                                      value:nil action:nothing];
    card.plain = !file.folder;
    card.title.numberOfLines = 1;
    card.title.lineBreakMode = NSLineBreakByTruncatingMiddle;  // the region and disc are at the end of the name
  }
  card.chosen = ControllerInput.connected && path.row == _focus;
  [row show:card];
  return row;
}

- (void)tableView:(UITableView*)list didSelectRowAtIndexPath:(NSIndexPath*)path {
  if (_share.empty()) {
    [self presentViewController:[[[FolderPage alloc] initWithDrive:_drive share:_shares[size_t(path.row)] folder:"" chosen:_chosen] saying:self.hereText] animated:YES completion:nil];
    return;
  }
  const RemoteFile file = _files[size_t(path.row)];
  if (file.folder) {
    [self presentViewController:[[[FolderPage alloc] initWithDrive:_drive share:_share folder:[self pathOf:file] chosen:_chosen] saying:self.hereText] animated:YES completion:nil];
  } else if ([self isQueued:file]) {
    [self presentViewController:[DownloadsPage new] animated:YES completion:nil];
  } else {
    [[UIImpactFeedbackGenerator new] impactOccurred];
    xenith::AddDownload(_drive, _share, [self pathOf:file], file.size);
    [_list reloadData];
  }
}

- (void)press:(PadButton)button {
  const NSInteger count = [self tableView:_list numberOfRowsInSection:0];
  if (button == PadB) {
    [self dismissViewControllerAnimated:YES completion:nil];
  } else if (button == PadY && _chosen) {
    if (!_here.hidden) {
      [self sendHere];
    }
  } else if (button == PadY) {
    [self presentViewController:[DownloadsPage new] animated:YES completion:nil];
  } else if (button == PadA) {
    if (_problem) {
      [self load];
    } else if (_focus < count) {
      [self tableView:_list didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:_focus inSection:0]];
    }
  } else if ((button == PadUp || button == PadDown) && count) {
    _focus = std::clamp<NSInteger>(_focus + (button == PadDown ? 1 : -1), 0, count - 1);
    [_list reloadData];
    [_list scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:_focus inSection:0] atScrollPosition:UITableViewScrollPositionMiddle animated:YES];
  }
}
- (void)showFocus { [_list reloadData]; }
- (void)reload { [_list reloadData]; }
@end

// ---- Adding a drive ---

@interface AddDrivePage : RoomPage
- (instancetype)initWithDrive:(const Drive&)drive isNew:(BOOL)isNew done:(void (^)(const Drive&))done;
- (AddDrivePage*)saying:(NSString*)why;
@end

@interface AddDrivePage () <UITextFieldDelegate>
@end

@implementation AddDrivePage {
  Drive _drive;
  BOOL _new, _busy;
  void (^_done)(const Drive&);
  NSArray<UITextField*>* _fields;
  NSString* _problem;
  NSString* _why;   // said first
  NSInteger _kind;  // of kKinds
}

- (AddDrivePage*)saying:(NSString*)why {
  _why = why;
  return self;
}

struct DriveKind {
  NSString *title, *symbol, *front, *hint, *about;
};
static const DriveKind kKinds[] = {
    {@"Shared Folder", @"externaldrive.connected.to.line.below", @"", @"nas.local or 192.168.1.20",
     @"A shared folder on a computer, NAS or router, over SMB. This is the name and password you use for it on a computer."},
    {@"FTP", @"arrow.up.arrow.down", @"ftp://", @"nas.local or 192.168.1.20/games",
     @"An FTP server. Its password and the files go over the network unencrypted, so use this one at home only."},
    {@"FTP, Encrypted", @"lock.fill", @"ftps://", @"ftp.example.com",
     @"An FTP server with encryption (FTPS, also called FTP over TLS). SFTP is another thing and does not work here."},
    {@"WebDAV", @"globe", @"https://", @"cloud.example.com/remote.php/dav/files/me",
     @"Nextcloud, ownCloud, most NAS boxes and many web hosts. Nextcloud shows the address under Files → Files settings. A file that is being sent begins again when "
     @"the connection breaks."},
};

static NSInteger KindOf(NSString* address) {
  NSString* lower = address.lowercaseString;
  return [lower hasPrefix:@"ftp://"] ? 1 : [lower hasPrefix:@"ftps://"] || [lower hasPrefix:@"ftpes://"] ? 2
       : [lower hasPrefix:@"http://"] || [lower hasPrefix:@"https://"] || [lower hasPrefix:@"dav://"] || [lower hasPrefix:@"davs://"] ? 3 : 0;
}
static NSString* WithoutFront(NSString* address) {
  const NSRange front = [address rangeOfString:@"://"];
  return front.location == NSNotFound || [address.lowercaseString hasPrefix:@"http://"] ? address : [address substringFromIndex:NSMaxRange(front)];
}

- (instancetype)initWithDrive:(const Drive&)drive isNew:(BOOL)isNew done:(void (^)(const Drive&))done {
  self = [super initWithTitle:isNew ? @"Add a Drive" : @"Edit Drive" color:Hex(0xFF8A5B)];
  _drive = drive;
  _new = isNew;
  _done = done;
  _kind = KindOf(Str(drive.host));
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboard:) name:UIKeyboardWillChangeFrameNotification object:nil];
  return self;
}

- (void)keyboard:(NSNotification*)note {
  const CGRect end = [self.view convertRect:[note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
  self.scroll.contentInset = UIEdgeInsetsMake(0, 0, MAX(0, CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(end)), 0);
}

- (void)build {
  NSArray<NSString*>* names = @[ @"Address", @"User Name", @"Password", @"Name in Xenith" ];
  NSArray<NSString*>* hints = @[ kKinds[_kind].hint, @"Empty for a guest", _new ? @"" : @"Unchanged", @"My Drive" ];
  NSArray<NSString*>* symbols = @[ @"network", @"person.fill", @"key.fill", @"tag.fill" ];
  NSArray<UITextField*>* before = _fields;
  NSArray<NSString*>* texts = before ? [before valueForKey:@"text"] : @[ WithoutFront(Str(_drive.host)), Str(_drive.user), @"", Str(_drive.name) ];
  NSMutableArray<UITextField*>* fields = [NSMutableArray array];
  __weak AddDrivePage* weakSelf = self;
  NSMutableArray<UIButton*>* kinds = [NSMutableArray array];
  for (NSInteger i = 0; i < NSInteger(std::size(kKinds)); ++i) {
    UIButton* button = style::Button(kKinds[i].title, kKinds[i].symbol, i == _kind, ^{
      if (AddDrivePage* page = weakSelf; page && !page->_busy) {
        page->_kind = i;
        page->_problem = nil;
        [page rebuild];
      }
    });
    button.accessibilityTraits = UIAccessibilityTraitButton | (i == _kind ? UIAccessibilityTraitSelected : 0);
    [kinds addObject:button];
  }
  if (_why) {
    [self text:_why];
  }
  [self buttons:kinds];
  [self text:kKinds[_kind].about];
  for (NSUInteger i = 0; i < names.count; ++i) {
    UIView* box = [UIView new];
    box.backgroundColor = [UIColor colorWithWhite:1 alpha:0.07];
    box.layer.cornerRadius = 18;
    box.layer.cornerCurve = kCACornerCurveContinuous;
    box.layer.borderWidth = 1;
    box.layer.borderColor = style::Line().CGColor;
    UIImageView* plate = [[UIImageView alloc] initWithImage:Plate(symbols[i], Hex(0xFF8A5B), 36)];
    plate.frame = CGRectMake(12, 13, 36, 36);
    UILabel* name = Words(12, UIFontWeightSemibold, style::Quiet());
    name.text = names[i];
    name.frame = CGRectMake(60, 9, [self wide] - 72, 15);
    UITextField* field = [[UITextField alloc] initWithFrame:CGRectMake(60, 24, [self wide] - 72, 32)];
    field.font = style::Text(17, UIFontWeightMedium);
    field.textColor = UIColor.whiteColor;
    field.attributedPlaceholder = [[NSAttributedString alloc] initWithString:hints[i] attributes:@{NSForegroundColorAttributeName : [UIColor colorWithWhite:1 alpha:0.3]}];
    field.text = texts[i];
    field.accessibilityLabel = names[i];
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    field.autocapitalizationType = i == 3 ? UITextAutocapitalizationTypeWords : UITextAutocapitalizationTypeNone;
    field.keyboardType = i == 0 ? UIKeyboardTypeURL : UIKeyboardTypeDefault;
    field.secureTextEntry = i == 2;
    field.textContentType = i == 1 ? UITextContentTypeUsername : i == 2 ? UITextContentTypePassword : nil;
    field.returnKeyType = i == 3 ? UIReturnKeyDone : UIReturnKeyNext;
    field.keyboardAppearance = UIKeyboardAppearanceDark;
    field.delegate = self;
    for (UIView* view in @[ plate, name, field ]) {
      [box addSubview:view];
    }
    [self put:box height:62 gap:10];
    [fields addObject:field];
  }
  _fields = fields;
  self.y += 6;
  if (_problem) {
    [self cards:@[ [[RoomCard alloc] initWithSymbol:@"exclamationmark.triangle.fill" color:Hex(0xFF6B6B) title:@"Not connected" line:_problem value:nil action:nil] ]];
  }
  UIButton* connect = style::Button(_busy ? @"Connecting" : @"Connect", @"checkmark", true, ^{ [weakSelf connect]; });
  connect.enabled = !_busy;
  [self buttons:@[ connect ]];
}

- (BOOL)textFieldShouldReturn:(UITextField*)field {
  const NSUInteger at = [_fields indexOfObject:field];
  at + 1 < _fields.count ? (void)[_fields[at + 1] becomeFirstResponder] : [self connect];
  return NO;
}

- (void)connect {
  NSString* (^clean)(NSUInteger) = ^NSString*(NSUInteger i) {
    return [self->_fields[i].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  };
  NSString* host = clean(0);
  if ([host rangeOfString:@"://"].location != NSNotFound) {  // a whole address says itself what it is
    _kind = KindOf(host);
    host = WithoutFront(host);
  }
  while ([host hasPrefix:@"\\"] || [host hasPrefix:@"/"]) {
    host = [host substringFromIndex:1];
  }
  if (_kind == 0) {
    host = [host componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/\\"]].firstObject;
  }
  while ([host hasSuffix:@"/"]) {
    host = [host substringToIndex:host.length - 1];
  }
  NSString* shown = [WithoutFront(host) componentsSeparatedByString:@"/"].firstObject;
  if (_busy || host.length == 0) {
    [_fields[0] becomeFirstResponder];
    return;
  }
  [self.view endEditing:YES];
  if (![host.lowercaseString hasPrefix:@"http://"]) {
    host = [kKinds[_kind].front stringByAppendingString:host];
  } else {
    shown = [[host substringFromIndex:7] componentsSeparatedByString:@"/"].firstObject;
  }
  _drive.host = host.UTF8String;
  _drive.user = clean(1).UTF8String;
  _drive.name = clean(3).length ? clean(3).UTF8String : shown.UTF8String;
  NSString* password = _fields[2].text.length || _new ? _fields[2].text : nil;
  xenith::DriveLogin login = xenith::LoginFor(_drive);
  if (password) {
    login.password = password.UTF8String;
  }
  _busy = YES;
  _problem = nil;
  [self rebuild];
  __weak AddDrivePage* weakSelf = self;
  dispatch_async(Worker(), ^{
    std::vector<std::string> shares;
    const xenith::DriveResult result = xenith::NetDrive().Shares(login, shares);
    dispatch_async(dispatch_get_main_queue(), ^{
      AddDrivePage* page = weakSelf;
      if (!page) {
        return;
      }
      page->_busy = NO;
      if (!result) {
        page->_problem = Str(result.text);
        [page rebuild];
        return;
      }
      for (const Drive& known : xenith::Drives()) {
        if (page->_new && known.host == page->_drive.host && known.user == page->_drive.user) {
          page->_drive.id = known.id;  // added again: the same one, so its downloads still know it
        }
      }
      xenith::SaveDrive(page->_drive, password);
      const Drive drive = page->_drive;
      void (^done)(const Drive&) = page->_done;
      [page dismissViewControllerAnimated:YES completion:^{ done(drive); }];
    });
  });
}
@end

// ---- The drives ---

@interface DrivesPage () <NSNetServiceBrowserDelegate, NSNetServiceDelegate>
@end

// NSNetService also gives the host's name, which the newer API keeps to itself.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

@implementation DrivesPage {
  NSNetServiceBrowser* _browser;
  NSMutableArray<NSNetService*>* _found;
  Chosen _chosen;
  NSString* _here;
}

- (instancetype)init { return [self initToChoose:nil]; }

- (instancetype)initToChoose:(Chosen)chosen { return [self initToChoose:chosen title:chosen ? @"Send Where?" : @"Network Drives" here:nil]; }

- (instancetype)initToChoose:(Chosen)chosen title:(NSString*)title here:(NSString*)here {
  self = [super initWithTitle:title color:Hex(0xFF8A5B)];
  _chosen = [chosen copy];
  _here = here;
  _found = [NSMutableArray array];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reload) name:UIApplicationDidBecomeActiveNotification object:nil];
  if (!chosen) {
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(elsewhere) name:xenith::ElsewhereChanged object:nil];
  }
  return self;
}

- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  if (!_browser) {
    _browser = [NSNetServiceBrowser new];
    _browser.delegate = self;
    [_browser searchForServicesOfType:@"_smb._tcp." inDomain:@"local."];
  }
  [self rebuild];
}
- (void)dealloc { [_browser stop]; }
- (void)elsewhere {
  if (self.viewLoaded && self.view.window) {
    [self rebuild];
  }
}

- (void)netServiceBrowser:(NSNetServiceBrowser*)browser didFindService:(NSNetService*)service moreComing:(BOOL)more {
  [_found addObject:service];
  service.delegate = self;
  [service resolveWithTimeout:8];
}
- (void)netServiceBrowser:(NSNetServiceBrowser*)browser didRemoveService:(NSNetService*)service moreComing:(BOOL)more {
  [_found removeObject:service];
  [self rebuild];
}
- (void)netServiceDidResolveAddress:(NSNetService*)service { [self rebuild]; }

- (void)add:(const Drive&)drive isNew:(BOOL)isNew {
  __weak DrivesPage* weakSelf = self;
  [self presentViewController:[[AddDrivePage alloc] initWithDrive:drive isNew:isNew done:^(const Drive& added) {
    [weakSelf rebuild];
    [weakSelf open:added];
  }] animated:YES completion:nil];
}
- (void)addNamed:(NSString*)name host:(NSString*)host {
  [self add:{NSUUID.UUID.UUIDString.UTF8String, name.UTF8String ?: "", host.UTF8String ?: "", ""} isNew:YES];
}
- (void)open:(const Drive&)drive {
  [self presentViewController:[[[FolderPage alloc] initWithDrive:drive share:"" folder:"" chosen:_chosen] saying:_here] animated:YES completion:nil];
}

- (void)build {
  __weak DrivesPage* weakSelf = self;
  const std::vector<Drive> drives = xenith::Drives();
  [self text:_chosen ? @"Choose the drive, then the folder on it."
                     : @"Copy games to this phone from a shared folder on your network, or send games from this phone to it. They play from the phone, so "
                       @"they also run away from home."];
  if (!drives.empty()) {
    NSMutableArray<RoomCard*>* cards = [NSMutableArray array];
    for (const Drive& each : drives) {
      const Drive drive = each;  // a block keeps a reference as one, and the list is gone when it runs
      RoomCard* card = [[RoomCard alloc] initWithSymbol:@"externaldrive.fill.badge.wifi" color:Hex(0xFF8A5B) title:Str(drive.name)
          line:Str(drive.user.empty() ? drive.host + "  ·  guest" : drive.host + "  ·  " + drive.user) value:nil action:^{ [weakSelf open:drive]; }];
      UIButton* more = [UIButton buttonWithType:UIButtonTypeSystem];
      [more setImage:[UIImage systemImageNamed:@"ellipsis.circle"] forState:UIControlStateNormal];
      more.tintColor = [UIColor colorWithWhite:1 alpha:0.6];
      more.frame = CGRectMake(0, 0, 44, 44);
      more.accessibilityLabel = [@"Change " stringByAppendingString:Str(drive.name)];
      [more addAction:[UIAction actionWithHandler:^(UIAction*) { [weakSelf change:drive]; }] forControlEvents:UIControlEventPrimaryActionTriggered];
      card.accessory = more;
      [cards addObject:card];
    }
    [self heading:@"Your Drives"];
    [self cards:cards];
  }
  if (!_chosen) {
    NSMutableArray<RoomCard*>* cards = [NSMutableArray array];
    for (const Drive& each : xenith::DrivesElsewhere()) {
      const Drive drive = each;
      [cards addObject:[[RoomCard alloc] initWithSymbol:@"externaldrive.fill.badge.wifi" color:Hex(0xFF8A5B) title:Str(drive.name) line:[Str(drive.host) stringByAppendingString:@"  ·  needs its password once"]
                                                  value:@"Add" action:^{ [weakSelf add:drive isNew:YES]; }]];
    }
    if (RoomCard* games = ElsewhereCard(self)) {
      [cards addObject:games];
    }
    if (cards.count) {
      [self heading:@"From Your Other Devices"];
      [self cards:cards];
    }
  }
  NSMutableArray<RoomCard*>* near = [NSMutableArray array];
  for (NSNetService* service in _found) {
    NSString* host = [service.hostName hasSuffix:@"."] ? [service.hostName substringToIndex:service.hostName.length - 1] : service.hostName;
    if (!host.length || std::ranges::any_of(drives, [&](const Drive& drive) { return [Str(drive.host) caseInsensitiveCompare:host] == NSOrderedSame; })) {
      continue;
    }
    NSString* name = service.name;
    [near addObject:[[RoomCard alloc] initWithSymbol:@"wifi" color:Hex(0x62E6E8) title:name line:host value:@"Add"
                                              action:^{ [weakSelf addNamed:name host:host]; }]];
  }
  if (near.count) {
    [self heading:@"Found on Your Network"];
    [self cards:near];
  }
  const size_t active = xenith::ActiveDownloads();
  if (!_chosen && !drives.empty()) {
    const xenith::BackupState backup = xenith::StateOfBackup();
    const bool on = backup.kind != xenith::BackupState::Off;
    [self heading:@"Backups"];
    [self cards:@[
      [[RoomCard alloc] initWithSymbol:@"arrow.triangle.2.circlepath" color:Hex(0x5AB6FF) title:@"Automatic Backup" line:on ? backup.title : @"New games and changed saves, by themselves"
                                 value:on ? @"On" : @"Off" action:^{ [weakSelf presentViewController:[BackupPage new] animated:YES completion:nil]; }],
      [[RoomCard alloc] initWithSymbol:@"checkmark.shield" color:Hex(0x8CFA1A) title:@"Check My Backups" line:@"Is everything you sent still there?" value:nil
                                action:^{ [weakSelf presentViewController:[CheckPage new] animated:YES completion:nil]; }],
    ]];
  }
  self.y += 6;
  if (_chosen) {
    [self buttons:@[ style::Button(@"Add by Address", @"plus", drives.empty() && !near.count, ^{ [weakSelf addNamed:@"" host:@""]; }) ]];
    return;
  }
  [self buttons:@[
    style::Button(@"Send Games", @"arrow.up", !drives.empty(), ^{
      [weakSelf presentViewController:[[SendPage alloc] initWithPlace:nil] animated:YES completion:nil];
    }),
    style::Button(@"Add by Address", @"plus", drives.empty() && !near.count, ^{ [weakSelf addNamed:@"" host:@""]; }),
    style::Button(active ? [NSString stringWithFormat:@"Downloads (%zu)", active] : @"Downloads", @"arrow.down.circle", false, ^{
      [weakSelf presentViewController:[DownloadsPage new] animated:YES completion:nil];
    }),
  ]];
}

- (void)change:(const Drive&)drive {
  const Drive one = drive;
  UIAlertController* sheet = [UIAlertController alertControllerWithTitle:Str(drive.name) message:nil preferredStyle:UIAlertControllerStyleAlert];
  sheet.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  [sheet addAction:[UIAlertAction actionWithTitle:@"Edit" style:UIAlertActionStyleDefault handler:^(UIAlertAction*) { [self add:one isNew:NO]; }]];
  [sheet addAction:[UIAlertAction actionWithTitle:@"Remove from Xenith" style:UIAlertActionStyleDestructive handler:^(UIAlertAction*) {
    xenith::ForgetDrive(one.id);
    [self rebuild];
  }]];
  [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  [self presentViewController:sheet animated:YES completion:nil];
}
@end
#pragma clang diagnostic pop

// ---- Games that another device sent there ---

// Where the list stands, in a line.
static NSString* ElsewhereLine() {
  using enum xenith::ElsewhereLook;
  if (const size_t games = xenith::GamesElsewhere().size()) {
    return [NSString stringWithFormat:games == 1 ? @"%zu game that is not on this phone" : @"%zu games that are not on this phone", games];
  }
  switch (xenith::LookOfBackups()) {
    case Looking: return @"Looking for what your other devices sent there";
    case Failed: return @"The list of your other devices could not be read now";
    case NoCloud: return nil;
    case Done: return xenith::DevicesWithBackups() ? @"All of them are on this phone too" : @"No list yet: open Xenith on your other device once";
  }
  return nil;
}

RoomCard* ElsewhereCard(UIViewController* page) {
  NSString* line = ElsewhereLine();
  __weak UIViewController* weak = page;
  return line ? [[RoomCard alloc] initWithSymbol:@"arrow.down.circle.fill" color:Hex(0x5AB6FF) title:@"Games on Your Drive" line:line value:nil
                                          action:^{ [weak presentViewController:[ElsewherePage new] animated:YES completion:nil]; }] : nil;
}

void GetGameFromDrive(UIViewController* from, const xenith::ElsewhereBackup& backup) {
  const xenith::ElsewhereBackup one = backup;
  __weak UIViewController* below = from;
  if (xenith::DriveHere(one.drive)) {
    xenith::GetFromDrive(one);
    [from presentViewController:[DownloadsPage new] animated:YES completion:nil];
    return;
  }
  [from presentViewController:[[[AddDrivePage alloc] initWithDrive:one.drive isNew:YES done:^(const Drive&) {
    if (xenith::DriveHere(one.drive)) {
      xenith::GetFromDrive(one);
      [below presentViewController:[DownloadsPage new] animated:YES completion:nil];
    } else {
      ShowText(below, @"Another Drive", [NSString stringWithFormat:@"%@ is on %@, at another address than the one you entered.", Str(one.title), Str(one.drive.name)]);
    }
  }] saying:[NSString stringWithFormat:@"%@ is on this drive. Enter its password once on this phone; the copy starts after that.", Str(one.title)]] animated:YES completion:nil];
}

@implementation ElsewherePage {
  std::vector<xenith::ElsewhereBackup> _games;
  NSString* _shape;  // what of it is on its way
}
- (instancetype)init {
  self = [super initWithTitle:@"Games on Your Drive" color:Hex(0x5AB6FF)];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed) name:xenith::DownloadsChanged object:nil];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed) name:xenith::ElsewhereChanged object:nil];
  return self;
}

- (const xenith::Download*)comingOf:(const xenith::ElsewhereBackup&)game {
  const std::optional<Drive> drive = xenith::DriveHere(game.drive);
  for (const xenith::Download& item : xenith::Downloads()) {
    if (drive && !item.up() && item.state != xenith::DownloadState::Done && item.from.drive == drive->id && item.from.share == game.from.share &&
        std::ranges::contains(item.from.paths, game.from.paths.front())) {
      return &item;
    }
  }
  return nullptr;
}
- (NSString*)shape {
  NSMutableString* shape = [NSMutableString string];
  for (const xenith::ElsewhereBackup& game : _games) {
    const xenith::Download* coming = [self comingOf:game];
    [shape appendString:!coming ? @"-" : coming->state == xenith::DownloadState::Failed ? @"!" : @"+"];
  }
  return [NSString stringWithFormat:@"%@ %zu %d", shape, xenith::GamesElsewhere().size(), int(xenith::LookOfBackups())];
}
- (void)changed {
  if (self.viewLoaded && ![_shape isEqual:[self shape]]) {
    [self rebuild];
  }
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  if (xenith::GamesElsewhere().empty()) {
    xenith::LookForBackups();
  }
  [self changed];
}

- (void)build {
  __weak ElsewherePage* weakSelf = self;
  _games = xenith::GamesElsewhere();
  _shape = [self shape];
  if (_games.empty()) {
    [self text:[ElsewhereLine() ?: @"Turn on sync in Settings → Saves on both devices, so that they can tell each other what is on your drive" stringByAppendingString:@"."]];
    return;
  }
  [self text:@"Your other devices put these games on your drive. Nothing is copied by itself: tap the ones you want on this phone. PS Vita and ScummVM games are not in the list: they cannot come back from a drive yet."];
  NSMutableDictionary<NSString*, NSMutableArray<RoomCard*>*>* consoles = [NSMutableDictionary dictionary];
  for (const xenith::ElsewhereBackup& each : _games) {
    const xenith::ElsewhereBackup game = each;
    const xenith::Download* coming = [self comingOf:game];
    const bool failed = coming && coming->state == xenith::DownloadState::Failed;
    NSMutableArray<NSString*>* line = [NSMutableArray array];
    if (game.size) {
      [line addObject:ByteText(game.size)];
    }
    [line addObject:Str(game.drive.name)];
    RoomCard* card = [[RoomCard alloc] initWithSymbol:@"gamecontroller.fill" color:Hex(0x5AB6FF) title:Str(game.title) line:[line componentsJoinedByString:@"  ·  "]
                                                value:failed ? @"Failed" : coming ? @"On Its Way" : @"Get" action:^{
      if (coming) {
        [weakSelf presentViewController:[DownloadsPage new] animated:YES completion:nil];
      } else if (weakSelf) {
        GetGameFromDrive(weakSelf, game);
      }
    }];
    if (const xenith::Game* known = xenith::LibraryGame(game.game)) {
      card.picture = Cover(*known);
    }
    NSString* console = game.console.empty() ? @"Other Games" : ConsoleTitle(game.console);
    consoles[console] = consoles[console] ?: [NSMutableArray array];
    [consoles[console] addObject:card];
  }
  for (NSString* console in [consoles.allKeys sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
    [self heading:console];
    [self cards:consoles[console]];
  }
}
@end

// ---- Games to a drive ---

@implementation DrivePlace {
@public
  Drive _drive;
  std::string _share, _folder;
}
- (instancetype)initWithDrive:(const Drive&)drive share:(const std::string&)share folder:(const std::string&)folder {
  self = [super init];
  _drive = drive;
  _share = share;
  _folder = folder;
  return self;
}
@end

// Puts the games in the queue, leaves every page above `from` and shows the queue there.
static void QueueGames(UIViewController* from, const std::vector<std::pair<const xenith::Game*, uint64_t>>& games, const Drive& drive,
                       const std::string& share, const std::string& folder) {
  size_t added = 0;
  for (const auto& [game, size] : games) {
    added += xenith::AddUpload(drive, share, folder, *game, size);
  }
  [[UINotificationFeedbackGenerator new] notificationOccurred:added ? UINotificationFeedbackTypeSuccess : UINotificationFeedbackTypeWarning];
  [from dismissViewControllerAnimated:YES completion:^{ [from presentViewController:[DownloadsPage new] animated:YES completion:nil]; }];
}

void SendToDrive(UIViewController* from, const xenith::Game& game) {
  const xenith::Game* const one = &game;  // the library's, which stays
  __weak UIViewController* page = from;
  __block uint64_t size = 0;
  for (const xenith::Facts& facts : xenith::LibraryFacts()) {
    size = facts.id == game.id ? facts.size : size;
  }
  [from presentViewController:[[DrivesPage alloc] initToChoose:^(const Drive& drive, const std::string& share, const std::string& folder) {
    if (UIViewController* back = page) {
      QueueGames(back, {{one, size}}, drive, share, folder);
    }
  }] animated:YES completion:nil];
}

@implementation SendPage {
  DrivePlace* _place;
  std::vector<xenith::Facts> _facts;  // of the games that have files here
  std::set<std::string> _picked;
  std::map<std::string, xenith::Backup> _kept;  // on a drive already
  std::map<std::string, xenith::Backup> _lost;  // sent to one, but Check My Backups did not find it there
  std::set<std::string> _onTheWay;
  NSMutableDictionary<NSString*, RoomTile*>* _shownTiles;
  UIVisualEffectView* _bar;
  UILabel *_count, *_weight;
  UIButton* _go;
  BOOL _measured;
  size_t _games;  // in the library when their files were last measured
}

- (instancetype)initWithPlace:(DrivePlace*)place {
  self = [super initWithTitle:@"Send Games" color:Hex(0xFF8A5B)];
  _place = place;
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  _bar = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark]];
  _bar.layer.cornerRadius = 24;
  _bar.layer.cornerCurve = kCACornerCurveContinuous;
  _bar.layer.borderWidth = 1;
  _bar.layer.borderColor = style::Line().CGColor;
  _bar.clipsToBounds = YES;
  _count = Words(17, UIFontWeightHeavy, UIColor.whiteColor);
  _weight = Words(13, UIFontWeightMedium, style::Quiet());
  __weak SendPage* weakSelf = self;
  _go = style::Button(_place ? @"Send" : @"Choose Folder", _place ? @"arrow.up" : @"folder", true, ^{ [weakSelf go]; });
  _go.translatesAutoresizingMaskIntoConstraints = YES;
  for (UIView* view in @[ _count, _weight, _go ]) {
    [_bar.contentView addSubview:view];
  }
  [self.view addSubview:_bar];
  _bar.alpha = 0;
  [self gather];
  [self measure];
}

- (void)measure {
  _games = xenith::LibraryGames().size();
  __weak SendPage* weakSelf = self;
  xenith::MeasureLibrary(^{
    if (SendPage* page = weakSelf) {
      page->_measured = YES;
      [page gather];
      [page rebuild];
      [page showBar];
    }
  });
}

// The library was read anew. Opened early, this page came before the emulators' games.
- (void)reload {
  if (_games != xenith::LibraryGames().size()) {
    [self measure];
  }
}

- (void)gather {
  _facts = xenith::LibraryFacts();
  std::erase_if(_facts, [](const xenith::Facts& facts) { return !facts.removable; });
  _kept.clear();
  _lost.clear();
  _onTheWay.clear();
  for (const xenith::Facts& facts : _facts) {
    if (const auto places = xenith::BackupsOf(facts.id); !places.empty()) {
      (places.front().Lost() ? _lost : _kept)[facts.id] = places.front();
    }
  }
  for (const xenith::Download& item : xenith::Downloads()) {
    if (item.up() && item.state != xenith::DownloadState::Done && item.state != xenith::DownloadState::Failed) {
      _onTheWay.insert(item.game);
    }
  }
  std::ranges::sort(_facts, {}, [](const xenith::Facts& facts) {
    const xenith::Game* game = xenith::LibraryGame(facts.id);
    return std::pair(facts.console, std::string(Str(game ? game->title : "").lowercaseString.UTF8String));
  });
}

- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  const UIEdgeInsets safe = self.view.safeAreaInsets;
  const CGFloat w = self.view.bounds.size.width, wide = MIN(560, w - MAX(16, safe.left) - MAX(16, safe.right));
  const CGFloat button = style::ButtonWidth(_go.configuration.title, true) + 8;
  _bar.frame = CGRectMake((w - wide) / 2, self.view.bounds.size.height - MAX(safe.bottom, 16) - 70, wide, 70);
  _go.frame = CGRectMake(wide - button - 12, 12, button, 46);
  _count.frame = CGRectMake(20, 14, wide - button - 40, 22);
  _weight.frame = CGRectMake(20, 37, wide - button - 40, 18);
  self.scroll.contentInset = UIEdgeInsetsMake(0, 0, 90, 0);
}

- (void)showBar {
  uint64_t size = 0;
  for (const xenith::Facts& facts : _facts) {
    size += _picked.contains(facts.id) ? facts.size : 0;
  }
  _count.text = _picked.size() == 1 ? @"1 game" : [NSString stringWithFormat:@"%zu games", _picked.size()];
  _weight.text = size ? ByteText(size) : @"";
  if (const auto kept = _picked.size() == 1 ? _kept.find(*_picked.begin()) : _kept.end(); kept != _kept.end()) {  // where exactly, and since when
    const xenith::Backup& place = kept->second;
    NSString* when = @"";
    if (place.when) {
      NSDateFormatter* day = [NSDateFormatter new];
      [day setLocalizedDateFormatFromTemplate:@"MMMd"];
      when = [[day stringFromDate:[NSDate dateWithTimeIntervalSince1970:place.when]] stringByAppendingString:@"  ·  "];
    }
    _count.text = [@"On " stringByAppendingString:Str(place.drive)];
    _weight.text = [when stringByAppendingString:Str(place.place)];
    _weight.lineBreakMode = NSLineBreakByTruncatingMiddle;  // the folder's own name is at the end
  }
  [UIView animateWithDuration:Still() ? 0 : 0.2 animations:^{ self->_bar.alpha = self->_picked.empty() ? 0 : 1; }];
}

- (void)mark:(const std::string&)game {
  RoomTile* tile = _shownTiles[Str(game)];
  const bool picked = _picked.contains(game), kept = _kept.contains(game), lost = _lost.contains(game);
  tile.badge = Plate(picked ? @"checkmark" : kept ? @"externaldrive.fill" : lost ? @"exclamationmark" : @"circle", Hex(picked ? 0x8CFA1A : kept ? 0x5AB6FF : lost ? 0xFF8A5B : 0x59625B), 34);
  tile.tint = picked ? Hex(0x8CFA1A) : kept ? Hex(0x5AB6FF) : lost ? Hex(0xFF8A5B) : style::Quiet();
  tile.accessibilityTraits = UIAccessibilityTraitButton | (picked ? UIAccessibilityTraitSelected : 0);
}

- (void)pick:(const std::string&)game {
  if (!_picked.erase(game)) {
    _picked.insert(game);
  }
  [[UISelectionFeedbackGenerator new] selectionChanged];
  [self mark:game];
  [self showBar];
}

- (NSString*)lineOf:(const xenith::Facts&)facts {
  NSString* size = facts.size ? ByteText(facts.size) : nil;
  NSString* where = _onTheWay.contains(facts.id) ? @"On its way" : nil;
  if (const auto kept = _kept.find(facts.id); !where && kept != _kept.end()) {
    where = [@"On " stringByAppendingString:Str(kept->second.drive)];
  }
  if (const auto lost = _lost.find(facts.id); !where && lost != _lost.end()) {
    where = [lost->second.found == xenith::Found::Missing ? @"Missing on " : @"Different on " stringByAppendingString:Str(lost->second.drive)];
  }
  return size && where ? [NSString stringWithFormat:@"%@  ·  %@", size, where] : size ?: where ?: @"";
}

- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  if (_measured) {  // back from the drives or the queue: what was sent meanwhile
    [self gather];
    [self rebuild];
  }
}

- (void)build {
  _shownTiles = [NSMutableDictionary dictionary];
  [self text:_place ? [NSString stringWithFormat:@"Pick what goes to %@. The games stay on this phone too.",
                                                 Str(_place->_folder.empty() ? _place->_share : fs::path(_place->_folder).filename().string())]
                    : @"Pick the games, then the folder on your drive. They stay on this phone too; once they are on the drive, Storage can free their "
                      @"space here and get them back from it."];
  if (_facts.empty()) {
    [self cards:@[ [[RoomCard alloc] initWithSymbol:@"tray" color:Hex(0x7C877E) title:_measured ? @"No game files on this phone" : @"Looking at your games"
                                               line:nil value:nil action:nil] ]];
    return;
  }
  __weak SendPage* weakSelf = self;
  std::vector<std::string> rest;  // neither on a drive nor on its way to one
  uint64_t restSize = 0;
  for (const xenith::Facts& facts : _facts) {
    if (!_kept.contains(facts.id) && !_onTheWay.contains(facts.id)) {
      rest.push_back(facts.id);
      restSize += facts.size;
    }
  }
  if (!_kept.empty()) {
    [self cards:@[ [[RoomCard alloc] initWithSymbol:rest.empty() ? @"checkmark" : @"externaldrive.fill" color:Hex(rest.empty() ? 0x8CFA1A : 0x5AB6FF)
                                              title:rest.empty() ? @"Everything is backed up" : [NSString stringWithFormat:@"%zu of %zu games are backed up", _kept.size(), _facts.size()]
                                               line:rest.empty() ? @"Each game here was sent to a drive or came from one." : @"The ones with the blue drive were sent to a drive or came from one."
                                              value:nil action:nil] ]];
    if (!rest.empty()) {
      const bool picked = std::ranges::all_of(rest, [&](const std::string& id) { return self->_picked.contains(id); });
      NSString* title = picked ? @"Pick None" : [NSString stringWithFormat:@"Pick the Other %zu (%@)", rest.size(), ByteText(restSize)];
      [self buttons:@[ style::Button(title, picked ? @"circle" : @"checkmark.circle", false, ^{
        if (SendPage* page = weakSelf) {
          page->_picked.clear();
          if (!picked) {
            page->_picked.insert(rest.begin(), rest.end());
          }
          [page rebuild];
          [page showBar];
        }
      }) ]];
    }
  }
  for (size_t at = 0; at < _facts.size();) {
    size_t until = at;
    std::vector<std::string> ids;
    uint64_t size = 0;
    for (; until < _facts.size() && _facts[until].console == _facts[at].console; ++until) {
      ids.push_back(_facts[until].id);
      size += _facts[until].size;
    }
    [self heading:ConsoleTitle(_facts[at].console)];
    NSMutableArray<RoomTile*>* tiles = [NSMutableArray array];
    for (size_t i = at; i < until; ++i) {
      const xenith::Game* game = xenith::LibraryGame(_facts[i].id);
      if (!game) {
        continue;
      }
      const std::string id = _facts[i].id;
      RoomTile* tile = [[RoomTile alloc] initWithGame:*game line:[self lineOf:_facts[i]] action:^{ [weakSelf pick:id]; }];
      _shownTiles[Str(id)] = tile;
      [self mark:id];
      [tiles addObject:tile];
    }
    const bool all = std::ranges::all_of(ids, [&](const std::string& id) { return self->_picked.contains(id); });
    if (ids.size() > 1) {
      [self buttons:@[ style::Button(all ? @"Pick None" : [NSString stringWithFormat:@"Pick All (%@)", ByteText(size)], all ? @"circle" : @"checkmark.circle", false, ^{
        if (SendPage* page = weakSelf) {
          for (const std::string& id : ids) {
            all ? void(page->_picked.erase(id)) : void(page->_picked.insert(id));
          }
          [page rebuild];
          [page showBar];
        }
      }) ]];
      self.y -= 6;
    }
    [self tiles:tiles];
    at = until;
  }
}

- (void)go {
  std::vector<std::pair<const xenith::Game*, uint64_t>> games;
  for (const xenith::Facts& facts : _facts) {
    if (const xenith::Game* game = _picked.contains(facts.id) ? xenith::LibraryGame(facts.id) : nullptr) {
      games.push_back({game, facts.size});
    }
  }
  if (games.empty()) {
    return;
  }
  UIViewController* back = self.presentingViewController;
  if (_place) {
    QueueGames(back, games, _place->_drive, _place->_share, _place->_folder);
    return;
  }
  __weak UIViewController* page = back;
  [self presentViewController:[[DrivesPage alloc] initToChoose:^(const Drive& drive, const std::string& share, const std::string& folder) {
    if (UIViewController* under = page) {
      QueueGames(under, games, drive, share, folder);
    }
  }] animated:YES completion:nil];
}

- (void)press:(PadButton)button {
  if (button == PadY) {
    [self go];
    return;
  }
  [super press:button];
}
@end
