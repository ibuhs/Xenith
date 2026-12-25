#import "rows_view.h"

#include <algorithm>
#include <cmath>
#include <map>

#import "continue_row.h"
#import "cover_cell.h"
#import "dialogs.h"
#import "style.h"

using xenith::Game;
using xenith::GameRow;

namespace {

constexpr CGFloat kHead = 34;     // a row's title
constexpr CGFloat kBetween = 16;  // below a row's covers
constexpr CGFloat kApart = 12;    // covers
constexpr CGFloat kFirst = 10;    // above the first row, where the covers fade out
constexpr CGFloat kPageHead = 54;
constexpr CGFloat kHint = 26;     // the text of a row without games
constexpr CGFloat kEmpty = 84;    // the card of a console without games

NSString* const kHomeRows = @"HomeRows";

bool Reachable(const GameRow& row) { return !row.games.empty(); }
CGFloat Inner(const GameRow& row, CGFloat side) { return Reachable(row) ? side : row.takes_games ? kEmpty : kHint; }

// A console that waits for its first game: its photo, and all of it a button that offers to add one.
UIButton* EmptyCard() {
  UIButton* card = [UIButton buttonWithType:UIButtonTypeCustom];
  card.backgroundColor = [UIColor colorWithWhite:1 alpha:0.07];
  card.layer.cornerRadius = 18;
  card.layer.cornerCurve = kCACornerCurveContinuous;
  card.layer.borderWidth = 1;
  card.layer.borderColor = style::Line().CGColor;
  card.showsMenuAsPrimaryAction = YES;
  return card;
}

NSInteger IndexOf(const GameRow& row, const std::string& game) {
  const auto at = std::ranges::find_if(row.games, [&](const Game* one) { return one->id == game; });
  return at == row.games.end() ? -1 : at - row.games.begin();
}

NSAttributedString* Named(NSString* name, size_t count, CGFloat size, bool counted) {
  NSMutableAttributedString* text = [[NSMutableAttributedString alloc]
      initWithString:name attributes:@{NSFontAttributeName : style::Text(size, UIFontWeightBold), NSForegroundColorAttributeName : UIColor.whiteColor}];
  if (counted) {
    [text appendAttributedString:[[NSAttributedString alloc]
        initWithString:[NSString stringWithFormat:@"   %zu", count]
            attributes:@{NSFontAttributeName : style::Text(size - 4, UIFontWeightSemibold), NSForegroundColorAttributeName : style::Quiet()}]];
  }
  return text;
}

NSString* Spoken(NSString* name, size_t count) {
  return [NSString stringWithFormat:@"%@, %zu game%s", name, count, count == 1 ? "" : "s"];
}

}  // namespace

namespace xenith {
bool HomeInRows() { return [NSUserDefaults.standardUserDefaults boolForKey:kHomeRows]; }
void SetHomeInRows(bool rows) { [NSUserDefaults.standardUserDefaults setBool:rows forKey:kHomeRows]; }
}  // namespace xenith

#pragma mark - One row

@interface GameLine () <UICollectionViewDataSource, UICollectionViewDelegate>
@end

@implementation GameLine {
  GameRow _row;
  UIButton* _title;
  UILabel* _hint;
  UIButton* _card;  // of an empty console, with these on it
  UIImageView* _photo;
  UILabel* _add;
  UICollectionView* _covers;
  UICollectionViewFlowLayout* _layout;
  CGFloat _side, _left, _right;
  BOOL _guided;  // a scroll of the controller's goes on
}

+ (CGFloat)heightFor:(CGFloat)side {
  return kHead + side;
}

- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  _focus = -1;
  __weak GameLine* weakSelf = self;
  UIButtonConfiguration* look = [UIButtonConfiguration plainButtonConfiguration];
  look.contentInsets = NSDirectionalEdgeInsetsZero;
  look.imagePlacement = NSDirectionalRectEdgeTrailing;
  look.imagePadding = 7;
  look.baseForegroundColor = UIColor.whiteColor;
  look.titleLineBreakMode = NSLineBreakByTruncatingTail;
  look.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightBold];
  _title = [UIButton buttonWithConfiguration:look primaryAction:[UIAction actionWithHandler:^(UIAction*) {
    if (weakSelf.titleTapped) {
      weakSelf.titleTapped();
    }
  }]];
  _title.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
  [self addSubview:_title];
  _hint = [UILabel new];
  _hint.font = style::Text(14);
  _hint.textColor = style::Quiet();
  [self addSubview:_hint];
  _card = EmptyCard();
  _photo = [UIImageView new];
  _photo.contentMode = UIViewContentModeScaleAspectFit;
  _add = [UILabel new];
  _add.font = style::Text(15, UIFontWeightSemibold);
  _add.textColor = style::Accent();
  _add.text = @"Add Games";
  [_card addSubview:_photo];
  [_card addSubview:_add];
  [self insertSubview:_card belowSubview:_hint];
  _layout = [UICollectionViewFlowLayout new];
  _layout.scrollDirection = UICollectionViewScrollDirectionHorizontal;
  _layout.minimumLineSpacing = kApart;
  _layout.minimumInteritemSpacing = 0;
  _covers = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:_layout];
  _covers.backgroundColor = UIColor.clearColor;
  _covers.showsHorizontalScrollIndicator = NO;
  _covers.alwaysBounceHorizontal = YES;
  _covers.clipsToBounds = NO;
  _covers.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  _covers.dataSource = self;
  _covers.delegate = self;
  [_covers registerClass:CoverCell.class forCellWithReuseIdentifier:@"cover"];
  [_covers registerClass:ContinueCard.class forCellWithReuseIdentifier:@"card"];
  [self addSubview:_covers];
  return self;
}

