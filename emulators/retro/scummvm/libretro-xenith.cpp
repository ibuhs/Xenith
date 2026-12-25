/* Part of Xenith's changes to ScummVM's libretro backend: Xenith keeps running when a game ends or fails.
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <http://www.gnu.org/licenses/>.
 */

#define FORBIDDEN_SYMBOL_ALLOW_ALL

#include <pthread.h>
#include <setjmp.h>
#include <signal.h>
#include <sys/mman.h>
#include <unistd.h>

#include "audio/mididrv.h"
#include "audio/musicplugin.h"
#include "base/plugins.h"
#include "common/archive.h"
#include "common/config-manager.h"
#include "common/debug-channels.h"
#include "common/fs.h"
#include "common/osd_message_queue.h"
#include "common/textconsole.h"
#include "common/translation.h"
#include "engines/engine.h"
#include "engines/metaengine.h"
#include "graphics/cursorman.h"
#include "graphics/fontman.h"
#include "graphics/fonts/ttf.h"
#include "graphics/yuv_to_rgb.h"
#include "gui/gui-manager.h"

#include "backends/platform/libretro/include/libretro-defs.h"
#include "backends/platform/libretro/include/libretro-core.h"
#include "backends/platform/libretro/include/libretro-os.h"
#include "backends/platform/libretro/include/libretro-threads.h"
#include "backends/platform/libretro/include/libretro-xenith.h"

/* ---- Fibers --------------------------------------------------------------------------------------------------------- */

extern "C" void xenith_fiber_switch(void **from, void *to);
extern "C" void xenith_fiber_first(void);

__asm__(
	".text\n"
	".align 4\n"
	".private_extern _xenith_fiber_switch\n"
	"_xenith_fiber_switch:\n"
	"  sub sp, sp, #176\n"
	"  stp x19, x20, [sp, #0]\n"
	"  stp x21, x22, [sp, #16]\n"
	"  stp x23, x24, [sp, #32]\n"
	"  stp x25, x26, [sp, #48]\n"
	"  stp x27, x28, [sp, #64]\n"
	"  stp x29, x30, [sp, #80]\n"
	"  stp d8,  d9,  [sp, #96]\n"
	"  stp d10, d11, [sp, #112]\n"
	"  stp d12, d13, [sp, #128]\n"
	"  stp d14, d15, [sp, #144]\n"
	"  mrs x9, fpcr\n"
	"  str x9, [sp, #160]\n"
	"  mov x9, sp\n"
	"  str x9, [x0]\n"
	"  mov sp, x1\n"
	"  ldp x19, x20, [sp, #0]\n"
	"  ldp x21, x22, [sp, #16]\n"
	"  ldp x23, x24, [sp, #32]\n"
	"  ldp x25, x26, [sp, #48]\n"
	"  ldp x27, x28, [sp, #64]\n"
	"  ldp x29, x30, [sp, #80]\n"
	"  ldp d8,  d9,  [sp, #96]\n"
	"  ldp d10, d11, [sp, #112]\n"
	"  ldp d12, d13, [sp, #128]\n"
	"  ldp d14, d15, [sp, #144]\n"
	"  ldr x9, [sp, #160]\n"
	"  msr fpcr, x9\n"
	"  add sp, sp, #176\n"
	"  ret\n"
	/* The first thing on a new fiber: x19 is its function. x29 and x30 are 0, so a backtrace ends here. */
	".align 4\n"
	".private_extern _xenith_fiber_first\n"
	"_xenith_fiber_first:\n"
	"  mov x29, #0\n"
	"  mov x30, #0\n"
	"  blr x19\n"
	"  brk #1\n");

struct XenithFiber {
	char *memory;
	size_t size;
	void *sp;     /* the fiber's, while it is not running */
	void *caller; /* the frontend's, while it is */
};

static XenithFiber *current_fiber = nullptr;

