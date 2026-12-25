// The upright screen: the picture above, the gamepad below it, with the player's skin (ios-app/pad_skins.mm).
// On an iPhone Duo the fold runs between them. Included inside each port's GameOverlay by tools/prepare.py, which is
// why it may use that class's variables.

// Where the gamepad begins: in the middle, or on a phone much taller than wide right below its picture.
- (CGFloat)xenithHalf {
  const CGFloat width = CGRectGetWidth(self.bounds), height = CGRectGetHeight(self.bounds);
  return height < width * 1.7 ? std::round(height / 2) : std::round(self.safeAreaInsets.top + width * 9 / 16 + 24);
}

// Called first by layoutSubviews. NO on a lying screen, which the port lays out itself.
- (BOOL)xenithLayoutUpright {
  const CGFloat width = CGRectGetWidth(self.bounds), height = CGRectGetHeight(self.bounds);
  const bool upright = height > width && [XenithApp() uprightGames];
  if (upright != xenith_upright || !_xenithPad) {
    xenith_upright = upright;
    // Moved controls are kept for each way of holding the phone.
    _savedPositions = [[NSUserDefaults.standardUserDefaults dictionaryForKey:kTouchLayoutPreference] mutableCopy]
        ?: [NSMutableDictionary new];
    _stats.numberOfLines = upright ? 1 : 5;
    _stats.font = [UIFont monospacedSystemFontOfSize:upright ? 11 : 12 weight:UIFontWeightMedium];
    _stats.adjustsFontSizeToFitWidth = upright;
    _stats.backgroundColor = [UIColor colorWithWhite:0.045 alpha:0.60];
  }
  if (!_xenithPad) {
    _xenithPad = [UIView new];
    _xenithPad.userInteractionEnabled = NO;
    _xenithPad.backgroundColor = [UIColor colorWithWhite:0.075 alpha:1];
    _xenithPad.clipsToBounds = YES;
    [self insertSubview:_xenithPad atIndex:0];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(setNeedsLayout) name:@"XenithPadSkinChanged" object:nil];
  }
  _xenithPad.hidden = !upright;
  _displayMode.hidden = upright || _editingLayout;  // the picture's place has its own shape
  const CGFloat half = [self xenithHalf];
  for (UIView* view in self.subviews) {  // the settings and similar panels
    if (view.autoresizingMask == (UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight)) {
      view.frame = upright ? CGRectMake(0, half, width, height - half) : self.bounds;
    }
  }
  if (!upright) {
    _xenithPicture = self.bounds;
    [self xenithPlacePicture];
    [XenithPadSkins() undress:_xenithPad];
    return NO;
  }

  const UIEdgeInsets safe = self.safeAreaInsets;
  const CGFloat line = 20;
  // The closed phone has its camera in an upper corner, the open one at the top.
  const bool corner = std::max(safe.left, safe.right) > 30;
  const NSInteger shape = [XenithApp() uprightPicture];
  _stats.backgroundColor = [UIColor colorWithWhite:0.045 alpha:shape == 0 ? 0 : 0.5];
  if (shape == 0) {
    // Fit: the figures are in a line below the picture. On the closed phone it stands as low as it
    // can and they are beside the camera.
    const CGFloat top = safe.top;
    const CGFloat pictureWidth = std::min(width, (half - top) * 16 / 9);
    const CGFloat pictureHeight = std::round(pictureWidth * 9 / 16);
    const CGFloat spare = half - top - pictureHeight;
    const CGFloat pictureTop = corner ? half - pictureHeight : std::round(top + std::max<CGFloat>(0, spare - line) / 2);
    _xenithPicture = CGRectMake(std::round((width - pictureWidth) / 2), pictureTop, pictureWidth, pictureHeight);
    _stats.frame = corner ? CGRectMake(safe.left + 12, std::max(top, pictureTop - line - 6), width - safe.left - safe.right - 24, line)
                          : CGRectMake(12, std::min(CGRectGetMaxY(_xenithPicture), half - line), width - 24, line);
    _shaderBanner.frame = CGRectMake(width / 2 - 100, pictureTop + 8, 200, 26);
  } else {
    // Fill: the whole picture over the whole half, a little taller than it should be. Zoom: in its
    // own shape, with its sides outside the screen.
    const CGFloat pictureWidth = shape == 1 ? width : std::max(width, std::round(half * 16 / 9));
    _xenithPicture = CGRectMake(std::round((width - pictureWidth) / 2), 0, pictureWidth, half);
    const CGFloat room = width - safe.left - safe.right, wide = std::min<CGFloat>(room - 24, 430);
    _stats.frame = CGRectMake(safe.left + (room - wide) / 2, std::max<CGFloat>(safe.top, 8), wide, line);
    _shaderBanner.frame = CGRectMake(width / 2 - 100, CGRectGetMaxY(_stats.frame) + 6, 200, 26);
  }
  [self xenithPlacePicture];
  _prebuildScreen.frame = self.bounds;
  const CGFloat middle = CGRectGetMidY(_xenithPicture);
  const CGFloat barWidth = std::min<CGFloat>(360, width - 80);
  _prebuildTitle.frame = CGRectMake(width / 2 - 200, middle - 52, 400, 28);
  _prebuildBar.frame = CGRectMake((width - barWidth) / 2, middle - 6, barWidth, 4);
  _prebuildDetail.frame = CGRectMake(width / 2 - 200, middle + 10, 400, 40);

  // The gamepad, arranged as on the real one.
  _controls.frame = self.bounds;
  _xenithPad.frame = CGRectMake(0, half, width, height - half);
  const CGFloat floor = height - std::max<CGFloat>(self.safeAreaInsets.bottom, 10);
  const CGFloat edge = std::clamp(width * 0.035, 12.0, 24.0);