- (CGSize)size {
  return CGSizeMake(_row.Continues() ? std::round(_side * 16 / 9) : _side, _side);
}

- (void)showRow:(const GameRow&)row side:(CGFloat)side left:(CGFloat)left right:(CGFloat)right place:(CGFloat)place {
  _row = row;
  _side = side;
  _left = left;
  _right = right;
  const bool opens = !_row.Continues() && Reachable(_row);
  _title.userInteractionEnabled = opens || (!_row.games.size() && !_row.takes_games);
  [self showTitle];
  _title.accessibilityLabel = Spoken(_row.name, _row.games.size());
  _title.accessibilityTraits = opens ? UIAccessibilityTraitButton : UIAccessibilityTraitHeader;
  _title.menu = [self.owner rowsMenuOfTitle:_row.id];
  _hint.text = _row.hint;
  _hint.hidden = Reachable(_row);
  _hint.isAccessibilityElement = !_row.takes_games;
  _card.hidden = !_row.takes_games;
  _photo.image = _row.photo;
  if (_row.takes_games) {
    _card.menu = [self.owner rowsMenuToAdd];
    _card.accessibilityLabel = [NSString stringWithFormat:@"Add games for %@", _row.name];
  }
  _covers.hidden = !Reachable(_row);
  _layout.itemSize = [self size];
  _layout.sectionInset = UIEdgeInsetsMake(0, left, 0, right);
  [self setNeedsLayout];
  [self layoutIfNeeded];
  [_covers reloadData];
  [_covers layoutIfNeeded];
  const CGFloat most = std::max<CGFloat>(0, [self width] - _covers.bounds.size.width);
  const CGFloat x = std::clamp<CGFloat>(place, 0, most);
  if (!_covers.dragging && !_covers.decelerating && _covers.contentOffset.x != x) {
    [_covers setContentOffset:CGPointMake(x, 0) animated:NO];
    [_covers layoutIfNeeded];
  }
}

- (CGFloat)width {
  const CGFloat count = CGFloat(_row.games.size());
  return _left + _right + count * [self size].width + std::max<CGFloat>(0, count - 1) * kApart;
}

- (CGFloat)place {
  return _covers.contentOffset.x;
}

- (void)showTitle {
  UIButtonConfiguration* look = _title.configuration;
  look.attributedTitle = Named(_row.name ?: @"", _row.games.size(), 18, !_row.Continues() && !_row.takes_games);
  const bool opens = !_row.Continues() && Reachable(_row);
  NSString* pad = opens && _focus >= 0 ? [ControllerInput symbolFor:PadTabNext] : nil;
  look.image = opens ? [UIImage systemImageNamed:pad ?: @"chevron.right"] : nil;
  look.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:pad ? 17 : 12 weight:UIImageSymbolWeightBold];
  _title.configuration = look;
  [self setNeedsLayout];  // it may have become wider
}

- (void)layoutSubviews {
  [super layoutSubviews];
  const CGFloat wide = self.bounds.size.width;
  const CGFloat title = std::min(std::ceil([_title sizeThatFits:CGSizeMake(CGFLOAT_MAX, kHead)].width) + 14, wide - _left - _right);
  _title.frame = CGRectMake(_left, 0, std::max<CGFloat>(title, 44), kHead);
  _hint.frame = CGRectMake(_left, kHead - 4, wide - _left - _right, kHint);
  if (_row.takes_games) {
    _card.frame = CGRectMake(_left, kHead, std::min<CGFloat>(wide - _left - _right, 420), kEmpty);
    _photo.frame = CGRectMake(14, 10, 100, kEmpty - 20);
    _hint.frame = CGRectMake(_left + 132, kHead + kEmpty / 2 - 23, _card.bounds.size.width - 146, 22);
    _add.frame = CGRectMake(132, kEmpty / 2 + 1, _card.bounds.size.width - 146, 22);
  }
  _covers.frame = CGRectMake(0, kHead, wide, _side);
}

- (void)setFocus:(NSInteger)focus {
  const bool other = (_focus >= 0) != (focus >= 0);
  _focus = focus;
  if (other) {
    [self showTitle];
  }
  for (UICollectionViewCell* cell in _covers.visibleCells) {
    [(CoverCell*)cell setFocus:[_covers indexPathForCell:cell].item == focus ? 1 : 0];
  }
}

- (void)reveal:(NSInteger)item animated:(BOOL)animated {
  if (item < 0) {
    return;
  }
  // As far as it takes to see the cover and the beginning of the next one.
  const CGFloat room = _covers.bounds.size.width, step = [self size].width + kApart;
  const CGFloat first = CGFloat(item) * step, last = first + _left + [self size].width + _right + 28 - room;
  const CGFloat most = std::max<CGFloat>(0, [self width] - room);
  const CGFloat x = std::clamp(std::clamp(_covers.contentOffset.x, std::min(last, first), first), 0.0, most);
  if (std::abs(x - _covers.contentOffset.x) < 0.5) {
    return;
  }
  [_covers setContentOffset:CGPointMake(x, 0) animated:animated];
  if (self.scrolled) {
    self.scrolled(x);
  }
}

