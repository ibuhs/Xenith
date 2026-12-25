#import "keyboard.h"

#import "retro.h"

#include <map>

namespace {

struct Stroke {
  unsigned key = 0;
  bool shift = false;
};

// Where a character is on an American keyboard, which is what the programs expect.
Stroke StrokeOf(unichar c) {
  static const std::map<unichar, unichar> shifted = {{'!', '1'}, {'@', '2'}, {'#', '3'}, {'$', '4'}, {'%', '5'}, {'^', '6'}, {'&', '7'}, {'*', '8'},
                                                     {'(', '9'}, {')', '0'}, {'_', '-'}, {'+', '='}, {'{', '['}, {'}', ']'}, {'|', '\\'}, {':', ';'},
                                                     {'"', '\''}, {'<', ','}, {'>', '.'}, {'?', '/'}, {'~', '`'}};
  if (c == '\n' || c == '\r') {
    return {RETROK_RETURN, false};
  }
  if (c == 0x2018 || c == 0x2019) {  // the keyboard's own idea of quotation marks
    c = '\'';
  } else if (c == 0x201C || c == 0x201D) {
    c = '"';
  } else if (c == 0x2013 || c == 0x2014) {
    c = '-';
  }
  if (c >= 'A' && c <= 'Z') {
    return {unsigned(c - 'A' + 'a'), true};
  }
  if (const auto found = shifted.find(c); found != shifted.end()) {
    return {found->second, true};
  }
  return {c >= 32 && c < 127 ? c : 0u, false};  // libretro's numbers are those of the characters
}

unsigned KeyOfUsage(UIKeyboardHIDUsage usage) {
  const long code = usage;
  if (code >= UIKeyboardHIDUsageKeyboardA && code <= UIKeyboardHIDUsageKeyboardZ) {
    return unsigned(RETROK_a + code - UIKeyboardHIDUsageKeyboardA);
  }
  if (code >= UIKeyboardHIDUsageKeyboard1 && code <= UIKeyboardHIDUsageKeyboard9) {
    return unsigned(RETROK_1 + code - UIKeyboardHIDUsageKeyboard1);
  }
  if (code >= UIKeyboardHIDUsageKeyboardF1 && code <= UIKeyboardHIDUsageKeyboardF12) {
    return unsigned(RETROK_F1 + code - UIKeyboardHIDUsageKeyboardF1);
  }
  if (code >= UIKeyboardHIDUsageKeypad1 && code <= UIKeyboardHIDUsageKeypad9) {
    return unsigned(RETROK_KP1 + code - UIKeyboardHIDUsageKeypad1);
  }
  static const std::map<long, unsigned> others = {
      {UIKeyboardHIDUsageKeyboard0, RETROK_0}, {UIKeyboardHIDUsageKeyboardReturnOrEnter, RETROK_RETURN}, {UIKeyboardHIDUsageKeyboardEscape, RETROK_ESCAPE},
      {UIKeyboardHIDUsageKeyboardDeleteOrBackspace, RETROK_BACKSPACE}, {UIKeyboardHIDUsageKeyboardTab, RETROK_TAB}, {UIKeyboardHIDUsageKeyboardSpacebar, RETROK_SPACE},
      {UIKeyboardHIDUsageKeyboardHyphen, RETROK_MINUS}, {UIKeyboardHIDUsageKeyboardEqualSign, RETROK_EQUALS}, {UIKeyboardHIDUsageKeyboardOpenBracket, RETROK_LEFTBRACKET},
      {UIKeyboardHIDUsageKeyboardCloseBracket, RETROK_RIGHTBRACKET}, {UIKeyboardHIDUsageKeyboardBackslash, RETROK_BACKSLASH}, {UIKeyboardHIDUsageKeyboardNonUSPound, RETROK_BACKSLASH},
      {UIKeyboardHIDUsageKeyboardNonUSBackslash, RETROK_OEM_102}, {UIKeyboardHIDUsageKeyboardSemicolon, RETROK_SEMICOLON}, {UIKeyboardHIDUsageKeyboardQuote, RETROK_QUOTE},
      {UIKeyboardHIDUsageKeyboardGraveAccentAndTilde, RETROK_BACKQUOTE}, {UIKeyboardHIDUsageKeyboardComma, RETROK_COMMA}, {UIKeyboardHIDUsageKeyboardPeriod, RETROK_PERIOD},
      {UIKeyboardHIDUsageKeyboardSlash, RETROK_SLASH}, {UIKeyboardHIDUsageKeyboardCapsLock, RETROK_CAPSLOCK}, {UIKeyboardHIDUsageKeyboardPrintScreen, RETROK_PRINT},
      {UIKeyboardHIDUsageKeyboardScrollLock, RETROK_SCROLLOCK}, {UIKeyboardHIDUsageKeyboardPause, RETROK_PAUSE}, {UIKeyboardHIDUsageKeyboardInsert, RETROK_INSERT},
      {UIKeyboardHIDUsageKeyboardHome, RETROK_HOME}, {UIKeyboardHIDUsageKeyboardPageUp, RETROK_PAGEUP}, {UIKeyboardHIDUsageKeyboardDeleteForward, RETROK_DELETE},
      {UIKeyboardHIDUsageKeyboardEnd, RETROK_END}, {UIKeyboardHIDUsageKeyboardPageDown, RETROK_PAGEDOWN}, {UIKeyboardHIDUsageKeyboardRightArrow, RETROK_RIGHT},
      {UIKeyboardHIDUsageKeyboardLeftArrow, RETROK_LEFT}, {UIKeyboardHIDUsageKeyboardDownArrow, RETROK_DOWN}, {UIKeyboardHIDUsageKeyboardUpArrow, RETROK_UP},
      {UIKeyboardHIDUsageKeypadNumLock, RETROK_NUMLOCK}, {UIKeyboardHIDUsageKeypadSlash, RETROK_KP_DIVIDE}, {UIKeyboardHIDUsageKeypadAsterisk, RETROK_KP_MULTIPLY},
      {UIKeyboardHIDUsageKeypadHyphen, RETROK_KP_MINUS}, {UIKeyboardHIDUsageKeypadPlus, RETROK_KP_PLUS}, {UIKeyboardHIDUsageKeypadEnter, RETROK_KP_ENTER},
      {UIKeyboardHIDUsageKeypad0, RETROK_KP0}, {UIKeyboardHIDUsageKeypadPeriod, RETROK_KP_PERIOD}, {UIKeyboardHIDUsageKeyboardLeftControl, RETROK_LCTRL},
      {UIKeyboardHIDUsageKeyboardLeftShift, RETROK_LSHIFT}, {UIKeyboardHIDUsageKeyboardLeftAlt, RETROK_LALT}, {UIKeyboardHIDUsageKeyboardRightControl, RETROK_RCTRL},
      {UIKeyboardHIDUsageKeyboardRightShift, RETROK_RSHIFT}, {UIKeyboardHIDUsageKeyboardRightAlt, RETROK_RALT},
  };
  const auto found = others.find(code);
  return found == others.end() ? 0 : found->second;
}

constexpr double kPress = 0.05;  // long enough for a program that looks at the keys once a frame

}  // namespace