XenithFiber *xenith_fiber_create(size_t stack, void (*entry)(void)) {
	const size_t page = (size_t)getpagesize();
	stack = (stack + page - 1) / page * page;
	char *memory = (char *)mmap(nullptr, stack + page, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
	if (memory == (char *)MAP_FAILED)
		return nullptr;
	mprotect(memory, page, PROT_NONE);

	XenithFiber *fiber = new XenithFiber();
	fiber->memory = memory;
	fiber->size = stack + page;
	uint64 *frame = (uint64 *)(memory + fiber->size - 176 - 64); /* zeros, as mapped */
	uint64 fpcr;
	__asm__("mrs %0, fpcr" : "=r"(fpcr));
	frame[0] = (uint64)(uintptr_t)entry;               /* x19 */
	frame[11] = (uint64)(uintptr_t)xenith_fiber_first; /* x30 */
	frame[20] = fpcr;
	fiber->sp = frame;
	fiber->caller = nullptr;
	return fiber;
}

void xenith_fiber_delete(XenithFiber *fiber) {
	munmap(fiber->memory, fiber->size);
	delete fiber;
}

void xenith_fiber_enter(XenithFiber *fiber) {
	current_fiber = fiber;
	xenith_fiber_switch(&fiber->caller, fiber->sp);
}

void xenith_fiber_leave(void) {
	XenithFiber *fiber = current_fiber;
	current_fiber = nullptr;
	xenith_fiber_switch(&fiber->sp, fiber->caller);
}

bool xenith_on_fiber(void) {
	return current_fiber != nullptr;
}

/* ---- Errors --------------------------------------------------------------------------------------------------------- */

static jmp_buf *guard = nullptr; /* around work on the frontend's side that ScummVM may give up with error() */
static char last_error[512];     /* no String: there may be no memory left for one */

void xenith_note_error(const char *text) {
	Common::strlcpy(last_error, text, sizeof(last_error));
	for (size_t end = strlen(last_error); end && (last_error[end - 1] == '\n' || last_error[end - 1] == ' '); --end)
		last_error[end - 1] = 0;
}

static void tell_error(void) {
	char text[600];
	if (last_error[0])
		snprintf(text, sizeof(text), "The game stopped: %s", last_error);
	else
		snprintf(text, sizeof(text), "The game stopped");
	last_error[0] = 0;
	retro_osd_notification(text, RETRO_LOG_ERROR);
}

static void give_up(void) {
	if (xenith_on_fiber()) {
		tell_error();
		retro_abandon_emu_thread(); /* does not come back */
	}
	if (guard)
		longjmp(*guard, 1);
	/* Nothing to go back to. Not abort(), which is this function. */
	signal(SIGABRT, SIG_DFL);
	pthread_kill(pthread_self(), SIGABRT);
	for (;;)
		pause();
}

/* Mixing sound is done on the frontend's side and may fail as well (a broken sound file). False: the game is over. */
bool xenith_guarded(void (*work)(void)) {
	jmp_buf here;
	guard = &here;
	const bool done = setjmp(here) == 0;
	if (done)
		work();
	guard = nullptr;
	if (!done) {
		tell_error();
		retro_abandon_emu_thread();
	}
	return done;
}

/* The linker gives these the names exit, abort and __assert_rtn within the core (see build.sh). */
extern "C" __attribute__((used, noreturn)) void xenith_core_exit(int code) {
	if (retro_log_cb)
		retro_log_cb(RETRO_LOG_WARN, "exit(%d) in the core: only the game ends\n", code);
	give_up();
	__builtin_unreachable();
}

extern "C" __attribute__((used, noreturn)) void xenith_core_abort(void) {
	if (retro_log_cb)
		retro_log_cb(RETRO_LOG_ERROR, "abort() in the core: only the game ends\n");
	give_up();
	__builtin_unreachable();
}

extern "C" __attribute__((used, noreturn)) void xenith_core_assert(const char *function, const char *file, int line, const char *what) {
	const char *name = file ? strrchr(file, '/') : nullptr;
	char text[400];
	snprintf(text, sizeof(text), "%s (%s:%d)", what ? what : "?", name ? name + 1 : (file ? file : "?"), line);
	if (retro_log_cb)
		retro_log_cb(RETRO_LOG_ERROR, "assert failed in %s: %s\n", function ? function : "?", text);
	xenith_note_error(text);
	give_up();
	__builtin_unreachable();
}

/* The engine was not destroyed and its objects stay allocated. The next game must not find them: this is what scummvm_main
 * does at its end, which an abandoned game does not reach. */
void xenith_forget_game(void) {
	g_engine = nullptr;
	Common::setErrorOutputFormatter(nullptr);
	Common::setErrorHandler(nullptr);
	jmp_buf here;
	guard = &here;
	if (setjmp(here) == 0) {
		PluginManager::destroy();
		GUI::GuiManager::destroy();
		Common::ConfigManager::destroy();
		Common::DebugManager::destroy();
		Common::OSDMessageQueue::destroy();
		Common::SearchManager::destroy();
#ifdef USE_TRANSLATION
		Common::MainTranslationManager::destroy();
#endif
		MusicManager::destroy();
		Graphics::CursorManager::destroy();
		Graphics::FontManager::destroy();
#ifdef USE_FREETYPE2
		Graphics::shutdownTTF();
#endif
		EngineManager::destroy();
		Graphics::YUVToRGBManager::destroy();
	}
	guard = nullptr;
}

/* ---- Games in a folder ---------------------------------------------------------------------------------------------- */

static void load_detection(void) {
	PluginManager::instance().init();
	PluginManager::instance().loadAllPlugins();
	PluginManager::instance().loadDetectionPlugin();
}

static DetectedGames games_in(const Common::String &folder) {
	Common::FSNode dir = Common::FSNode(Common::Path(folder));
	Common::FSList files;
	DetectedGames games;
	if (!dir.isDirectory() || !dir.getChildren(files, Common::FSNode::kListAll))
		return games;
	DetectionResults results = EngineMan.detectGames(files);
	const DetectedGames recognized = results.listRecognizedGames();
	/* Whole games before add-ons, which do not run on their own. */
	for (int addon = 0; addon < 2; ++addon)
		for (const DetectedGame &game : recognized)
			if (game.isAddOn == (addon == 1))
				games.push_back(game);
	for (DetectedGame &game : games)
		game.path = dir.getPath();
	if (games.empty() && results.foundUnknownGames() && retro_log_cb)
		retro_log_cb(RETRO_LOG_WARN, "%s\n", results.generateUnknownGameReport(false, 80).encode().c_str());
	return games;
}

static Common::String last_part(const Common::String &path) {
	Common::String text = path;
	while (text.size() > 1 && text.lastChar() == '/')
		text.deleteLastChar();
	const char *slash = strrchr(text.c_str(), '/');
	return slash ? Common::String(slash + 1) : text;
}

static Common::String code(const char *text) { /* the codes of an unknown language or platform are null */
	return text ? text : "";
}

static bool same(const Common::ConfigManager::Domain &domain, const char *key, const Common::String &value) {
	return domain.getValOrDefault(key) == value;
}

Common::String xenith_target_for(const Common::String &folder, const Common::String &wanted_text) {
	/* wanted: "", "gameid" or "engine:gameid", each with "#2" at the end for the second game that fits. */
	Common::String wanted = wanted_text;
	int number = 1;
	const char *hash = strrchr(wanted_text.c_str(), '#');
	if (hash) {
		number = MAX(1, atoi(hash + 1));
		wanted = Common::String(wanted_text.c_str(), hash);
	}
	Common::String target;
	jmp_buf here;
	guard = &here;
	if (setjmp(here) == 0) {
		load_detection();
		const DetectedGames games = games_in(folder);
		const DetectedGame *found = nullptr;
		for (const DetectedGame &game : games) {
			if (!wanted.empty() && !wanted.equalsIgnoreCase(game.gameId) && !wanted.equalsIgnoreCase(game.engineId + ":" + game.gameId))
				continue;
			if (--number == 0) {
				found = &game;
				break;
			}
		}
		if (found) {
			ConfMan.loadDefaultConfigFile(Common::Path());
			/* The same game in a folder of the same name is the same entry, wherever that folder is now: an app's
			   folder moves with every update on iOS. */
			for (const auto &domain : ConfMan.getGameDomains()) {
				if (same(domain._value, "engineid", found->engineId) && same(domain._value, "gameid", found->gameId) &&
				        same(domain._value, "language", code(Common::getLanguageCode(found->language))) &&
				        same(domain._value, "platform", code(Common::getPlatformCode(found->platform))) &&
				        same(domain._value, "extra", found->extra) && same(domain._value, "xenith_folder", last_part(folder))) {
					target = domain._key;
					break;
				}
			}
			if (target.empty()) {
				target = EngineMan.createTargetForGame(*found);
				ConfMan.set("xenith_folder", last_part(folder), target);
			}
			ConfMan.set("path", found->path.toConfig(), target);
			ConfMan.flushToDisk();
		}
	} else if (retro_log_cb) {
		retro_log_cb(RETRO_LOG_ERROR, "Looking for a game in this folder failed\n");
	}
	guard = nullptr;
	PluginManager::destroy();
	return target;
}

static void put_field(Common::String &line, const Common::String &text) {
	for (const char *c = text.c_str(); *c; ++c)
		line += (byte)*c < 32 ? ' ' : *c;
}

/* Which games a folder holds, without starting one. After retro_init, and not while a game is loaded.
 * out gets one line for each, the best first, with tabs between the fields:
 *   engine:gameid  title  language  platform  extra  level  notes
 * level: stable, testing, unstable, unsupported or warning. notes: "addon", "unknown" (a version ScummVM does not know,
 * which it can start all the same), both with a space between, or nothing.
 * Returns how many there are, 0 for none, -1 when it cannot be asked now or failed. */
extern "C" __attribute__((visibility("default"))) int xenith_scummvm_detect(const char *folder, char *out, size_t size) {
	if (out && size)
		out[0] = 0;
	if (!folder || !g_system || retro_emu_thread_initialized())
		return -1;
	static const char *const levels[] = {"stable", "testing", "unstable", "unsupported", "warning"};
	volatile int count = 0;
	jmp_buf here;
	guard = &here;
	if (setjmp(here) == 0) {
		load_detection();
		const DetectedGames games = games_in(folder);
		Common::String text;
		for (const DetectedGame &game : games) {
			Common::String line = game.engineId + ":" + game.gameId + "\t";
			put_field(line, game.description);
			line += "\t" + code(Common::getLanguageCode(game.language)) + "\t" + code(Common::getPlatformCode(game.platform)) + "\t";
			put_field(line, game.extra);
			line += Common::String("\t") + levels[MIN<int>(game.gameSupportLevel, 4)] + "\t";
			line += game.isAddOn ? (game.hasUnknownFiles ? "addon unknown" : "addon") : (game.hasUnknownFiles ? "unknown" : "");
			line += "\n";
			if (text.size() + line.size() + 1 <= size)
				text += line;
			count = count + 1;
		}
		if (out && size)
			Common::strlcpy(out, text.c_str(), size);
	} else {
		count = -1;
	}
	guard = nullptr;
	PluginManager::destroy();
	return count;
}

/* ---- The autosave --------------------------------------------------------------------------------------------------- */

enum { kNothing, kAsked, kSaving, kSaved, kRefused };
static int autosave = kNothing;

void xenith_autosave_if_asked(void) {
	if (autosave != kAsked || !g_engine)
		return;
	autosave = kSaving; /* and not kAsked: saving may look for events and come here again */
	bool saved = false;
	const int slot = g_engine->getAutosaveSlot();
	if (slot >= 0 && g_engine->canSaveAutosaveCurrently()) {
		/* A save the player made in that slot stays. */
		SaveStateDescriptor old = g_engine->getMetaEngine()->querySaveMetaInfos(ConfMan.getActiveDomainName().c_str(), slot);
		if (!old.isValid() || old.isAutosave())
			saved = g_engine->saveGameState(slot, "Autosave", true).getCode() == Common::kNoError;
	}
	autosave = saved ? kSaved : kRefused;
}

/* Saves into ScummVM's autosave slot now: before the game is left, or iOS may end the app. Call it between two
 * retro_run. True: saved. False: no game, or a moment the game does not let itself be saved (a film, a dialogue). */
extern "C" __attribute__((visibility("default"))) bool xenith_scummvm_autosave(void) {
	if (!retro_emu_thread_started() || retro_emu_thread_exited())
		return false;
	autosave = kAsked;
	const uint32 since = g_system->getMillis();
	for (int i = 0; !retro_emu_thread_exited() && ((autosave == kAsked && i < 30) || (autosave == kSaving && g_system->getMillis() - since < 5000)); ++i)
		retro_switch_to_emu_thread();
	const bool saved = autosave == kSaved;
	autosave = kNothing;
	return saved;
}

void xenith_resume_autosave(void) {
	autosave = kNothing;
	if (!retro_setting_get_resume_autosave() || !g_engine || ConfMan.hasKey("save_slot"))
		return;
	MetaEngine *meta = g_engine->getMetaEngine();
	const int slot = g_engine->getAutosaveSlot();
	if (slot < 0 || !meta->hasFeature(MetaEngine::kSupportsLoadingDuringStartup) || !meta->hasFeature(MetaEngine::kSupportsListSaves))
		return;
	for (const SaveStateDescriptor &save : meta->listSaves(ConfMan.getActiveDomainName().c_str()))
		if (save.getSaveSlot() == slot)
			ConfMan.setInt("save_slot", slot, Common::ConfigManager::kTransientDomain);
}

/* Opens ScummVM's own menu (save, load, options, quit) over the game. */
extern "C" __attribute__((visibility("default"))) void xenith_scummvm_menu(void) {
	if (retro_emu_thread_started() && !retro_emu_thread_exited())
		LIBRETRO_G_SYSTEM->pushEvent(Common::EVENT_MAINMENU);
}