- (NSInteger)firstInView {
  const CGFloat step = [self size].width + kApart;
  return std::clamp<NSInteger>(NSInteger(std::ceil((_covers.contentOffset.x - 6) / step)), 0, std::max<NSInteger>(0, NSInteger(_row.games.size()) - 1));
}

- (void)check:(NSInteger (&)[3])faults {
  for (UICollectionViewCell* cell in _covers.visibleCells) {
    ++faults[[cell isKindOfClass:CoverCell.class] ? ((CoverCell*)cell).fault : 0];
  }
}

- (NSInteger)collectionView:(UICollectionView*)view numberOfItemsInSection:(NSInteger)section {
  return NSInteger(_row.games.size());
}

- (UICollectionViewCell*)collectionView:(UICollectionView*)view cellForItemAtIndexPath:(NSIndexPath*)path {
  const size_t at = size_t(path.item);
  const Game& game = *_row.games[at];
  if (_row.Continues()) {
    ContinueCard* card = [view dequeueReusableCellWithReuseIdentifier:@"card" forIndexPath:path];
    const Game* one = &game;
    __weak id<GameRowsOwner> owner = self.owner;
    [card showGame:game console:at < _row.consoles.size() ? Str(_row.consoles[at]) : @"" art:^UIImage* { return [owner rowsArtOf:*one]; }];
    [card setFocus:path.item == _focus ? 1 : 0];
    return card;
  }
  CoverCell* cell = [view dequeueReusableCellWithReuseIdentifier:@"cover" forIndexPath:path];
  cell.soon = YES;
  cell.grid = YES;
  [cell showGame:game];
  [cell setFocus:path.item == _focus ? 1 : 0];
  return cell;
}

- (void)collectionView:(UICollectionView*)view didSelectItemAtIndexPath:(NSIndexPath*)path {
  if (self.tapped) {
    self.tapped(path.item);
  }
}

- (UIContextMenuConfiguration*)collectionView:(UICollectionView*)view
    contextMenuConfigurationForItemAtIndexPath:(NSIndexPath*)path
                                         point:(CGPoint)point {
  return size_t(path.item) < _row.games.size() ? [self.owner rowsMenuOf:*_row.games[size_t(path.item)] continuing:_row.Continues()] : nil;
}

- (void)scrollViewDidScroll:(UIScrollView*)scroll {
  if (self.scrolled && (scroll.dragging || scroll.decelerating)) {
    self.scrolled(scroll.contentOffset.x);
  }
}
@end

@interface LineCell : UICollectionViewCell
@property(nonatomic, readonly) GameLine* line;
@end

@implementation LineCell
- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  _line = [[GameLine alloc] initWithFrame:self.contentView.bounds];
  _line.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self.contentView addSubview:_line];
  return self;
}
@end

#pragma mark - All rows

// The cards of empty consoles are buttons: a finger that moves on one scrolls all the same.
@interface RowsList : UICollectionView
@end
@implementation RowsList
- (BOOL)touchesShouldCancelInContentView:(UIView*)view {
  return YES;
}
@end

@interface RowsView () <UICollectionViewDataSource, UICollectionViewDelegateFlowLayout>
@end

@implementation RowsView {
  std::vector<GameRow> _rows;
  std::string _current;                                           // the selected row
  std::map<std::string, std::pair<std::string, NSInteger>> _chosen;  // in each row: the game, and where it was
  std::map<std::string, CGFloat> _places;                         // how far each row is scrolled
  UICollectionView* _lines;
  UICollectionViewFlowLayout* _linesLayout;
  CGFloat _side, _left, _right, _bottom;
  NSInteger _columns;
  BOOL _full;
  CGFloat _dragStart;

  UIView* _page;  // over the rows
  UIButton* _back;
  UILabel* _pageTitle;
  UILabel* _nothing;
  UICollectionView* _grid;
  UICollectionViewFlowLayout* _gridLayout;
  GameRow _shown;  // the row the page shows; its id is empty while there is none
  std::pair<std::string, NSInteger> _shownGame;
  NSInteger _across;  // covers next to each other
}

- (UICollectionView*)listWith:(UICollectionViewFlowLayout*)layout {
  UICollectionView* list = [[RowsList alloc] initWithFrame:CGRectZero collectionViewLayout:layout];
  list.backgroundColor = UIColor.clearColor;
  list.showsVerticalScrollIndicator = NO;
  list.alwaysBounceVertical = YES;
  list.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  list.dataSource = self;
  list.delegate = self;
  return list;
}

- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  _columns = 3;
  _side = 110;
  _linesLayout = [UICollectionViewFlowLayout new];
  _linesLayout.minimumLineSpacing = 0;
  _linesLayout.minimumInteritemSpacing = 0;
  _lines = [self listWith:_linesLayout];
  [_lines registerClass:LineCell.class forCellWithReuseIdentifier:@"line"];
  [self addSubview:_lines];

  _page = [UIView new];
  _page.hidden = YES;
  _gridLayout = [UICollectionViewFlowLayout new];
  _gridLayout.minimumLineSpacing = _gridLayout.minimumInteritemSpacing = kApart;
  _grid = [self listWith:_gridLayout];
  [_grid registerClass:CoverCell.class forCellWithReuseIdentifier:@"cover"];
  __weak RowsView* weakSelf = self;
  _back = style::Button(@"Back", @"chevron.left", false, ^{ [weakSelf closePage]; });
  _back.translatesAutoresizingMaskIntoConstraints = YES;
  _back.accessibilityLabel = @"Back to the rows";
  _pageTitle = [UILabel new];
  _pageTitle.accessibilityTraits |= UIAccessibilityTraitHeader;
  _pageTitle.adjustsFontSizeToFitWidth = YES;
  _pageTitle.minimumScaleFactor = 0.7;
  _nothing = [UILabel new];
  _nothing.font = style::Text(15);
  _nothing.textColor = style::Quiet();
  _nothing.numberOfLines = 0;
  _nothing.text = @"No games here with this filter.";
  for (UIView* view in @[ _grid, _nothing, _pageTitle, _back ]) {
    [_page addSubview:view];
  }
  [self addSubview:_page];
  UIScreenEdgePanGestureRecognizer* edge = [[UIScreenEdgePanGestureRecognizer alloc] initWithTarget:self action:@selector(edge:)];
  edge.edges = UIRectEdgeLeft;
  [_page addGestureRecognizer:edge];
  [self showHints];
  return self;
}

- (void)edge:(UIScreenEdgePanGestureRecognizer*)pan {
  if (pan.state == UIGestureRecognizerStateEnded && [pan translationInView:self].x > 50) {
    [self closePage];
  }
}

#pragma mark Places

- (void)layoutSubviews {
  [super layoutSubviews];
  const CGSize room = self.bounds.size;
  const CGRect lines = CGRectMake(0, 0, room.width, std::max(room.height, _reach));
  if (!CGRectEqualToRect(_lines.frame, lines)) {
    _lines.frame = lines;
    [_linesLayout invalidateLayout];
  }
  _lines.contentInset = UIEdgeInsetsMake(0, 0, lines.size.height - room.height, 0);  // what is below the screen
  if (!CGSizeEqualToSize(_page.bounds.size, room)) {
    // Not the frame: the page may be on its way in, moved to the side.
    _page.bounds = CGRectMake(0, 0, room.width, room.height);
    _page.center = CGPointMake(room.width / 2, room.height / 2);
    _grid.frame = CGRectMake(0, kPageHead, room.width, std::max<CGFloat>(0, room.height - kPageHead));
  }
  const CGFloat back = _back.hidden ? 0 : style::ButtonWidth(@"Back", true);
  _back.frame = CGRectMake(_left, 8, back, 38);
  _pageTitle.frame = CGRectMake(_left + back + 14, 8, std::max<CGFloat>(0, room.width - _left - _right - back - 14), 38);
  _nothing.frame = CGRectMake(_left, kPageHead + 14, room.width - _left - _right, 44);
}

- (void)placeWithSide:(CGFloat)side left:(CGFloat)left right:(CGFloat)right bottom:(CGFloat)bottom columns:(NSInteger)columns {
  const CGFloat room = self.bounds.size.width - left - right;
  // Lying there is room for as many as fit at the size of the rows.
  const NSInteger across = columns > 0 ? columns : std::max<NSInteger>(1, NSInteger((room + kApart) / (side + kApart)));
  const CGFloat cover = std::floor((room - CGFloat(across - 1) * kApart) / CGFloat(across));
  if (cover <= 0 || (side == _side && left == _left && right == _right && bottom == _bottom && across == _across &&
                     _gridLayout.itemSize.width == cover)) {
    return;
  }
  const bool other = side != _side || left != _left || right != _right;
  _side = side;
  _left = left;
  _right = right;
  _bottom = bottom;
  _across = across;
  _gridLayout.itemSize = CGSizeMake(cover, cover);
  _gridLayout.sectionInset = UIEdgeInsetsMake(4, left, bottom, right);
  _linesLayout.sectionInset = UIEdgeInsetsMake(kFirst, 0, bottom, 0);
  [_linesLayout invalidateLayout];
  [_gridLayout invalidateLayout];
  [self setNeedsLayout];
  if (other) {
    [_lines reloadData];
    [self layoutIfNeeded];
    [_lines layoutIfNeeded];
    [self revealRow:[self row] top:YES animated:NO];
    if (self.pageOpen) {
      [self revealShownAnimated:NO];
    }
  }
}

- (CGFloat)heightOf:(const GameRow&)row {
  return kHead + Inner(row, _side) + kBetween;
}

- (CGFloat)topOf:(NSInteger)row {  // how far the rows are scrolled with this one the first
  CGFloat y = 0;
  for (NSInteger i = 0; i < row && i < NSInteger(_rows.size()); ++i) {
    y += [self heightOf:_rows[size_t(i)]];
  }
  return y;
}

- (CGFloat)most {
  return std::max<CGFloat>(0, [self topOf:NSInteger(_rows.size())] + kFirst + _bottom - self.bounds.size.height);
}

// `top`: to the first line of the view, as a controller moves. Else only as far as it takes to see it.
- (void)revealRow:(NSInteger)row top:(BOOL)top animated:(BOOL)animated {
  if (row < 0 || row >= NSInteger(_rows.size())) {
    return;
  }
  const CGFloat y = [self topOf:row], now = _lines.contentOffset.y;
  const CGFloat lowest = y + kFirst + [self heightOf:_rows[size_t(row)]] - self.bounds.size.height;
  const CGFloat to = std::clamp(top ? y : std::clamp(now, std::min(lowest, y), y), 0.0, [self most]);
  if (std::abs(to - now) > 0.5) {
    [_lines setContentOffset:CGPointMake(0, to) animated:animated];
  }
}

