// RetroAchievements (retroachievements.org), through its own library, rcheevos. Off until the player signs in; then the
// site is asked about each game that is started, by the game file's hash.

#import <Security/Security.h>

#import "discs.h"
#import "menu.h"

#include "rcheevos/include/rc_client.h"
#include "rcheevos/src/rc_libretro.h"

using namespace xr;

namespace xr {
namespace {

rc_client_t* g_client;
rc_libretro_memory_regions_t g_memory;  // the game's thread
std::atomic<bool> g_known{false};       // the game's list is here
std::atomic<bool> g_hardcore{false};

// ---- The player's key, in the keychain ---

NSDictionary* Place() {
  return @{(id)kSecClass : (id)kSecClassGenericPassword, (id)kSecAttrService : @"org.xenith.retroachievements",
           (id)kSecAttrAccount : @"token"};
}
NSString* Token() {
  NSMutableDictionary* ask = [Place() mutableCopy];
  ask[(id)kSecReturnData] = @YES;
  CFTypeRef found = nullptr;
  if (SecItemCopyMatching((__bridge CFDictionaryRef)ask, &found) != errSecSuccess) {
    return nil;
  }
  return [[NSString alloc] initWithData:CFBridgingRelease(found) encoding:NSUTF8StringEncoding];
}
void KeepToken(NSString* token) {
  SecItemDelete((__bridge CFDictionaryRef)Place());
  if (token) {
    NSMutableDictionary* item = [Place() mutableCopy];
    item[(id)kSecValueData] = [token dataUsingEncoding:NSUTF8StringEncoding];
    item[(id)kSecAttrAccessible] = (id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    SecItemAdd((__bridge CFDictionaryRef)item, nullptr);
  }
}

// ---- What the library asks for ---

uint32_t ReadMemory(uint32_t address, uint8_t* buffer, uint32_t count, rc_client_t*) {
  return g_run ? rc_libretro_memory_read(&g_memory, address, buffer, count) : 0;
}

void CoreMemory(uint32_t id, rc_libretro_core_memory_info_t* info) {
  info->data = static_cast<uint8_t*>(g_run->core->retro_get_memory_data(id));
  info->size = g_run->core->retro_get_memory_size(id);
}

void Call(const rc_api_request_t* request, rc_client_server_callback_t then, void* data, rc_client_t* client) {
  NSMutableURLRequest* ask = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@(request->url)]];
  if (request->post_data) {
    ask.HTTPMethod = @"POST";
    ask.HTTPBody = [NSData dataWithBytes:request->post_data length:strlen(request->post_data)];
    [ask setValue:@(request->content_type ?: "application/x-www-form-urlencoded") forHTTPHeaderField:@"Content-Type"];
  }
  char clause[64] = "";
  rc_client_get_user_agent_clause(client, clause, sizeof(clause));
  NSString* version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"1.0";
  [ask setValue:[NSString stringWithFormat:@"Xenith/%@ (iOS) %s", version, clause] forHTTPHeaderField:@"User-Agent"];
  [[NSURLSession.sharedSession dataTaskWithRequest:ask completionHandler:^(NSData* body, NSURLResponse* response, NSError* error) {
    rc_api_server_response_t answer{};
    NSMutableData* text = [body mutableCopy] ?: [NSMutableData data];
    const size_t length = text.length;
    [text appendBytes:"" length:1];
    answer.body = static_cast<const char*>(text.bytes);
    answer.body_length = length;
    answer.http_status_code = error ? RC_API_SERVER_RESPONSE_RETRYABLE_CLIENT_ERROR
                                    : int([response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse*)response).statusCode : 0);
    then(&answer, data);
  }] resume];
}

void PictureAt(NSString* url, void (^then)(UIImage*)) {
  static NSCache<NSString*, UIImage*>* const kept = [NSCache new];
  if (UIImage* image = [kept objectForKey:url]) {
    then(image);
    return;
  }
  [[NSURLSession.sharedSession dataTaskWithURL:[NSURL URLWithString:url] completionHandler:^(NSData* data, NSURLResponse*, NSError*) {
    UIImage* image = data ? [UIImage imageWithData:data] : nil;
    if (image) {
      [kept setObject:image forKey:url];
    }
    dispatch_async(dispatch_get_main_queue(), ^{ then(image); });
  }] resume];
}