@implementation RetroKeyboard {
  UIInputView* _row;
  BOOL _shown;
  double _free;  // when the last character that was typed is let go
  NSMutableDictionary<NSNumber*, UIButton*>* _held;  // Ctrl, Alt and Shift stay down until the next key
  NSMutableSet<NSNumber*>* _down;  // of the connected keyboard
}

- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  self.userInteractionEnabled = NO;
  _held = [NSMutableDictionary dictionary];
  _down = [NSMutableSet set];
  return self;
}

- (BOOL)canBecomeFirstResponder {
  return YES;
}
- (UIView*)inputView {  // without one of our own the system's keyboard comes up
  return _shown ? nil : [UIView new];
}
- (UIView*)inputAccessoryView {
  return _shown ? self.row : nil;
}
- (UITextAutocorrectionType)autocorrectionType {
  return UITextAutocorrectionTypeNo;
}
- (UITextAutocapitalizationType)autocapitalizationType {
  return UITextAutocapitalizationTypeNone;
}
- (UITextSpellCheckingType)spellCheckingType {
  return UITextSpellCheckingTypeNo;
}
- (UITextSmartQuotesType)smartQuotesType {
  return UITextSmartQuotesTypeNo;
}
- (UITextSmartDashesType)smartDashesType {
  return UITextSmartDashesTypeNo;
}
- (UIKeyboardAppearance)keyboardAppearance {
  return UIKeyboardAppearanceDark;
}
- (UIKeyboardType)keyboardType {
  return UIKeyboardTypeASCIICapable;
}