#pragma mark What is selected

- (NSInteger)rowNamed:(const std::string&)name {
  const auto at = std::ranges::find(_rows, name, &GameRow::id);
  return at == _rows.end() ? -1 : at - _rows.begin();
}

- (NSInteger)row {
  return [self rowNamed:_current];
}

- (NSInteger)itemOf:(NSInteger)row {
  const GameRow& one = _rows[size_t(row)];
  const auto kept = _chosen.find(one.id);
  if (kept == _chosen.end() || one.games.empty()) {
    return 0;
  }
  const NSInteger at = IndexOf(one, kept->second.first);
  return at >= 0 ? at : std::clamp<NSInteger>(kept->second.second, 0, NSInteger(one.games.size()) - 1);
}

- (NSInteger)shownItem {
  const NSInteger at = IndexOf(_shown, _shownGame.first);
  return at >= 0 ? at : std::clamp<NSInteger>(_shownGame.second, 0, std::max<NSInteger>(0, NSInteger(_shown.games.size()) - 1));
}

- (const Game*)selected {
  if (self.pageOpen) {
    return _shown.games.empty() ? nullptr : _shown.games[size_t([self shownItem])];
  }
  const NSInteger row = [self row];
  return row < 0 || _rows[size_t(row)].games.empty() ? nullptr : _rows[size_t(row)].games[size_t([self itemOf:row])];
}

- (BOOL)pageOpen {
  return !_shown.id.empty();
}
- (std::string)page {
  return _shown.id;
}
- (BOOL)fills {
  return _full || self.pageOpen;
}

- (void)showFocus {
  const NSInteger row = [self row];
  for (LineCell* cell in _lines.visibleCells) {
    const NSInteger at = [_lines indexPathForCell:cell].item;
    cell.line.focus = at == row && row >= 0 ? [self itemOf:row] : -1;
  }
  const NSInteger item = [self shownItem];
  for (CoverCell* cell in _grid.visibleCells) {
    [cell setFocus:[_grid indexPathForCell:cell].item == item ? 1 : 0];
  }
}

- (void)chooseItem:(NSInteger)item ofRow:(NSInteger)row animated:(BOOL)animated {
  const GameRow& one = _rows[size_t(row)];
  _current = one.id;
  _chosen[one.id] = {one.games[size_t(item)]->id, item};
  [UIView animateWithDuration:animated ? 0.2 : 0 delay:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{ [self showFocus]; } completion:nil];
  [self.owner rowsSelected:animated];
}

- (void)chooseShown:(NSInteger)item animated:(BOOL)animated {
  _shownGame = {_shown.games[size_t(item)]->id, item};
  [UIView animateWithDuration:animated ? 0.2 : 0 delay:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{ [self showFocus]; } completion:nil];
  [self.owner rowsSelected:animated];
}

- (LineCell*)cellOf:(NSInteger)row {
  return (LineCell*)[_lines cellForItemAtIndexPath:[NSIndexPath indexPathForItem:row inSection:0]];
}

- (void)selectGame:(const Game*)game animated:(BOOL)animated {
  if (!game) {
    return;
  }
  if (self.pageOpen) {
    if (const NSInteger at = IndexOf(_shown, game->id); at >= 0) {
      [self chooseShown:at animated:animated];
      [self revealShownAnimated:animated];
      return;
    }
    [self closePage];
  }
  NSInteger row = [self row];
  if (row < 0 || IndexOf(_rows[size_t(row)], game->id) < 0) {
    const auto at = std::ranges::find_if(_rows, [&](const GameRow& one) { return IndexOf(one, game->id) >= 0; });
    if (at == _rows.end()) {
      return;
    }
    row = at - _rows.begin();
  }
  const NSInteger item = IndexOf(_rows[size_t(row)], game->id);
  [self chooseItem:item ofRow:row animated:animated];
  [self revealRow:row top:NO animated:animated];
  [self revealItem:item ofRow:row animated:animated];
}

// Also of a row that is not on the screen: it comes up scrolled to its game.
- (void)revealItem:(NSInteger)item ofRow:(NSInteger)row animated:(BOOL)animated {
  [_lines layoutIfNeeded];
  if (LineCell* cell = [self cellOf:row]) {
    [cell.line reveal:item animated:animated];
    return;
  }
  const GameRow& one = _rows[size_t(row)];
  const CGFloat step = (one.Continues() ? std::round(_side * 16 / 9) : _side) + kApart, first = CGFloat(item) * step;
  const CGFloat last = first + step - kApart + _left + _right + 28 - _lines.bounds.size.width;
  _places[one.id] = std::max<CGFloat>(0, std::clamp(_places[one.id], std::min(last, first), first));
}

- (void)toTop {
  _places.clear();
  _chosen.clear();
  _shownGame = {};
  _current.clear();
  [_lines setContentOffset:CGPointZero animated:NO];
  [_grid setContentOffset:CGPointZero animated:NO];
}

#pragma mark Rows