NSString* BadgeOf(const rc_client_achievement_t* each, int state) {
  char url[256] = "";
  return rc_client_achievement_get_image_url(each, state, url, sizeof(url)) == RC_OK ? @(url) : nil;
}

void Say(NSString* text, NSString* url) {
  dispatch_async(dispatch_get_main_queue(), ^{
    if (!url) {
      [g_screen say:text picture:nil];
      return;
    }
    PictureAt(url, ^(UIImage* image) { [g_screen say:text picture:image]; });
  });
}

// Tells Xenith what is earned in this game and what is not, for its achievements page.
void SendList() {
  dispatch_async(dispatch_get_main_queue(), ^{
    if (!g_known) {
      return;
    }
    rc_client_achievement_list_t* found = rc_client_create_achievement_list(g_client, RC_CLIENT_ACHIEVEMENT_CATEGORY_CORE,
                                                                            RC_CLIENT_ACHIEVEMENT_LIST_GROUPING_LOCK_STATE);
    NSMutableArray* list = [NSMutableArray array];
    for (uint32_t i = 0; found && i < found->num_buckets; ++i) {
      for (uint32_t j = 0; j < found->buckets[i].num_achievements; ++j) {
        const rc_client_achievement_t* one = found->buckets[i].achievements[j];
        [list addObject:@{
          @"id" : @(one->id), @"score" : @(one->points), @"name" : @(one->title ?: ""), @"done" : @(one->description ?: ""),
          @"todo" : @(one->description ?: ""), @"unlocked" : @(one->unlocked != RC_CLIENT_ACHIEVEMENT_UNLOCKED_NONE),
          @"time" : @(double(one->unlock_time)), @"image" : BadgeOf(one, RC_CLIENT_ACHIEVEMENT_STATE_UNLOCKED) ?: @"",
        }];
      }
    }
    if (found) {
      rc_client_destroy_achievement_list(found);
    }
    [NSNotificationCenter.defaultCenter postNotificationName:@"XenithAchievementList" object:nil userInfo:@{@"list" : list}];
  });
}

void Event(const rc_client_event_t* event, rc_client_t*) {
  switch (event->type) {
    case RC_CLIENT_EVENT_ACHIEVEMENT_TRIGGERED:
      Trace([NSString stringWithFormat:@"achievement %u", event->achievement->id]);
      Say([NSString stringWithFormat:@"%s · %u points\n%s", event->achievement->title, event->achievement->points, event->achievement->description],
          BadgeOf(event->achievement, RC_CLIENT_ACHIEVEMENT_STATE_UNLOCKED));
      SendList();
      break;
    case RC_CLIENT_EVENT_ACHIEVEMENT_CHALLENGE_INDICATOR_SHOW:
      Say([@"Challenge: " stringByAppendingString:@(event->achievement->title)], BadgeOf(event->achievement, RC_CLIENT_ACHIEVEMENT_STATE_UNLOCKED));
      break;
    case RC_CLIENT_EVENT_ACHIEVEMENT_PROGRESS_INDICATOR_SHOW:
    case RC_CLIENT_EVENT_ACHIEVEMENT_PROGRESS_INDICATOR_UPDATE:
      Say([NSString stringWithFormat:@"%s: %s", event->achievement->title, event->achievement->measured_progress],
          BadgeOf(event->achievement, RC_CLIENT_ACHIEVEMENT_STATE_ACTIVE));
      break;
    case RC_CLIENT_EVENT_LEADERBOARD_STARTED:
      Say([@"Leaderboard: " stringByAppendingString:@(event->leaderboard->title)], nil);
      break;
    case RC_CLIENT_EVENT_LEADERBOARD_SUBMITTED:
      Say([NSString stringWithFormat:@"%s: %s sent", event->leaderboard->title, event->leaderboard->tracker_value], nil);
      break;
    case RC_CLIENT_EVENT_GAME_COMPLETED:
      Say(@"All achievements of this game!", nil);
      break;
    case RC_CLIENT_EVENT_RESET:
      Later([] {
        g_run->core->retro_reset();
        rc_client_reset(g_client);
      });
      break;
    case RC_CLIENT_EVENT_SERVER_ERROR:
      Say([@"RetroAchievements: " stringByAppendingString:@(event->server_error->error_message ?: "error")], nil);
      break;
    case RC_CLIENT_EVENT_DISCONNECTED:
      Say(@"RetroAchievements cannot be reached. What you earn is sent later", nil);
      break;
    default:
      break;
  }
}