#if XENITH_RACING
  const bool tall = false;
#else
  const bool tall = height >= width * 1.7;  // room for the groups below each other instead of side by side
#endif
  const CGFloat scale = std::clamp(std::min((width - 2 * edge) / (tall ? 328 : 434), (floor - half - 64) / (tall ? 340 : 236)), 0.8, 1.35);
  const CGFloat above = tall ? std::min<CGFloat>(scale, (width - 2 * edge) / 372) : scale;  // of the uppermost row
  const CGFloat key = 41 * scale, step = 45 * scale, stick = 106 * scale, shoulder = 56 * above, row = 42 * above;
  void (^place)(NSInteger, CGFloat, CGFloat, CGFloat, CGFloat) =
      ^(NSInteger action, CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
        UIButton* button = self->_buttons[@(action)];
        button.frame = CGRectMake(x - w / 2, y - h / 2, w, h);
        button.layer.cornerRadius = std::min(w, h) / 2;
      };
  const CGFloat rowY = half + 12 + row / 2;
  const CGFloat first = edge + shoulder / 2, second = first + shoulder + 8 * above;
  place(kLeftTrigger, first, rowY, shoulder, row);
  place(SDL_GAMEPAD_BUTTON_LEFT_SHOULDER, second, rowY, shoulder, row);
  place(SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER, width - second, rowY, shoulder, row);
  place(kRightTrigger, width - first, rowY, shoulder, row);
  const CGFloat menu = (tall ? 46 : 58) * std::min<CGFloat>(above, 1.15);
  place(SDL_GAMEPAD_BUTTON_BACK, width / 2 - menu / 2 - 4, rowY, menu, row);
  place(SDL_GAMEPAD_BUTTON_START, width / 2 + menu / 2 + 4, rowY, menu, row);

  const CGFloat cluster = step + key / 2;  // from the middle of a group of four to its outer edge
  const CGFloat upperMost = rowY + row / 2 + (tall ? 56 : 10) + cluster, lowerMost = floor - 6 - cluster - (tall ? key * 0.7 : 0);
  const CGFloat apart = std::min(lowerMost - upperMost, (tall ? 150 : 122) * scale);
  const CGFloat upper = (upperMost + lowerMost - apart) / 2, lower = upper + apart;
  const CGFloat outer = edge + std::max(stick / 2, cluster), inner = outer + (tall ? 24 : 78) * scale;
#if !XENITH_RACING
  _move.frame = CGRectMake(outer - stick / 2, upper - stick / 2, stick, stick);
  _aim.frame = CGRectMake(width - inner - stick / 2, lower - stick / 2, stick, stick);
#endif
  const auto four = ^(CGFloat x, CGFloat y, NSInteger up, NSInteger down, NSInteger left, NSInteger right) {
    place(up, x, y - step, key, key);
    place(down, x, y + step, key, key);
    place(left, x - step, y, key, key);
    place(right, x + step, y, key, key);
  };
  four(inner, lower, SDL_GAMEPAD_BUTTON_DPAD_UP, SDL_GAMEPAD_BUTTON_DPAD_DOWN, SDL_GAMEPAD_BUTTON_DPAD_LEFT,
       SDL_GAMEPAD_BUTTON_DPAD_RIGHT);
  four(width - outer, upper, SDL_GAMEPAD_BUTTON_NORTH, SDL_GAMEPAD_BUTTON_SOUTH, SDL_GAMEPAD_BUTTON_WEST,
       SDL_GAMEPAD_BUTTON_EAST);
  const CGFloat clicks = lower + (tall ? cluster + key * 0.2 : step);
  place(SDL_GAMEPAD_BUTTON_LEFT_STICK, edge + key / 2, clicks, key, key);
  place(SDL_GAMEPAD_BUTTON_RIGHT_STICK, width - edge - key / 2, clicks, key, key);
