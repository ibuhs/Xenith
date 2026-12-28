// What Xenith remembers of the games it has copied to a drive, or from one: where they are there, which files, how large
// and with which contents, and what the last look at the drive said of them.
#pragma once

#include <string>
#include <vector>

#include "backup_core.h"

namespace xenith {

struct SentMark {
  std::string game, title;
  std::string drive, name, share, to;  // the drive's ID and its name then, and the folder
  double when = 0;      // seconds since 1970, 0 when it was not noted
  bool copied = false;  // it was copied from there, not sent
  Found found = Found::Unknown;
  std::string detail;
  double checked = 0;
  std::string Key() const { return game + "\n" + drive + "\n" + share + "\n" + to; }
  bool Lost() const { return found == Found::Missing || found == Found::Different; }
};

// Main thread, all but the two for the files.
std::vector<SentMark> SentMarks();                        // of every game, also those no longer on this phone
std::vector<SentMark> SentMarksOf(const std::string& game);  // the last one first
void KeepMark(const SentMark& mark);    // in front of the game's others; one for each folder
void UpdateMark(const SentMark& mark);  // where it is
void ForgetMark(const SentMark& mark);  // and where the game would be fetched from again, if that is the same place

// The files of one, as noted; empty when a version of Xenith sent it that did not note them.
std::vector<KeptFile> MarkFiles(const SentMark& mark);
void KeepMarkFiles(const SentMark& mark, const std::vector<KeptFile>& files);

// The folder of its own that a game of several files has there, as it was called when it was sent; `name` when that was not noted.
std::string FolderOf(const SentMark& mark, const std::string& name);

std::filesystem::path BackupsFolder();  // on this phone, for lists and what is on its way; not in the phone's backup

}  // namespace xenith