void GameKnown(int result, const char* error, rc_client_t* client, void*) {
  g_known = result == RC_OK;
  if (result != RC_OK) {
    Trace([@"achievements: " stringByAppendingString:@(error ?: "not known")]);
    if (result != RC_ABORTED) {
      Say(result == RC_NO_GAME_LOADED ? @"RetroAchievements does not know this game file" : [@"RetroAchievements: " stringByAppendingString:@(error ?: "error")], nil);
    }
    return;
  }
  SendList();
  rc_client_user_game_summary_t summary{};
  rc_client_get_user_game_summary(client, &summary);
  char url[256] = "";
  rc_client_game_get_image_url(rc_client_get_game_info(client), url, sizeof(url));
  Trace([NSString stringWithFormat:@"achievements: %u of %u", summary.num_unlocked_achievements, summary.num_core_achievements]);
  Say([NSString stringWithFormat:@"%u of %u achievements%@", summary.num_unlocked_achievements, summary.num_core_achievements,
                                 rc_client_get_hardcore_enabled(client) ? @" · Hardcore" : @""], url[0] ? @(url) : nil);
}

// Discs that rcheevos cannot read by itself: .chd.
bool Compressed(const char* path) { return strlen(path) > 4 && !strcasecmp(path + strlen(path) - 4, ".chd"); }
rc_hash_cdreader g_plain;
struct OpenTrack {
  Disc disc;
  void* plain = nullptr;
};
void* RC_CCONV OpenDisc(const char* path, uint32_t track, const rc_hash_iterator_t* iterator) {
  auto open = std::make_unique<OpenTrack>();
  if (Compressed(path)) {
    // Asked for by number, or: the first with data (the last and the largest, too, are that one on these consoles' discs).
    return open->disc.Open(@(path), track < 100 ? int(track) : 0) ? open.release() : nullptr;
  }
  open->plain = g_plain.open_track_iterator(path, track, iterator);
  return open->plain ? open.release() : nullptr;
}
size_t RC_CCONV ReadDisc(void* track, uint32_t sector, void* to, size_t bytes) {
  auto& open = *static_cast<OpenTrack*>(track);
  if (open.plain) {
    return g_plain.read_sector(open.plain, sector, to, bytes);
  }
  return sector < open.disc.first ? 0 : open.disc.Read(sector - open.disc.first, to, bytes);
}
void RC_CCONV CloseDisc(void* track) {
  auto* open = static_cast<OpenTrack*>(track);
  if (open->plain) {
    g_plain.close_track(open->plain);
  }
  delete open;
}
uint32_t RC_CCONV FirstSector(void* track) {
  auto& open = *static_cast<OpenTrack*>(track);
  return open.plain ? g_plain.first_track_sector(open.plain) : open.disc.first;
}

void LoadGameList() {  // any thread; the ROM stays with the running game
  Running& run = *g_run;
  g_known = false;
  rc_client_begin_identify_and_load_game(g_client, IsCDGame(run.path) ? RC_CONSOLE_PC_ENGINE_CD : run.machine->achievements, run.path.fileSystemRepresentation,
                                         static_cast<const uint8_t*>(run.rom.bytes), run.rom.length, GameKnown, nullptr);
}