- (BOOL)shown {
  return _shown;
}

- (void)toggle {
  _shown = !_shown;
  [self becomeFirstResponder];
  [self reloadInputViews];
}

- (BOOL)resignFirstResponder {
  [self letGo];
  _shown = NO;
  return [super resignFirstResponder];
}

- (void)letGo {
  for (NSNumber* key in _down) {
    xr::KeyChanged(key.unsignedIntValue, false, 0, 0);
  }
  [_down removeAllObjects];
  [self freeHeld];
}

- (void)freeHeld {
  for (NSNumber* key in _held.allKeys) {
    xr::KeyChanged(key.unsignedIntValue, false, 0, 0);
    _held[key].selected = NO;
  }
  [_held removeAllObjects];
}

- (uint16_t)modifiers {
  return uint16_t((_held[@(RETROK_LSHIFT)] ? RETROKMOD_SHIFT : 0) | (_held[@(RETROK_LCTRL)] ? RETROKMOD_CTRL : 0) | (_held[@(RETROK_LALT)] ? RETROKMOD_ALT : 0));
}

// Down and up again, one key after the other.
- (void)press:(unsigned)key shift:(BOOL)shift text:(uint32_t)text {
  const double now = CACurrentMediaTime(), at = MAX(now, _free);
  _free = at + kPress * 2;
  const uint16_t modifiers = self.modifiers | (shift ? RETROKMOD_SHIFT : 0);
  const auto after = [](double seconds, void (^then)(void)) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), then); };
  after(at - now, ^{
    if (shift) {
      xr::KeyChanged(RETROK_LSHIFT, true, 0, modifiers);
    }
    xr::KeyChanged(key, true, text, modifiers);
  });
  after(at - now + kPress, ^{
    xr::KeyChanged(key, false, 0, modifiers);
    if (shift) {
      xr::KeyChanged(RETROK_LSHIFT, false, 0, 0);
    }
    [self freeHeld];
  });
}

- (BOOL)hasText {
  return YES;  // or the delete key does nothing
}
- (void)insertText:(NSString*)text {
  for (NSUInteger i = 0; i < text.length; ++i) {
    const Stroke stroke = StrokeOf([text characterAtIndex:i]);
    if (stroke.key) {
      [self press:stroke.key shift:stroke.shift text:[text characterAtIndex:i]];
    }
  }
}
- (void)deleteBackward {
  [self press:RETROK_BACKSPACE shift:NO text:0];
}

