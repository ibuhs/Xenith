// Where the devices of one player meet, and everything that syncs besides the saves (save_history.mm has those):
// achievements, play time, favorites, collections, skins, button places, settings, covers and recorded shaders.
//
//   <cloud>/Xenith Sync/main.json            the device the others follow
//   <cloud>/Xenith Sync/<device>/device.json, Saves, state.plist, Covers, Shaders, Achievements
//
// The cloud is the player's own iCloud when the app was signed for it, or a folder they chose, in iCloud Drive for
// example. A device writes only its own folder (sync_rules.h).
#pragma once

#import <Foundation/Foundation.h>

#include <functional>
#include <string>

namespace xenith {

enum class CloudKind { None, ICloud, Folder };

struct Cloud {
  CloudKind kind = CloudKind::None;
  NSURL* root = nil;    // Xenith Sync
  NSURL* scoped = nil;  // to be let go
};

// Not on the main thread: asking for iCloud can take a while.
Cloud OpenCloud();
void CloseCloud(const Cloud& cloud);
bool ICloudIsThere();  // as last found; any thread
bool ICloudIsOff();    // the player turned it off
void SetICloudOff(bool off);

NSString* UseCloudFolder(NSURL* url);  // what went wrong, or nil
void ForgetCloudFolder();
NSString* CloudFolderName();  // nil when none was chosen

NSString* DeviceID();
NSString* DeviceName();

// With the file coordinator, which fetches a file that is only in the cloud and waits for one being written.
std::string CopyCoordinated(NSURL* from, NSURL* to);
std::string WriteCoordinated(NSData* data, NSURL* to);
// nil when there is none; `unreadable` when there is one that could not be read now.
NSData* ReadCoordinated(NSURL* file, bool& unreadable);
// Asks iCloud for all of a folder's files with this ending at once. Reading them one after the other waits for each.
void FetchAhead(NSURL* folder, NSString* ending);

// This device's folder in the cloud is gone or in another cloud: SyncState sends everything again.
void ForgetWhatWasSent();

// Everything but the saves, both ways. `idle` says whether no game is running and is asked before each piece; it runs
// `act` on the main thread, where no game can start meanwhile. Returns what went wrong.
std::string SyncState(const Cloud& cloud, NSArray<NSDictionary*>* devices, NSString* main,
                      const std::function<bool(const std::function<void()>& act)>& idle);

}  // namespace xenith