void SignedIn(int result, const char* error, rc_client_t* client, void*) {
  NSString* problem = result == RC_OK ? nil : @(error ?: "could not sign in");
  const rc_client_user_t* user = rc_client_get_user_info(client);
  NSString *name = user ? @(user->username) : nil, *token = user ? @(user->token) : nil;
  dispatch_async(dispatch_get_main_queue(), ^{
    if (problem) {
      Trace([@"achievements: " stringByAppendingString:problem]);
      if (result == RC_INVALID_CREDENTIALS || result == RC_EXPIRED_TOKEN || result == RC_ACCESS_DENIED) {
        KeepToken(nil);
      }
      Tell([@"RetroAchievements: " stringByAppendingString:problem]);
      return;
    }
    [Kept() setObject:name forKey:@"Achievements user"];
    KeepToken(token);
    [RetroMenu.current reload];
    if (g_run) {
      LoadGameList();
    }
  });
}

void MakeClient() {
  if (g_client) {
    return;
  }
  g_client = rc_client_create(ReadMemory, Call);
  rc_client_set_event_handler(g_client, Event);
  rc_hash_get_default_cdreader(&g_plain);
  rc_hash_callbacks_t reading{};
  reading.cdreader = {nullptr, ReadDisc, CloseDisc, FirstSector, OpenDisc};
  rc_client_set_hash_callbacks(g_client, &reading);
#if TARGET_OS_SIMULATOR
  if (const char* host = getenv("XENITH_RA_HOST")) {  // a stand-in for the site, for tests
    rc_client_set_host(g_client, host);
  }
#endif
  g_hardcore = [Kept() boolForKey:@"Hardcore"];
  rc_client_set_hardcore_enabled(g_client, g_hardcore);
}

RetroPage* ListPage() {
  static NSMutableDictionary<NSString*, UIImage*>* const badges = [NSMutableDictionary dictionary];
  return [RetroPage title:@"This Game's Achievements" rows:^NSArray* {
    NSMutableArray* rows = [NSMutableArray array];
    if (!g_known) {
      return @[ [RetroMenuRow heading:@"RetroAchievements does not know this game file, or its list has not arrived yet."] ];
    }
    rc_client_achievement_list_t* list = rc_client_create_achievement_list(
        g_client, RC_CLIENT_ACHIEVEMENT_CATEGORY_CORE_AND_UNOFFICIAL, RC_CLIENT_ACHIEVEMENT_LIST_GROUPING_PROGRESS);
    for (uint32_t b = 0; b < list->num_buckets; ++b) {
      const auto& bucket = list->buckets[b];
      [rows addObject:[RetroMenuRow heading:[NSString stringWithFormat:@"%s (%u)", bucket.label, bucket.num_achievements]]];
      for (uint32_t i = 0; i < bucket.num_achievements; ++i) {
        const rc_client_achievement_t* each = bucket.achievements[i];
        const bool open = each->unlocked != RC_CLIENT_ACHIEVEMENT_UNLOCKED_NONE;
        RetroMenuRow* row = [RetroMenuRow choice:@(each->title) checked:open action:nil];
        row.detail = @(each->description);
        row.value = !open && each->measured_progress[0] ? @(each->measured_progress) : [NSString stringWithFormat:@"%u", each->points];
        NSString* url = BadgeOf(each, open ? RC_CLIENT_ACHIEVEMENT_STATE_UNLOCKED : RC_CLIENT_ACHIEVEMENT_STATE_ACTIVE);
        row.image = (url ? badges[url] : nil) ?: [UIImage systemImageNamed:@"trophy"];
        if (url && !badges[url]) {
          PictureAt(url, ^(UIImage* image) {
            if (image && !badges[url]) {
              badges[url] = image;
              [NSObject cancelPreviousPerformRequestsWithTarget:RetroMenu.current selector:@selector(reload) object:nil];
              [RetroMenu.current performSelector:@selector(reload) withObject:nil afterDelay:0.3];  // several at once
            }
          });
        }
        [rows addObject:row];
      }
    }
    rc_client_destroy_achievement_list(list);
    return rows;
  }];
}

}  // namespace

bool Hardcore() { return g_hardcore && g_known; }