#if XENITH_RACING
  // As on the port's lying screen: the steering control for the left thumb with the d-pad over it, two
  // pedals for the right one with the four letters, which have their action written on them, over those.
  const CGFloat gap = 8 * scale, steering = 70 * scale, pedal = 88 * scale, gas = 94 * scale, brake = 76 * scale;
  const CGFloat ground = floor - 6, gasX = width - edge - gas / 2, brakeX = width - edge - gas - gap - brake / 2;
  _steering.frame = CGRectMake(edge, ground - steering, 172 * scale, steering);
  four(edge + 86 * scale, ground - steering - gap - cluster, SDL_GAMEPAD_BUTTON_DPAD_UP, SDL_GAMEPAD_BUTTON_DPAD_DOWN,
       SDL_GAMEPAD_BUTTON_DPAD_LEFT, SDL_GAMEPAD_BUTTON_DPAD_RIGHT);
  const CGFloat lettersY = ground - pedal - gap - key / 2;
  place(kRightTrigger, gasX, ground - pedal / 2, gas, pedal);
  place(kLeftTrigger, brakeX, ground - pedal / 2, brake, pedal);
  place(SDL_GAMEPAD_BUTTON_SOUTH, gasX, lettersY, gas, key);
  place(SDL_GAMEPAD_BUTTON_WEST, brakeX, lettersY, brake, key);
  place(SDL_GAMEPAD_BUTTON_EAST, gasX, lettersY - key - gap, gas, key);
  place(SDL_GAMEPAD_BUTTON_NORTH, brakeX, lettersY - key - gap, brake, key);
  for (NSNumber* action in @[ @(kRightTrigger), @(kLeftTrigger), @(SDL_GAMEPAD_BUTTON_SOUTH), @(SDL_GAMEPAD_BUTTON_WEST),
                              @(SDL_GAMEPAD_BUTTON_EAST), @(SDL_GAMEPAD_BUTTON_NORTH) ]) {
    _buttons[action].layer.cornerRadius = 14;
  }
  place(SDL_GAMEPAD_BUTTON_LEFT_SHOULDER, first, rowY, shoulder, row);
  place(SDL_GAMEPAD_BUTTON_RIGHT_STICK, second, rowY, shoulder, row);
  place(SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER, width - first, rowY, shoulder, row);
  place(SDL_GAMEPAD_BUTTON_START, width / 2, rowY, menu, row);
#endif

  // The app's own buttons between the left stick and the four letters.
  NSMutableArray<UIView*>* tools = [NSMutableArray array];
  CGFloat toolsWidth = -6;
  for (UIView* view in self.subviews) {
    const bool wanted = _editingLayout ? view == _layoutButton || view == _resetButton : view != _resetButton;
    if (wanted && [view isKindOfClass:UIButton.class]) {
      [tools addObject:view];
      toolsWidth += (view == _settingsButton ? 40 : 62) + 6;
    }
  }
  CGFloat x = (width - toolsWidth) / 2;
  CGFloat toolsY = tall ? rowY + row / 2 + 10 : upper - step - key / 2 + 4;
#if XENITH_RACING
  x = width - edge - toolsWidth;  // over the letters
  toolsY = (rowY + row / 2 + lettersY - key * 1.5 - gap) / 2 - 20;
#endif
  for (UIView* view in tools) {
    const CGFloat w = view == _settingsButton ? 40 : 62;
    view.frame = CGRectMake(x, toolsY, w, 40);
    x += w + 6;
  }

  const CGRect area = [self controlLayoutArea];
  for (UIView* control in _controls.subviews) {
    NSArray<NSNumber*>* position = _savedPositions[[self layoutKey:control]];
    if (position.count == 2 && std::isfinite(position[0].doubleValue) && std::isfinite(position[1].doubleValue)) {
      control.center = KeepControlInside(
          CGPointMake(CGRectGetMinX(area) + position[0].doubleValue * CGRectGetWidth(area),
                      CGRectGetMinY(area) + position[1].doubleValue * CGRectGetHeight(area)),
          control.bounds.size, area);
    }
  }
  [self xenithDress:tools];
  return YES;
}