- (void)showRows:(std::vector<GameRow>)rows {
  const NSInteger was = [self row];
  // Where the selected row stands on the screen, so that a row that comes or goes above it does not move it.
  const CGFloat stood = was >= 0 ? [self topOf:was] - _lines.contentOffset.y : 0;
  const NSInteger item = was >= 0 ? [self itemOf:was] : 0;
  const bool same = std::ranges::equal(rows, _rows, [](const GameRow& a, const GameRow& b) {
    return a.id == b.id && a.games.empty() == b.games.empty();
  });
  _rows = std::move(rows);
  if ([self row] < 0) {
    const auto first = std::ranges::find_if(_rows, Reachable);
    _current = first == _rows.end() ? "" : first->id;
  }
  const NSInteger row = [self row];
  [self layoutIfNeeded];
  if (same) {
    for (LineCell* cell in _lines.visibleCells) {
      [self fill:cell at:[_lines indexPathForCell:cell].item];
    }
  } else {
    [_lines reloadData];
    [_lines layoutIfNeeded];
    if (!_lines.dragging && !_lines.decelerating) {
      const bool visible = was >= 0 && stood > -_side && stood < self.bounds.size.height;
      const CGFloat y = visible && row >= 0 ? [self topOf:row] - stood : _lines.contentOffset.y;
      [_lines setContentOffset:CGPointMake(0, std::clamp(y, 0.0, [self most])) animated:NO];
    }
  }
  if (row >= 0 && row == [self row] && Reachable(_rows[size_t(row)]) && [self itemOf:row] != item) {
    [self revealItem:[self itemOf:row] ofRow:row animated:NO];  // played: it is the first one now
  }
  if (self.pageOpen) {
    const NSInteger at = [self rowNamed:_shown.id];
    const NSInteger before = [self shownItem];
    if (at >= 0) {
      _shown = _rows[size_t(at)];
    } else {
      _shown.games.clear();  // nothing passes the filter
    }
    [self showPage];
    if (!_shown.games.empty() && [self shownItem] != before) {
      [self revealShownAnimated:NO];
    }
  }
  [self showFocus];
}

- (void)refreshCards {
  if (const NSInteger row = [self rowNamed:xenith::kContinueRow]; row >= 0) {
    if (LineCell* cell = [self cellOf:row]) {
      [self fill:cell at:row];
    }
  }
}

- (void)fill:(LineCell*)cell at:(NSInteger)at {
  if (at < 0 || at >= NSInteger(_rows.size())) {
    return;
  }
  const GameRow& row = _rows[size_t(at)];
  const std::string name = row.id;
  __weak RowsView* weakSelf = self;
  GameLine* line = cell.line;
  line.owner = self.owner;
  line.tapped = ^(NSInteger item) { [weakSelf tapped:item in:name]; };
  line.titleTapped = ^{ [weakSelf openPage:name]; };
  line.scrolled = ^(CGFloat x) {
    if (RowsView* rows = weakSelf) {
      rows->_places[name] = x;
    }
  };
  const auto place = _places.find(name);
  line.focus = name == _current && Reachable(row) ? [self itemOf:at] : -1;
  [line showRow:row side:_side left:_left right:_right place:place == _places.end() ? 0 : place->second];
}

- (void)tapped:(NSInteger)item in:(const std::string&)name {
  const NSInteger row = [self rowNamed:name];
  if (row < 0 || item >= NSInteger(_rows[size_t(row)].games.size())) {
    return;
  }
  const Game* game = _rows[size_t(row)].games[size_t(item)];
  const Game* before = self.selected;
  const bool same = _current == name && before == game;
  [self chooseItem:item ofRow:row animated:YES];
  if (_rows[size_t(row)].Continues()) {
    [self.owner rowsPlay:*game];
  } else if (same || _full) {  // no title or Play button to show: the game's page at once
    [self.owner rowsDetails:*game];
  } else {
    [self revealRow:row top:NO animated:YES];
  }
}

- (void)setFull:(BOOL)full {
  if (_full != full) {
    _full = full;
    [self.owner rowsFill];
  }
}

#pragma mark A row's page

- (void)showPage {
  _pageTitle.attributedText = Named(_shown.name ?: @"", _shown.games.size(), 20, true);
  _pageTitle.accessibilityLabel = Spoken(_shown.name ?: @"", _shown.games.size());
  _nothing.hidden = !_shown.games.empty();
  [_grid reloadData];
}

- (BOOL)openPage:(const std::string&)name {
  const NSInteger row = [self rowNamed:name];
  if (row < 0 || _rows[size_t(row)].Continues() || !Reachable(_rows[size_t(row)])) {
    return NO;
  }
  const bool open = self.pageOpen;
  const NSInteger item = _current == _rows[size_t(row)].id ? [self itemOf:row] : 0;
  _shown = _rows[size_t(row)];
  _current = _shown.id;
  _shownGame = {_shown.games[size_t(item)]->id, item};
  [self showPage];
  _page.hidden = NO;
  _lines.accessibilityElementsHidden = YES;
  if (!open) {
    _page.alpha = 0;
    _page.transform = UIAccessibilityIsReduceMotionEnabled() ? CGAffineTransformIdentity : CGAffineTransformMakeTranslation(36, 0);
    [self.owner rowsFill];
  }
  [self layoutIfNeeded];
  [_grid layoutIfNeeded];
  [_grid setContentOffset:CGPointZero animated:NO];
  [self revealShownAnimated:NO];
  [self showFocus];
  [self.owner rowsSelected:NO];
  [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
    self->_page.alpha = 1;
    self->_page.transform = CGAffineTransformIdentity;
    self->_lines.alpha = 0;
  } completion:nil];
  UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, _pageTitle);
  return YES;
}

