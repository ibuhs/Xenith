#import "collections.h"

#import "dialogs.h"

namespace xenith {

namespace {
NSString* const kCollections = @"Collections";  // [{name, games: [id]}]

NSArray<NSDictionary*>* Stored() { return [NSUserDefaults.standardUserDefaults arrayForKey:kCollections] ?: @[]; }

NSUInteger Find(NSArray<NSDictionary*>* all, NSString* name) {
  return [all indexOfObjectPassingTest:^BOOL(NSDictionary* one, NSUInteger, BOOL*) { return [one[@"name"] isEqual:name]; }];
}
}  // namespace

NSArray<NSString*>* Collections() { return [Stored() valueForKey:@"name"]; }

std::set<std::string> GamesIn(NSString* name) {
  std::set<std::string> games;
  NSArray<NSDictionary*>* all = Stored();
  if (const NSUInteger at = Find(all, name); at != NSNotFound) {
    for (NSString* game in all[at][@"games"]) {
      games.insert(game.UTF8String);
    }
  }
  return games;
}

bool InCollection(NSString* name, const Game& game) {
  NSArray<NSDictionary*>* all = Stored();
  const NSUInteger at = Find(all, name);
  return at != NSNotFound && [all[at][@"games"] containsObject:Str(game.id)];
}

void SetInCollection(NSString* name, const Game& game, bool in) {
  NSMutableArray<NSDictionary*>* all = [Stored() mutableCopy];
  const NSUInteger at = Find(all, name);
  NSMutableArray* games = at == NSNotFound ? [NSMutableArray array] : [all[at][@"games"] mutableCopy];
  [games removeObject:Str(game.id)];
  if (in) {
    [games addObject:Str(game.id)];
  }
  NSDictionary* changed = @{@"name" : name, @"games" : games};
  if (at == NSNotFound) {
    [all addObject:changed];
  } else {
    all[at] = changed;
  }
  [NSUserDefaults.standardUserDefaults setObject:all forKey:kCollections];
}

void DeleteCollection(NSString* name) {
  NSMutableArray<NSDictionary*>* all = [Stored() mutableCopy];
  if (const NSUInteger at = Find(all, name); at != NSNotFound) {
    [all removeObjectAtIndex:at];
    [NSUserDefaults.standardUserDefaults setObject:all forKey:kCollections];
  }
}

bool RenameCollection(NSString* name, NSString* now) {
  NSMutableArray<NSDictionary*>* all = [Stored() mutableCopy];
  const NSUInteger at = Find(all, name), other = Find(all, now);
  if (at == NSNotFound || (other != NSNotFound && other != at)) {
    return false;
  }
  all[at] = @{@"name" : now, @"games" : all[at][@"games"]};
  [NSUserDefaults.standardUserDefaults setObject:all forKey:kCollections];
  return true;
}

void AskForCollectionName(UIViewController* from, NSString* title, NSString* message, NSString* name, NSString* action,
                          void (^done)(NSString* name)) {
  UIAlertController* ask = [UIAlertController alertControllerWithTitle:title message:message
                                                        preferredStyle:UIAlertControllerStyleAlert];
  ask.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  [ask addTextFieldWithConfigurationHandler:^(UITextField* field) {
    field.placeholder = @"Name";
    field.text = name;
    field.autocapitalizationType = UITextAutocapitalizationTypeWords;
  }];
  __weak UIAlertController* weakAsk = ask;
  [ask addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  [ask addAction:[UIAlertAction actionWithTitle:action style:UIAlertActionStyleDefault handler:^(UIAlertAction*) {
    NSString* typed = [weakAsk.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (typed.length) {
      done(typed);
    }
  }]];
  [TopPage(from) presentViewController:ask animated:YES completion:nil];
}

UIMenu* CollectionsMenu(UIViewController* from, const Game& game, void (^changed)(void)) {
  const Game* one = &game;
  __weak UIViewController* page = from;
  NSMutableArray<UIMenuElement*>* items = [NSMutableArray array];
  for (NSString* name in Collections()) {
    const bool in = InCollection(name, game);
    UIAction* item = [UIAction actionWithTitle:name image:nil identifier:nil handler:^(UIAction*) {
      SetInCollection(name, *one, !in);
      changed();
    }];
    item.state = in ? UIMenuElementStateOn : UIMenuElementStateOff;
    [items addObject:item];
  }
  [items addObject:[UIAction actionWithTitle:@"New Collection" image:[UIImage systemImageNamed:@"plus"] identifier:nil handler:^(UIAction*) {
    AskForCollectionName(page, @"New Collection", Str(one->title), nil, @"Add", ^(NSString* name) {
      SetInCollection(name, *one, true);
      changed();
    });
  }]];
  return [UIMenu menuWithTitle:@"Collections" image:[UIImage systemImageNamed:@"folder"] identifier:nil options:0 children:items];
}

}  // namespace xenith
