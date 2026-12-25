#import "catalog.h"

#include <algorithm>

namespace xenith {

namespace {
std::string Text(id value) { return [value isKindOfClass:NSString.class] ? [value UTF8String] : ""; }
}  // namespace

std::vector<Game> LoadCatalog(NSString* path) {
  std::vector<Game> games;
  NSData* data = [NSData dataWithContentsOfFile:path];
  NSArray* entries = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
  for (NSDictionary* entry in entries) {
    Game game{.id = Text(entry[@"id"]), .app = Text(entry[@"app"]), .launch = Text(entry[@"launch"]), .console = entry[@"app"] ? Text(entry[@"console"]) : "xbox360", .title = Text(entry[@"title"]), .genre = Text(entry[@"genre"]),
              .year = [entry[@"year"] intValue],
              .art_focus = entry[@"artFocus"] ? [entry[@"artFocus"] doubleValue] : 0.5, .second_renderer = Text(entry[@"secondRenderer"]),
              .original_by_default = [entry[@"originalByDefault"] boolValue] == YES, .image = Text(entry[@"image"]),
              .title_id = Text(entry[@"titleId"]), .version = Text(entry[@"version"]),
              .play_disc = [entry[@"playDisc"] intValue]};
    game.players = std::max(1, [entry[@"players"] intValue]);
    game.native = [entry[@"native"] boolValue] == YES;
    for (NSDictionary* disc in entry[@"discs"]) {
      game.discs.push_back({[disc[@"number"] intValue], Text(disc[@"mediaId"]), Text(disc[@"sha256"]), Text(disc[@"version"]), Text(disc[@"titleId"])});
    }
    for (NSDictionary* package in entry[@"packages"]) {
      game.packages.push_back({[package[@"disc"] intValue], Text(package[@"path"]),
                               Text(package[@"saveAs"]), Text(package[@"installed"]),
                               [package[@"size"] unsignedLongLongValue],
                               [package[@"whole"] boolValue] == YES, [package[@"optional"] boolValue] == YES});
    }
    games.push_back(std::move(game));
  }
  return games;
}

}  // namespace xenith
