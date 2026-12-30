// Games copied from a network drive, or to one, one after the other. The queue outlives the app: what is copied stays, and a copy
// goes on where it stopped. It waits while a game runs and while the drive is away. A finished copy is imported like a
// file the player picked. An archive is unpacked first, and deleted here once its games are in the library.
#pragma once

#import <UIKit/UIKit.h>

#include <map>
#include <string>
#include <vector>

#include "importer.h"
#include "backup_core.h"
#include "net_drive.h"
#import "room.h"

namespace xenith {

// A drive the player added. The password is in the keychain.
struct Drive {
  std::string id;
  std::string name;  // "NAS"
  std::string host;
  std::string user;
};
std::vector<Drive> Drives();
void SaveDrive(const Drive& drive, NSString* password);  // password nil: as it was
void ForgetDrive(const std::string& id);
const Drive* DriveNamed(const std::string& id);
DriveLogin LoginFor(const Drive& drive);

// Where a game's files came from, so that an offloaded one can be fetched again.
struct Source {
  std::string drive, share;
  std::vector<std::string> paths;
  // A native Switch game is a folder with folders in it: then the one path is that folder, and this the title ID its
  // copy here is called, by which the import knows it. `count`: how many files it has to have, 0 when that is not known.
  std::string into;
  size_t count = 0;
  explicit operator bool() const { return !paths.empty() && !drive.empty(); }
};
Source SourceOf(const std::string& game);

// Where a game's files are besides this phone, as far as Xenith knows: sent there, or copied from there.
struct Backup {
  std::string drive;  // its name
  std::string place;  // the folder there
  double when = 0;    // seconds since 1970, 0 when it was not noted
  Found found = Found::Unknown;  // what the last look at the drive said
  bool Lost() const { return found == Found::Missing || found == Found::Different; }
};
std::vector<Backup> BackupsOf(const std::string& game);  // the last one first, those that are lost at the end

enum class DownloadState { Waiting, Copying, Paused, Importing, Failed, Done };
struct Download {
  std::string id;
  std::string name;  // of its first file, without the ending
  Source from;
  DownloadState state = DownloadState::Waiting;
  std::string problem;  // why it failed, or what it waits for
  std::string outcome;  // when done: "Halo is ready to play."
  uint64_t size = 0;    // 0 until the drive was asked
  uint64_t here = 0;
  double speed = 0;     // bytes a second, now
  std::string doing;    // while Copying and nothing goes over the network yet: "Checking the game"
  std::string game;     // set for one that goes to the drive: its ID in the library
  std::string to;       // and the folder there; `from` then has no paths
  bool packed = false;     // an archive that is unpacked here; what is in `from` is its first part
  bool unpacking = false;  // at the moment, as a part of Copying
  uint64_t unpacked = 0, unpacked_size = 0;  // so far, and all of it as far as it is known
  bool by_itself = false;  // sent by Automatic Backup: after everything else, and only while that allows it
  bool up() const { return !game.empty(); }
};

// Posted on the main thread when anything here changed, a few times a second while copying.
extern NSNotificationName const DownloadsChanged;

// Whether iOS lets the copy under way go on in the background, and shows it.
bool CopyIsShownByTheSystem();

// All on the main thread.
void OpenDownloads();  // once, when the library opens: goes on with what was not finished
const std::vector<Download>& Downloads();
// False when it is in the queue already.
// Of an archive in several parts, `path` is the one that stands for them (FaceOf); the others come along.
bool AddDownload(const Drive& drive, const std::string& share, const std::string& path, uint64_t size);
// Sends a game's files to a folder of the drive; the game stays on the phone. False when it is on its way already.
bool AddUpload(const Drive& drive, const std::string& share, const std::string& folder, const Game& game, uint64_t size);
// All of a game's files as one download. False when it is on its way already.
bool GetFrom(const Source& from, uint64_t size);
bool GetAgain(const std::string& game);  // false when its drive is not known any more
void PauseDownload(const std::string& id);
void ResumeDownload(const std::string& id);  // also after a failure
void PauseAllDownloads(bool pause);
void RemoveDownload(const std::string& id);  // and what was copied of it
void MoveDownloadUp(const std::string& id);
void ClearFinishedDownloads();
size_t ActiveDownloads();  // waiting, copying or importing

// ---- For Automatic Backup (backup.mm). One game at a time ---
bool AddAutomaticUpload(const Drive& drive, const std::string& share, const std::string& folder, const Game& game, uint64_t size);
// Whether they may go now; one that is under way stops at once when not. `why` says what they wait for.
void AllowAutomaticUploads(bool allowed, const std::string& why);
void DropAutomaticUploads();  // the player turned it off
// Called once one is off the list: it arrived, failed, or the player stopped it (DriveProblem::Stopped).
void SetAutomaticUploadEnded(void (^ended)(const std::string& game, const DriveResult& result));
// How an automatic one is doing that cannot go on: when its drive last answered, 0 while it does.
double AutomaticUploadAwaySince();

// The files of a game as they go to a folder of a drive.
struct FileToSend {
  std::filesystem::path file;
  std::string path;  // on the drive
  uint64_t size = 0;
};
std::vector<FileToSend> FilesToSend(const std::vector<std::filesystem::path>& files, const std::string& folder, const std::string& name);
std::string NameOnDrive(const Game& game);

// The library imports the files and says how it went: the games that came of it, and a text for the player.
using ImportFinished = void (^)(std::vector<std::string> games, NSString* text, bool worked);
void SetDownloadImporter(bool (^importer)(NSArray<NSURL*>* files, ImportFinished done));  // false: busy, try later
// The importer calls this, on any thread, when it could not add one of the files: an archive they came from is then kept.
void NoteImportProblem();
bool ImportNow(NSArray<NSURL*>* files, ImportFinished done);  // for what came another way (arrivals.h); false as above

}  // namespace xenith

@interface DownloadsPage : RoomPage
- (instancetype)init;
@end

// The library's own sign that games are being copied: a ring, what is on its way and how far it is. Shown while there is something
// to say, from the first copy to a few seconds after the last; a tap opens Downloads.
@interface TransferBar : UIControl
@property(nonatomic, readonly) BOOL needed;
@property(nonatomic, copy) void (^neededChanged)(void);
- (void)seen;  // the player looked at Downloads: a copy that failed is no longer shown here
@end