NSString* AchievementsUser() { return [Kept() stringForKey:@"Achievements user"]; }

void AchievementsStart() {  // the game's thread
  NSString* user = AchievementsUser();
  rc_libretro_memory_destroy(&g_memory);
  retro_memory_map map{g_run->memory.data(), unsigned(g_run->memory.size())};
  rc_libretro_memory_init(&g_memory, g_run->memory.empty() ? nullptr : &map, CoreMemory, g_run->machine->achievements);
  if (!user) {
    return;
  }
  dispatch_async(dispatch_get_main_queue(), ^{
    MakeClient();
    if (const bool hard = [Kept() boolForKey:@"Hardcore"] && !Visiting(); hard != g_hardcore) {  // no states there
      g_hardcore = hard;
      rc_client_set_hardcore_enabled(g_client, hard);
    }
    if (rc_client_get_user_info(g_client)) {
      if (g_run) {
        LoadGameList();
      }
    } else if (NSString* token = Token()) {
      rc_client_begin_login_with_token(g_client, user.UTF8String, token.UTF8String, SignedIn, nullptr);
    }
  });
}

void AchievementsFrame() {
  if (g_known) {
    rc_client_do_frame(g_client);
  }
}

void AchievementsReset() {
  if (g_known) {
    rc_client_reset(g_client);
  }
}

void AchievementsStop() {
  g_known = false;
  if (g_client) {
    rc_client_unload_game(g_client);
  }
  rc_libretro_memory_destroy(&g_memory);
}

RetroPage* AchievementsPage() {
  return [RetroPage title:@"RetroAchievements" rows:^{
    NSMutableArray* rows = [NSMutableArray array];
    NSString* user = AchievementsUser();
    if (!user) {
      [rows addObject:[RetroMenuRow heading:@"Achievements for old games, by the players of retroachievements.org. You need a free account there. "
                                            @"Once you sign in, the site is told which game you start and what you earn."]];
      [rows addObject:[RetroMenuRow title:@"Sign In…" symbol:@"person.crop.circle" value:nil action:^{
        Ask(@"RetroAchievements", @"Your password goes to retroachievements.org only and is not kept.", @[ @"User Name", @"Password" ], @[], ^(NSArray<NSString*>* said) {
          if (said[0].length && said[1].length) {
            MakeClient();
            Tell(@"Signing in…");
            rc_client_begin_login_with_password(g_client, said[0].UTF8String, said[1].UTF8String, SignedIn, nullptr);
          }
        });
      }]];
      return rows;
    }
    [rows addObject:[RetroMenuRow heading:[@"Signed in as " stringByAppendingString:user]]];
    if (g_run) {
      [rows addObject:[RetroMenuRow title:@"This Game's Achievements" symbol:@"trophy" value:nil action:^{ [RetroMenu.current push:ListPage()]; }]];
    }
    RetroMenuRow* hard = [RetroMenuRow title:@"Hardcore" on:[Kept() boolForKey:@"Hardcore"] action:^{
      const bool on = ![Kept() boolForKey:@"Hardcore"];
      [Kept() setBool:on forKey:@"Hardcore"];
      MakeClient();
      g_hardcore = on;
      if (on && g_run) {
        g_run->slow = 1;
        ApplySpeed();
      }
      rc_client_set_hardcore_enabled(g_client, on);  // starts a running game anew
      if (g_run) {
        ApplyCheats();
      }
      [RetroMenu.current reload];
    }];
    hard.detail = @"No loading of states, rewind, slow motion or cheats. Turning it on starts the game again. The site may count an app it does not know, "
                  @"as Xenith is, as softcore only";
    [rows addObject:hard];
    [rows addObject:[RetroMenuRow title:@"Sign Out" symbol:@"rectangle.portrait.and.arrow.right" value:nil action:^{
      KeepToken(nil);
      [Kept() removeObjectForKey:@"Achievements user"];
      g_known = false;
      if (g_client) {
        rc_client_logout(g_client);
      }
      [RetroMenu.current reload];
    }]];
    return rows;
  }];
}

}  // namespace xr
