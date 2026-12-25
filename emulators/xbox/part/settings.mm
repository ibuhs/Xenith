// The player's choices, kept in the part's own settings.
#import "xbox.h"

namespace xbox {

NSUserDefaults* Kept() {
  static NSUserDefaults* const kept = [[NSUserDefaults alloc] initWithSuiteName:@"org.xenith.emulator.xbox"];
  return kept;
}

static NSInteger PhoneLanguage() {
  NSString* code = [NSLocale componentsFromLocaleIdentifier:NSLocale.preferredLanguages.firstObject ?: @"en"][NSLocaleLanguageCode];
  NSDictionary* known = @{@"ja" : @2, @"de" : @3, @"fr" : @4, @"es" : @5, @"it" : @6, @"ko" : @7, @"zh" : @8, @"pt" : @9};
  return [known[code ?: @"en"] ?: @1 integerValue];
}

NSInteger Choice(NSString* key) {
  if (id chosen = [Kept() objectForKey:key]) {
    return [chosen integerValue];
  }
  if ([key isEqualToString:@"Language"]) {
    return PhoneLanguage();
  }
  static NSDictionary* const before = @{@"Scale" : @1, @"Wide" : @1, @"HD" : @1, @"Hz60" : @1, @"Haptics" : @1};
  return [before[key] integerValue];
}

void Choose(NSString* key, NSInteger value) { [Kept() setInteger:value forKey:key]; }

static XboxRow* Switch(NSString* title, NSString* detail, NSString* key, XboxMenu* (^menu)(void), void (^changed)(void)) {
  XboxRow* row = [XboxRow title:title symbol:nil value:nil action:^{
    Choose(key, !Choice(key));
    if (changed) {
      changed();
    }
    [menu() reload];
  }];
  row.on = @(Choice(key) != 0);
  row.detail = detail;
  return row;
}

static XboxRow* OneOf(NSString* title, NSString* detail, NSString* key, NSArray<NSString*>* names, NSInteger first, XboxMenu* (^menu)(void),
                      void (^changed)(void)) {
  const NSInteger now = std::clamp<NSInteger>(Choice(key) - first, 0, NSInteger(names.count) - 1);
  XboxRow* row = [XboxRow title:title symbol:nil value:names[NSUInteger(now)] action:^{
    Choose(key, first + (now + 1) % NSInteger(names.count));
    if (changed) {
      changed();
    }
    [menu() reload];
  }];
  row.detail = detail;
  return row;
}

NSArray<XboxRow*>* PictureRows(XboxMenu* (^menu)(void), void (^changed)(void)) {
  return @[
    OneOf(@"Picture", @"Fit shows all of it, Fill stretches it over the screen, Zoom cuts off what does not fit.", @"XenithPicture",
          @[ @"Fit", @"Fill", @"Zoom" ], 0, menu, changed),
    OneOf(@"Resolution", @"Sharper than the console's own, and more work for the phone.", @"Scale", @[ @"1×", @"2×", @"3×", @"4×" ], 1, menu, changed),
    Switch(@"Frames per Second", nil, @"FPS", menu, changed),
    Switch(@"Haptics", @"For the buttons on the screen.", @"Haptics", menu, changed),
  ];
}

NSArray<XboxRow*>* ConsoleRows(XboxMenu* (^menu)(void)) {
  return @[
    [XboxRow heading:@"The console, from a game's next start"],
    Switch(@"Widescreen", @"For games that can draw 16:9.", @"Wide", menu, nil),
    Switch(@"480p and 720p", @"For games that can draw more lines.", @"HD", menu, nil),
    Switch(@"60 Hz in European Games", nil, @"Hz60", menu, nil),
    Switch(@"Start Animation", @"The console's own film before a game.", @"StartFilm", menu, nil),
    OneOf(@"Language", nil, @"Language",
          @[ @"English", @"Japanese", @"German", @"French", @"Spanish", @"Italian", @"Korean", @"Chinese", @"Portuguese" ], 1, menu, nil),
  ];
}

}  // namespace xbox