- (void)closePage {
  if (!self.pageOpen) {
    return;
  }
  _shown = {};
  _lines.accessibilityElementsHidden = NO;
  [self.owner rowsFill];
  [self revealRow:[self row] top:NO animated:NO];
  [self showFocus];
  [self.owner rowsSelected:NO];
  [UIView animateWithDuration:0.22 animations:^{
    self->_page.alpha = 0;
    self->_lines.alpha = 1;
  } completion:^(BOOL) {
    if (!self.pageOpen) {
      self->_page.hidden = YES;
      [self->_grid reloadData];
    }
  }];
}

- (void)revealShownAnimated:(BOOL)animated {
  if (_shown.games.empty() || _across < 1) {
    return;
  }
  const NSInteger item = [self shownItem];
  const CGFloat step = _gridLayout.itemSize.height + kApart, y = CGFloat(item / _across) * step;
  const CGFloat lowest = y + 4 + _gridLayout.itemSize.height + _bottom - _grid.bounds.size.height;
  const CGFloat rows = CGFloat((NSInteger(_shown.games.size()) + _across - 1) / _across);
  const CGFloat end = std::max<CGFloat>(0, 4 + rows * step - kApart + _bottom - _grid.bounds.size.height);
  const CGFloat to = std::clamp(std::clamp(_grid.contentOffset.y, std::min(lowest, y), y), 0.0, end);
  if (std::abs(to - _grid.contentOffset.y) > 0.5) {
    [_grid setContentOffset:CGPointMake(0, to) animated:animated];
  }
}

#pragma mark Lists

- (NSInteger)collectionView:(UICollectionView*)view numberOfItemsInSection:(NSInteger)section {
  return view == _lines ? NSInteger(_rows.size()) : NSInteger(_shown.games.size());
}

- (CGSize)collectionView:(UICollectionView*)view layout:(UICollectionViewLayout*)layout sizeForItemAtIndexPath:(NSIndexPath*)path {
  return view == _grid ? _gridLayout.itemSize
                       : CGSizeMake(std::max<CGFloat>(1, self.bounds.size.width), [self heightOf:_rows[size_t(path.item)]]);
}

- (UICollectionViewCell*)collectionView:(UICollectionView*)view cellForItemAtIndexPath:(NSIndexPath*)path {
  if (view == _lines) {
    LineCell* cell = [view dequeueReusableCellWithReuseIdentifier:@"line" forIndexPath:path];
    [self fill:cell at:path.item];
    return cell;
  }
  CoverCell* cell = [view dequeueReusableCellWithReuseIdentifier:@"cover" forIndexPath:path];
  cell.soon = YES;
  cell.grid = YES;
  [cell showGame:*_shown.games[size_t(path.item)]];
  [cell setFocus:path.item == [self shownItem] ? 1 : 0];
  return cell;
}

- (BOOL)collectionView:(UICollectionView*)view shouldSelectItemAtIndexPath:(NSIndexPath*)path {
  return view == _grid;
}

- (void)collectionView:(UICollectionView*)view didSelectItemAtIndexPath:(NSIndexPath*)path {
  if (view == _grid && size_t(path.item) < _shown.games.size()) {
    [self chooseShown:path.item animated:YES];
    [self.owner rowsDetails:*_shown.games[size_t(path.item)]];
  }
}

- (UIContextMenuConfiguration*)collectionView:(UICollectionView*)view
    contextMenuConfigurationForItemAtIndexPath:(NSIndexPath*)path
                                         point:(CGPoint)point {
  return view == _grid && size_t(path.item) < _shown.games.size() ? [self.owner rowsMenuOf:*_shown.games[size_t(path.item)] continuing:NO] : nil;
}

- (void)scrollViewWillBeginDragging:(UIScrollView*)scroll {
  _dragStart = scroll.contentOffset.y;
}

- (void)scrollViewWillEndDragging:(UIScrollView*)scroll withVelocity:(CGPoint)velocity targetContentOffset:(inout CGPoint*)target {
  if (scroll != _lines) {
    return;
  }
  // From the top, a swipe up makes the rows fill the screen and a pull down gives the art back, as in the grid of Tabs.
  if (_dragStart <= 1 && ((!_full && velocity.y > 0.3) || (_full && velocity.y < -0.3))) {
    target->y = 0;
    [self setFull:!_full];
    return;
  }
  // Else a row's title ends up at the upper edge.
  CGFloat best = 0, y = 0;
  for (const GameRow& row : _rows) {
    y += [self heightOf:row];
    best = std::abs(y - target->y) < std::abs(best - target->y) ? y : best;
  }
  target->y = std::min(best, [self most]);
}

#pragma mark Controller

- (void)showHints {
  UIButtonConfiguration* look = _back.configuration;
  look.image = [UIImage systemImageNamed:[ControllerInput symbolFor:PadB] ?: @"chevron.left"];
  look.contentInsets = NSDirectionalEdgeInsetsMake(6, 14, 6, 16);
  look.background.visualEffect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
  _back.configuration = look;
  for (LineCell* cell in _lines.visibleCells) {
    [cell.line showTitle];
  }
}