- (UIInputView*)row {
  if (_row) {
    return _row;
  }
  struct Extra {
    NSString* title;
    unsigned key;
  };
  std::vector<Extra> extras = {{@"Esc", RETROK_ESCAPE}, {@"Tab", RETROK_TAB}, {@"Ctrl", RETROK_LCTRL}, {@"Alt", RETROK_LALT}, {@"Shift", RETROK_LSHIFT},
                               {@"←", RETROK_LEFT}, {@"↑", RETROK_UP}, {@"↓", RETROK_DOWN}, {@"→", RETROK_RIGHT}};
  for (int i = 0; i < 12; ++i) {
    extras.push_back({[NSString stringWithFormat:@"F%d", i + 1], unsigned(RETROK_F1 + i)});
  }
  extras.insert(extras.end(), {{@"Ins", RETROK_INSERT}, {@"Del", RETROK_DELETE}, {@"Home", RETROK_HOME}, {@"End", RETROK_END}, {@"PgUp", RETROK_PAGEUP}, {@"PgDn", RETROK_PAGEDOWN}});
  UIStackView* keys = [UIStackView new];
  keys.spacing = 6;
  keys.translatesAutoresizingMaskIntoConstraints = NO;
  __weak RetroKeyboard* weakSelf = self;
  const auto button = [&](NSString* title, UIImage* image, void (^action)(UIButton*)) {
    UIButtonConfiguration* look = [UIButtonConfiguration grayButtonConfiguration];
    look.title = image ? nil : title;
    look.image = image;
    look.contentInsets = NSDirectionalEdgeInsetsMake(6, 12, 6, 12);
    look.baseForegroundColor = UIColor.whiteColor;
    UIButton* made = [UIButton buttonWithConfiguration:look primaryAction:[UIAction actionWithHandler:^(UIAction* from) { action(from.sender); }]];
    made.accessibilityLabel = title;
    [made setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [keys addArrangedSubview:made];
  };
  button(@"Hide Keyboard", [UIImage systemImageNamed:@"keyboard.chevron.compact.down"], ^(UIButton*) { [weakSelf toggle]; });
  for (const Extra& extra : extras) {
    const unsigned key = extra.key;
    button(extra.title, nil, ^(UIButton* sender) { [weakSelf extra:key from:sender]; });
  }
  UIScrollView* scroll = [UIScrollView new];
  scroll.showsHorizontalScrollIndicator = NO;
  scroll.translatesAutoresizingMaskIntoConstraints = NO;
  [scroll addSubview:keys];
  _row = [[UIInputView alloc] initWithFrame:CGRectMake(0, 0, 320, 46) inputViewStyle:UIInputViewStyleKeyboard];
  [_row addSubview:scroll];
  UILayoutGuide *inside = scroll.contentLayoutGuide, *safe = _row.safeAreaLayoutGuide;
  [NSLayoutConstraint activateConstraints:@[
    [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor], [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
    [scroll.topAnchor constraintEqualToAnchor:_row.topAnchor], [scroll.bottomAnchor constraintEqualToAnchor:_row.bottomAnchor],
    [keys.leadingAnchor constraintEqualToAnchor:inside.leadingAnchor constant:10], [keys.trailingAnchor constraintEqualToAnchor:inside.trailingAnchor constant:-10],
    [keys.topAnchor constraintEqualToAnchor:inside.topAnchor constant:5], [keys.bottomAnchor constraintEqualToAnchor:inside.bottomAnchor constant:-5],
    [keys.heightAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.heightAnchor constant:-10],
  ]];
  return _row;
}

- (void)extra:(unsigned)key from:(UIButton*)button {
  if (key != RETROK_LCTRL && key != RETROK_LALT && key != RETROK_LSHIFT) {
    [self press:key shift:NO text:key == RETROK_TAB ? '\t' : key == RETROK_ESCAPE ? 27 : 0];
    return;
  }
  const bool down = !_held[@(key)];
  _held[@(key)] = down ? button : nil;
  button.selected = down;
  xr::KeyChanged(key, down, 0, self.modifiers);
}

- (void)presses:(NSSet<UIPress*>*)presses down:(BOOL)down event:(UIPressesEvent*)event {
  NSMutableSet* others = [NSMutableSet set];
  for (UIPress* press in presses) {
    const unsigned key = press.key ? KeyOfUsage(press.key.keyCode) : 0;
    if (!key || xr::g_menu) {
      [others addObject:press];
      continue;
    }
    const UIKeyModifierFlags flags = press.key.modifierFlags;
    const uint16_t modifiers = uint16_t((flags & UIKeyModifierShift ? RETROKMOD_SHIFT : 0) | (flags & UIKeyModifierControl ? RETROKMOD_CTRL : 0) |
                                        (flags & UIKeyModifierAlternate ? RETROKMOD_ALT : 0) | (flags & UIKeyModifierAlphaShift ? RETROKMOD_CAPSLOCK : 0));
    NSString* text = press.key.characters;
    down ? [_down addObject:@(key)] : [_down removeObject:@(key)];
    xr::KeyChanged(key, down, down && text.length == 1 ? [text characterAtIndex:0] : 0, modifiers);
  }
  if (others.count) {
    down ? [super pressesBegan:others withEvent:event] : [super pressesEnded:others withEvent:event];
  }
}
- (void)pressesBegan:(NSSet<UIPress*>*)presses withEvent:(UIPressesEvent*)event {
  [self presses:presses down:YES event:event];
}
- (void)pressesEnded:(NSSet<UIPress*>*)presses withEvent:(UIPressesEvent*)event {
  [self presses:presses down:NO event:event];
}
- (void)pressesCancelled:(NSSet<UIPress*>*)presses withEvent:(UIPressesEvent*)event {
  [self presses:presses down:NO event:event];
}
@end