// The case and the buttons' looks. While the controls are being moved they show themselves.
- (void)xenithDress:(NSArray<UIView*>*)tools {
  _xenithBare = _controls.hidden;
  if (_editingLayout) {
    [XenithPadSkins() undress:_xenithPad];
    return;
  }
  NSMutableArray<NSDictionary*>* all = [NSMutableArray array];
  const auto add = ^(NSString* kind, NSString* label, int color, UIView* view) {
    if (view && !view.hidden) {
      [all addObject:@{@"kind" : kind, @"label" : label ?: @"", @"color" : @(color), @"view" : view}];
    }
  };
  for (UIView* view in tools) {
    add(view == _settingsButton ? @"menu" : @"shoulder", ((UIButton*)view).currentTitle, 0, view);
  }
  if (!_controls.hidden) {
    const auto key = ^(NSInteger action, NSString* kind, NSString* label, int color) {
      add(kind, label, color, self->_buttons[@(action)]);
    };
#if XENITH_RACING
    // The steering control shows itself, and each key has its action written on it.
    add(@"other", nil, 0, _steering);
    int color = 0;
    for (NSNumber* action in @[ @(SDL_GAMEPAD_BUTTON_SOUTH), @(SDL_GAMEPAD_BUTTON_EAST), @(SDL_GAMEPAD_BUTTON_WEST),
                                @(SDL_GAMEPAD_BUTTON_NORTH) ]) {
      // "Y" over "Tech 1", in one line
      key(action.integerValue, @"plate", [_buttons[action].currentAttributedTitle.string stringByReplacingOccurrencesOfString:@"\n" withString:@" "]
          ?: _buttons[action].currentTitle, color++);
    }
    for (NSNumber* action in @[ @(kLeftTrigger), @(kRightTrigger), @(SDL_GAMEPAD_BUTTON_LEFT_SHOULDER), @(SDL_GAMEPAD_BUTTON_START),
                                @(SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER), @(SDL_GAMEPAD_BUTTON_RIGHT_STICK) ]) {
      key(action.integerValue, @"shoulder", _buttons[action].currentTitle, 0);
    }
#else
    key(SDL_GAMEPAD_BUTTON_SOUTH, @"round", @"A", 0);
    key(SDL_GAMEPAD_BUTTON_EAST, @"round", @"B", 1);
    key(SDL_GAMEPAD_BUTTON_WEST, @"round", @"X", 2);
    key(SDL_GAMEPAD_BUTTON_NORTH, @"round", @"Y", 3);
    key(SDL_GAMEPAD_BUTTON_LEFT_SHOULDER, @"shoulder", @"LB", 0);
    key(SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER, @"shoulder", @"RB", 0);
    key(kLeftTrigger, @"shoulder", @"LT", 0);
    key(kRightTrigger, @"shoulder", @"RT", 0);
    key(SDL_GAMEPAD_BUTTON_BACK, @"small", @"◀", 0);
    key(SDL_GAMEPAD_BUTTON_START, @"small", @"▶", 0);
    key(SDL_GAMEPAD_BUTTON_LEFT_STICK, @"small", @"L3", 0);
    key(SDL_GAMEPAD_BUTTON_RIGHT_STICK, @"small", @"R3", 0);
    for (UIView* stick in @[ _move, _aim ]) {
      [all addObject:@{@"kind" : @"stick", @"label" : @"", @"color" : @0, @"view" : stick, @"knob" : stick.subviews.firstObject}];
    }
#endif
    [all addObject:@{@"kind" : @"pad", @"label" : @"", @"color" : @0, @"views" : @[
           _buttons[@(SDL_GAMEPAD_BUTTON_DPAD_UP)], _buttons[@(SDL_GAMEPAD_BUTTON_DPAD_DOWN)],
           _buttons[@(SDL_GAMEPAD_BUTTON_DPAD_LEFT)], _buttons[@(SDL_GAMEPAD_BUTTON_DPAD_RIGHT)] ]}];
  }
  [XenithPadSkins() dress:_xenithPad console:@"xbox360" controls:all];
}

// Where moved controls may go on an upright screen.
- (CGRect)xenithControlArea {
  const CGFloat half = [self xenithHalf];
  return CGRectMake(8, half + 8, CGRectGetWidth(self.bounds) - 16,
                    CGRectGetHeight(self.bounds) - half - 16 - self.safeAreaInsets.bottom);
}

// Also called for every picture: the system may have laid out the window since. Changes only
// something when the place is new.
- (void)xenithPlacePicture {
  if (xenith_upright && _xenithBare != _controls.hidden) {  // a controller was connected, or the settings closed
    _xenithBare = _controls.hidden;
    [self setNeedsLayout];
  }
  if (CGRectIsEmpty(_xenithPicture)) {
    return;
  }
  if (const auto place = MetalFunction<void (*)(double, double, double, double, bool)>("RexMetalSetPictureFrame")) {
    // Xenith has moved the picture's view to a television: its place there, already in the picture's shape.
    const CGRect there = [XenithApp() televisionPicture];
    if (!CGRectIsNull(there)) {
      place(there.origin.x, there.origin.y, there.size.width, there.size.height, true);
      return;
    }
    place(_xenithPicture.origin.x, _xenithPicture.origin.y, _xenithPicture.size.width, _xenithPicture.size.height,
          xenith_upright);
  }
}

- (void)xenithShowStats {
  if (xenith_upright) {
    _stats.text = [_stats.text stringByReplacingOccurrencesOfString:@"\n" withString:@"   "];
  }
}