- (void)press:(PadButton)button {
  if (self.pageOpen) {
    [self pressOnPage:button];
    return;
  }
  const NSInteger row = [self row];
  if (row < 0) {
    return;
  }
  const NSInteger item = [self itemOf:row], count = NSInteger(_rows[size_t(row)].games.size());
  switch (button) {
    case PadLeft:
    case PadRight: {
      const NSInteger next = std::clamp<NSInteger>(item + (button == PadRight ? 1 : -1), 0, count - 1);
      [self setFull:NO];  // its title is above the rows
      if (next != item) {
        [[UISelectionFeedbackGenerator new] selectionChanged];
        [self chooseItem:next ofRow:row animated:YES];
      }
      [self revealRow:row top:YES animated:YES];
      [self revealItem:next ofRow:row animated:YES];
      break;
    }
    case PadUp:
    case PadDown: {
      const NSInteger by = button == PadDown ? 1 : -1;
      NSInteger next = row + by;
      while (next >= 0 && next < NSInteger(_rows.size()) && !Reachable(_rows[size_t(next)])) {
        next += by;
      }
      // The consoles without games are below the others: nothing to choose there, but they can be looked at.
      const CGFloat now = _lines.contentOffset.y, here = [self topOf:row], far = 2 * (kHead + kEmpty + kBetween);
      if (next >= NSInteger(_rows.size()) && now < [self most] - 1) {
        [_lines setContentOffset:CGPointMake(0, std::min(now + far, [self most])) animated:YES];
        break;
      }
      if (button == PadUp && now > here + 1) {
        [_lines setContentOffset:CGPointMake(0, std::max(now - far, std::min(here, [self most]))) animated:YES];
        break;
      }
      [self setFull:NO];
      if (next < 0 || next >= NSInteger(_rows.size())) {
        [self revealRow:row top:YES animated:YES];
        break;
      }
      [[UISelectionFeedbackGenerator new] selectionChanged];
      // The game chosen there before, or the first one in view of a row that was scrolled by hand.
      const std::string& name = _rows[size_t(next)].id;
      const CGFloat step = (_rows[size_t(next)].Continues() ? std::round(_side * 16 / 9) : _side) + kApart;
      const NSInteger there = _chosen.contains(name) ? [self itemOf:next]
          : std::clamp<NSInteger>(NSInteger(std::ceil((_places[name] - 6) / step)), 0, NSInteger(_rows[size_t(next)].games.size()) - 1);
      [self chooseItem:there ofRow:next animated:YES];
      [self revealRow:next top:YES animated:YES];
      [self revealItem:there ofRow:next animated:YES];
      break;
    }
    case PadA:
    case PadY:
      if (const Game* game = self.selected) {
        button == PadA ? [self.owner rowsPlay:*game] : [self.owner rowsDetails:*game];
      }
      break;
    case PadB:
      [self setFull:NO];
      break;
    case PadTabNext:
      [self openPage:_current];
      break;
    case PadTabPrevious: {  // back to the first row
      const auto first = std::ranges::find_if(_rows, Reachable);
      const NSInteger top = first - _rows.begin();
      [self setFull:NO];
      [self chooseItem:[self itemOf:top] ofRow:top animated:YES];
      [self revealRow:top top:YES animated:YES];
      break;
    }
    default:
      break;
  }
}

- (void)pressOnPage:(PadButton)button {
  const NSInteger count = NSInteger(_shown.games.size()), at = [self shownItem];
  switch (button) {
    case PadB:
      [self closePage];
      break;
    case PadTabNext:
    case PadTabPrevious: {  // the next console's page
      const NSInteger all = NSInteger(_rows.size()), by = button == PadTabNext ? 1 : -1;
      const NSInteger from = std::max<NSInteger>(0, [self rowNamed:_shown.id]);
      for (NSInteger i = 1; i < all; ++i) {
        const std::string name = _rows[size_t(((from + by * i) % all + all) % all)].id;
        if ([self openPage:name]) {
          [[UISelectionFeedbackGenerator new] selectionChanged];
          break;
        }
      }
      break;
    }
    case PadA:
    case PadY:
      if (count) {
        button == PadA ? [self.owner rowsPlay:*_shown.games[size_t(at)]] : [self.owner rowsDetails:*_shown.games[size_t(at)]];
      }
      break;
    case PadLeft:
    case PadRight:
    case PadUp:
    case PadDown: {
      const NSInteger by = button == PadRight ? 1 : button == PadLeft ? -1 : button == PadDown ? _across : -_across;
      // As in the grid of Tabs: up from the first line stays, down reaches the last game of a shorter line.
      const NSInteger next = at + by < 0 ? (by == -1 ? 0 : at)
          : at + by < count ? at + by : at / _across < (count - 1) / _across ? count - 1 : at;
      if (count && next != at) {
        [[UISelectionFeedbackGenerator new] selectionChanged];
        [self chooseShown:next animated:YES];
        [self revealShownAnimated:YES];
      }
      break;
    }
    default:
      break;
  }
}

- (NSString*)check {
  NSInteger faults[3] = {};
  for (LineCell* cell in _lines.visibleCells) {
    [cell.line check:faults];
  }
  for (CoverCell* cell in self.pageOpen ? _grid.visibleCells : @[]) {
    ++faults[cell.fault];
  }
  return [NSString stringWithFormat:@"%zu rows, covers in view: %zd right, %zd not there yet, %zd wrong", _rows.size(), faults[0], faults[1], faults[2]];
}
@end
