// ReXGlue graphics driver that runs the XeniOS Metal renderer. The renderer is built from its own
// sources against the stand-in emulator headers in shim/, and this file is the host behind them.

#include <mach/mach.h>
#include <os/proc.h>
#include <algorithm>
#include <map>
#include <unordered_map>
#include <string>
#include <vector>
#include <TargetConditionals.h>
#if TARGET_OS_IPHONE
#import <UIKit/UIKit.h>
#else
#import <AppKit/AppKit.h>
#endif
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <objc/runtime.h>

#include <array>
#include <atomic>
#include <cstdlib>
#include <sstream>
#include <thread>
#include <chrono>
#include <condition_variable>
#include <filesystem>
#include <memory>
#include <mutex>
#include <span>
#include <string>
#include <vector>

#include <rex/chrono.h>
#include <rex/driver.h>
#include "pass_timer.h"
#include <rex/driver_context.h>
#include <rex/driver_module.h>
#include <rex/driver_registration.h>
#include <rex/gpu/graphics_driver.h>
#include <rex/gpu/graphics_system.h>
#include <rex/gpu/xenos_graphics_driver.h>
#include <rex/guest.h>
#include <rex/logging/log_category.h>
#include <rex/module.h>

#include "xenia/base/logging.h"
#include "xenia/base/mutex.h"
#include "xenia/gpu/command_processor.h"
#include "xenia/gpu/gpu_flags.h"
#include "xenia/base/clock.h"
#include "xenia/base/cvar.h"
#include "xenia/gpu/metal/metal_compile_activity.h"
#include "xenia/gpu/metal/metal_graphics_system.h"
#include "xenia/gpu_host.h"
#include "xenia/kernel/kernel_state.h"
#include "xenia/ui/metal/metal_presenter.h"
#include "xenia/ui/metal/metal_provider.h"
#include "xenia/ui/presenter.h"
#include "xenia/ui/ui_drawer.h"

#include "imgui_overlay.h"
#if TARGET_OS_IPHONE
#include "xenia/ui/ios/game/surface_ios.h"
#else
#include "xenia/ui/surface_mac.h"
#endif
#include "xenia/ui/window.h"
#include "xenia/ui/windowed_app_context.h"

DECLARE_bool(metal_presenter_use_metalfx);

DEFINE_bool(segment_predicate_from_caller, false,
            "Decide whether a predicated command buffer runs by the bin mask its caller set, not by "
            "one a buffer before it left behind. For titles whose long command buffers are split in "
            "the middle of a per-tile state change: parts of the scene are missing for single frames "
            "without it.",
            "GPU");
DEFINE_bool(metal_prebuild_stored_pipelines, false,
            "Rebuild every stored shader and pipeline on the compile threads before the guest's "
            "first draw, then use async_shader_compilation as set for the rest of the session",
            "Metal");

namespace hosted::metal {

namespace {

constexpr rex::u32 kPhysicalSize = 0x20000000;

// While the stored shaders and pipelines are rebuilt ahead of the first draw
// (metal_prebuild_stored_pipelines), for the app's progress screen.
std::atomic<bool> g_prebuild_active{false};
// The async_shader_compilation the options asked for, restored once the rebuild is done: the
// rebuild itself needs the compile threads, which only exist when it is on at setup.
bool g_async_after_prebuild = true;

// Keeps the renderer off the GPU while the app is not active: iOS refuses GPU work from the
// background, and what a refused command buffer should have drawn or uploaded is lost.
class GpuGate {
 public:
  // Has the calling thread (the command processor's) wait here while the gate is closed. Work it
  // has committed is finished first, so none is left for the background.
  void Park(MTL::CommandQueue* queue) {
    std::unique_lock lock(mutex_);
    if (!closed_) {
      return;
    }
    lock.unlock();
    @autoreleasepool {
      id<MTLCommandBuffer> last = [(__bridge id<MTLCommandQueue>)queue commandBuffer];
      [last commit];
      [last waitUntilCompleted];
    }
    lock.lock();
    parked_ = true;
    changed_.notify_all();
    changed_.wait(lock, [this] { return !closed_; });
    parked_ = false;
  }

  void Close() {
    std::lock_guard lock(mutex_);
    closed_ = true;
  }
  void Open() {
    std::lock_guard lock(mutex_);
    closed_ = false;
    changed_.notify_all();
  }
  bool IsClosed() {
    std::lock_guard lock(mutex_);
    return closed_;
  }
  // False when the renderer was still busy at the end of the time.
  bool WaitUntilIdle(std::chrono::milliseconds timeout) {
    std::unique_lock lock(mutex_);
    return changed_.wait_for(lock, timeout, [this] { return parked_ && !presenting_; });
  }

  bool BeginPresent() {
    std::lock_guard lock(mutex_);
    presenting_ = !closed_;
    return presenting_;
  }
  void EndPresent() {
    std::lock_guard lock(mutex_);
    presenting_ = false;
    changed_.notify_all();
  }

 private:
  std::mutex mutex_;
  std::condition_variable changed_;
  bool closed_ = false;
  bool parked_ = false;
  bool presenting_ = false;
};
GpuGate g_gpu_gate;

// Whether the guest picture is stretched over the whole view instead of letterboxed inside it.
std::atomic<bool> g_fill_display{false};

// The same for a place the app gave the picture (SetPictureFrame).
std::atomic<bool> g_fill_picture_frame{false};

#if TARGET_OS_IPHONE
constexpr double kGuestAspect = 16.0 / 9.0;

// The surface asks its view for the drawable's aspect ratio through this selector. A drawable of
// the guest's own shape has no bars, and the layer stretches it over the view. Zero leaves the
// drawable the shape of the view, with the guest picture letterboxed in it.
CGFloat DrawableAspectRatio(id, SEL) {
  return g_fill_display.load(std::memory_order_relaxed) || g_fill_picture_frame.load(std::memory_order_relaxed)
      ? CGFloat(kGuestAspect) : CGFloat(0);
}

void AnswerDrawableAspectRatio(UIView* view) {
  class_addMethod([view class], NSSelectorFromString(@"xeniaDrawableAspectRatio"),
                  reinterpret_cast<IMP>(&DrawableAspectRatio), "d@:");
}

}  // namespace
}  // namespace hosted::metal

// The picture has a view of its own inside the window's, so that it can take up a part of the
// window only and still be drawn at its full size.
@interface XenithPictureView : UIView
@end
@implementation XenithPictureView
+ (Class)layerClass {
  return [CAMetalLayer class];
}
@end

namespace hosted::metal {
namespace {

using HostView = UIView;
using HostViewSurface = xe::ui::iOSUIViewSurface;
constexpr xe::ui::Surface::TypeFlags kHostSurfaceType = xe::ui::Surface::kTypeFlag_iOSUIView;
#else
using HostView = NSView;
using HostViewSurface = xe::ui::MacNSViewSurface;
constexpr xe::ui::Surface::TypeFlags kHostSurfaceType = xe::ui::Surface::kTypeFlag_MacNSView;
#endif

// The renderer's UI thread work, run when the host presents.
class HostedAppContext final : public xe::ui::WindowedAppContext {
 public:
  void NotifyUILoopOfPendingFunctions() override {
    pending_.store(true, std::memory_order_release);
  }
  void PlatformQuitFromUIThread() override {}

  void Pump() {
    if (pending_.exchange(false, std::memory_order_acq_rel)) {
      ExecutePendingFunctionsFromUIThread();
    }
  }

 private:
  std::atomic<bool> pending_{false};
};

// The host's window as the renderer's presenter sees it.
class HostedWindow final : public xe::ui::Window {
 public:
  HostedWindow(xe::ui::WindowedAppContext& app_context, HostView* view)
      : xe::ui::Window(app_context, "", 1280, 720), view_(view) {}
  ~HostedWindow() override { EnterDestructor(); }

  void Resize(uint32_t width, uint32_t height) {
    WindowDestructionReceiver destruction_receiver(this);
    OnActualSizeUpdate(width, height, destruction_receiver);
  }

  // Has the presenter read the surface's size again.
  void RefreshSurfaceSize() {
    if (xe::ui::Presenter* current = presenter()) {
      current->OnSurfaceResizeFromUIThread();
    }
  }

  void Paint(bool force) {
    if (paint_requested_.exchange(false, std::memory_order_acq_rel) || force) {
      OnPaint(force);
    }
  }

 protected:
  bool OpenImpl() override {
    CGRect bounds = [view_ bounds];
    WindowDestructionReceiver destruction_receiver(this);
    OnActualSizeUpdate(uint32_t(bounds.size.width), uint32_t(bounds.size.height),
                       destruction_receiver);
    return true;
  }
  void RequestCloseImpl() override {}
  std::unique_ptr<xe::ui::Surface> CreateSurfaceImpl(
      xe::ui::Surface::TypeFlags allowed_types) override {
    if (!(allowed_types & kHostSurfaceType)) {
      return nullptr;
    }
    return std::make_unique<HostViewSurface>(view_);
  }
  void RequestPaintImpl() override { paint_requested_.store(true, std::memory_order_release); }

 private:
  HostView* view_;
  std::atomic<bool> paint_requested_{false};
};

// Draws the host's overlays over the guest picture when the presenter paints.
class OverlayDrawer final : public xe::ui::UIDrawer {
 public:
  void SetDrawData(ImDrawData* draw_data) { draw_data_ = draw_data; }
  bool HasDrawData() const { return draw_data_ != nullptr; }

  void Draw(xe::ui::UIDrawContext& context) override {
    if (!draw_data_) {
      return;
    }
    auto& metal_context = static_cast<xe::ui::metal::MetalUIDrawContext&>(context);
    overlay_.Render(*draw_data_, (__bridge void*)metal_context.render_encoder(),
                    context.render_target_width(), context.render_target_height());
  }

 private:
  ImGuiOverlay overlay_;
  ImDrawData* draw_data_ = nullptr;
};

class HostedGraphicsSystem final : public xe::gpu::metal::MetalGraphicsSystem {
 public:
  uint32_t ReadRegisterIndex(uint32_t index) { return ReadRegister(index * 4); }
  void WriteRegisterIndex(uint32_t index, uint32_t value) { WriteRegister(index * 4, value); }
};

// Releases the renderer's global lock for the scope, if the calling thread holds it. The host
// takes its own watch lock inside calls made here, and it calls the renderer back under that same
// lock, where the renderer takes the global lock.
class GlobalLockRelease {
 public:
  GlobalLockRelease() {
    auto& mutex = xe::global_critical_region::mutex();
    while (mutex.is_held_by_current_thread()) {
      mutex.unlock();
      ++depth_;
    }
  }
  ~GlobalLockRelease() {
    auto& mutex = xe::global_critical_region::mutex();
    for (uint32_t i = 0; i < depth_; ++i) {
      mutex.lock();
    }
  }

 private:
  uint32_t depth_ = 0;
};

class Host final : public xe::GpuHost {
 public:
  Host(const rex::TitleInfo& info, rex::IPhysicalMemory& memory, rex::IPhysicalWriteWatch& watch,
       rex::IGuestInterrupts& interrupts)
      : title_id_(info.title_id), watch_(watch), interrupts_(interrupts) {
    if (auto span = memory.GetWritablePhysicalSpan({0, kPhysicalSize})) {
      membase_ = reinterpret_cast<uint8_t*>(span->data());
    }
  }

  bool IsValid() const { return membase_ != nullptr; }
  void Close() { open_.store(false, std::memory_order_release); }

  uint8_t* PhysicalMembase() override { return membase_; }
  uint8_t* TranslateVirtual(uint32_t guest_address) override {
    // Every guest view of physical memory, the 0x7F window included, maps it from byte zero.
    return membase_ + (guest_address & (kPhysicalSize - 1));
  }
  uint32_t TitleId() override { return title_id_; }
  bool IsTitleOpen() override { return open_.load(std::memory_order_acquire); }

  void RaiseGraphicsInterrupt(uint32_t source, uint32_t cpu) override {
    if (auto raised = interrupts_.RaiseGraphicsInterrupt(source, cpu); !raised) {
      XELOGE("Graphics interrupt refused: {}", raised.error().message);
    }
  }

  void* StartThread(const std::string& name, std::function<void()> fn) override {
    auto started = interrupts_.StartHostThread(
        name, [fn = std::move(fn)](std::stop_token) mutable { fn(); });
    if (!started) {
      XELOGE("Host thread {} did not start: {}", name, started.error().message);
      return nullptr;
    }
    return new rex::ScopeGuard(std::move(*started));
  }
  void JoinThread(void* thread) override { delete static_cast<rex::ScopeGuard*>(thread); }

  void* RegisterInvalidationCallback(InvalidationCallback callback, void* context) override {
    auto* listener = new Listener(callback, context);
    listener->registration = watch_.AddWriteListener(*listener);
    return listener;
  }
  void UnregisterInvalidationCallback(void* handle) override {
    GlobalLockRelease release;
    delete static_cast<Listener*>(handle);
  }
  void WatchPhysicalWrites(uint32_t physical_address, uint32_t length) override {
    GlobalLockRelease release;
    watch_.WatchPhysicalWrites({physical_address, length});
  }
  bool QueryPhysicalRegion(uint32_t physical_address, uint32_t* region_base,
                           uint32_t* region_size) override {
    if (physical_address >= kPhysicalSize) {
      return false;
    }
    *region_base = physical_address & ~uint32_t(0xFFF);
    *region_size = kPhysicalSize - *region_base;
    return true;
  }

 private:
  struct Listener final : rex::IPhysicalWriteListener {
    Listener(InvalidationCallback callback, void* context)
        : callback(callback), context(context) {}
    rex::PhysicalRange OnPhysicalWrite(rex::PhysicalRange range, bool exact) override {
      auto global_lock = xe::global_critical_region::AcquireDirect();
      auto invalidated = callback(context, range.address, range.length, exact);
      return {invalidated.first, invalidated.second};
    }
    InvalidationCallback callback;
    void* context;
    rex::ScopeGuard registration;
  };

  uint32_t title_id_;
  uint8_t* membase_ = nullptr;
  rex::IPhysicalWriteWatch& watch_;
  rex::IGuestInterrupts& interrupts_;
  std::atomic<bool> open_{true};
};

std::mutex g_frame_mutex;
std::condition_variable g_frame_signal;
uint64_t g_swap_count = 0;

// Logs which threads used the processor during the last report period, busiest first, so that a
// frame rate held down by the processor can be traced to the thread that is out of time.
void ReportThreadTime(double seconds) {
  static std::unordered_map<uint64_t, uint64_t> last_ns;
  thread_act_array_t threads = nullptr;
  mach_msg_type_number_t count = 0;
  if (seconds <= 0.0 || task_threads(mach_task_self(), &threads, &count) != KERN_SUCCESS) {
    return;
  }
  std::vector<std::pair<double, std::string>> used;
  std::unordered_map<uint64_t, uint64_t> now_ns;
  for (mach_msg_type_number_t i = 0; i < count; ++i) {
    thread_identifier_info_data_t identity;
    mach_msg_type_number_t size = THREAD_IDENTIFIER_INFO_COUNT;
    thread_extended_info_data_t extended;
    mach_msg_type_number_t extended_size = THREAD_EXTENDED_INFO_COUNT;
    if (thread_info(threads[i], THREAD_IDENTIFIER_INFO, thread_info_t(&identity), &size) ==
            KERN_SUCCESS &&
        thread_info(threads[i], THREAD_EXTENDED_INFO, thread_info_t(&extended), &extended_size) ==
            KERN_SUCCESS) {
      const uint64_t total = extended.pth_user_time + extended.pth_system_time;
      now_ns[identity.thread_id] = total;
      const auto before = last_ns.find(identity.thread_id);
      const uint64_t delta = total - (before == last_ns.end() ? total : before->second);
      const double percent = double(delta) * 1e-9 / seconds * 100.0;
      if (percent >= 3.0) {
        used.emplace_back(percent, extended.pth_name[0] ? extended.pth_name : "unnamed");
      }
    }
    mach_port_deallocate(mach_task_self(), threads[i]);
  }
  vm_deallocate(mach_task_self(), vm_address_t(threads), count * sizeof(thread_act_t));
  last_ns.swap(now_ns);
  std::sort(used.begin(), used.end(), std::greater<>());
  std::string text;
  for (size_t i = 0; i < used.size() && i < 8; ++i) {
    text += fmt::format("{}{} {:.0f}%", i ? ", " : "", used[i].second, used[i].first);
  }
  REXGPU_INFO("Metal: thread time {}", text);
}

// What the app counts against its memory limit, the most it has, and (iOS) what is left of the limit.
void ReportMemory() {
  task_vm_info_data_t info = {};
  mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
  if (task_info(mach_task_self(), TASK_VM_INFO, reinterpret_cast<task_info_t>(&info), &count) !=
      KERN_SUCCESS) {
    return;
  }
#if TARGET_OS_IPHONE
  REXGPU_INFO("Metal: memory {} MB, peak {} MB, {} MB left", info.phys_footprint >> 20,
              info.ledger_phys_footprint_peak >> 20, os_proc_available_memory() >> 20);
#else
  REXGPU_INFO("Metal: memory {} MB, peak {} MB", info.phys_footprint >> 20,
              info.ledger_phys_footprint_peak >> 20);
#endif
}

// The shortest time between two pictures the player asked for, or 0.
std::atomic<int64_t> g_frame_interval_ns{0};

// Holds the renderer's command thread until the next picture is due. The game waits for that thread, so it slows down
// with it. Measured from the last due time, not from now, which keeps the rate exact; a late picture starts anew.
void HoldFrameRate() {
  static auto due = std::chrono::steady_clock::time_point{};
  const std::chrono::nanoseconds interval(g_frame_interval_ns.load(std::memory_order_relaxed));
  if (interval.count() <= 0) {
    return;
  }
  const auto now = std::chrono::steady_clock::now();
  due = due + interval < now ? now : due + interval;
  std::this_thread::sleep_until(due);
}

// Game Speed (Cheat) changes the game's clock. The display clock here is the renderer's own, so at 2x a game still got its
// usual 60 refreshes a second. Many games let one picture cover only so much time, and then hardly ran faster (Iron Man 2:
// 1.2x). Above 1x the refreshes speed up too. Below 1x they stay as they are, so slow motion keeps its frame rate.
void FollowGameSpeed() {
  static double followed = 1.0;
  const double speed = std::max(1.0, rex::Clock::GetGuestTimeScalar());
  if (speed != followed) {
    followed = speed;
    xe::Clock::set_guest_time_scalar(speed);
    REXGPU_INFO("Metal: display clock at {:.1f}x for the game speed", speed);
  }
}

void OnGuestOutputRefreshed() {
  // Only the renderer's command thread comes here.
  FollowGameSpeed();
  HoldFrameRate();
  // Every report says where the period's time went, so that a drop can be told apart: a few long
  // frames (a hitch) from all frames slow (the GPU or the game not keeping up).
  static constexpr uint32_t kReportFrames = 300;
  static uint32_t frames = 0;
  static uint32_t late_frames = 0;
  static double longest_ms = 0.0;
  static auto period_start = std::chrono::steady_clock::now();
  static auto last_frame = period_start;
  static uint64_t last_busy_ns = 0;
  static uint64_t last_wait_ticks = 0;
  static uint64_t last_compiled = 0;
  const auto now = std::chrono::steady_clock::now();
  const double frame_ms = std::chrono::duration<double, std::milli>(now - last_frame).count();
  last_frame = now;
  longest_ms = std::max(longest_ms, frame_ms);
  if (frame_ms > 50.0) {
    ++late_frames;
  }
  if (++frames == kReportFrames) {
    const double seconds = std::chrono::duration<double>(now - period_start).count();
    const uint64_t busy_ns = xe::gpu::metal::gpu_timing.busy_ns.load(std::memory_order_relaxed);
    const uint64_t wait_ticks =
        xe::gpu::metal::gpu_timing.wait_ticks.load(std::memory_order_relaxed);
    const uint64_t compiled =
        xe::gpu::metal::compile_activity.finished.load(std::memory_order_relaxed);
    const double wait_seconds =
        double(wait_ticks - last_wait_ticks) / double(xe::Clock::QueryHostTickFrequency());
    const double scale = seconds > 0.0 ? 100.0 / seconds : 0.0;
    REXGPU_INFO("Metal: {:.1f} guest frames per second over the last {} frames; longest {:.0f} ms, "
                "{} over 50 ms; GPU busy {:.0f}%, waited on GPU {:.0f}%; {} compiles; heat {}",
                seconds > 0.0 ? frames / seconds : 0.0, frames, longest_ms, late_frames,
                double(busy_ns - last_busy_ns) * 1e-9 * scale, wait_seconds * scale,
                compiled - last_compiled, int(NSProcessInfo.processInfo.thermalState));
    ReportThreadTime(seconds);
    if (pass_timer::Wanted()) {
      for (const std::string& line : pass_timer::Report(frames)) REXGPU_INFO("Metal: {}", line);
    }
    // REX_METAL_AB_ANISO=<n>: the anisotropic cap is n in every other report period and the
    // game's own otherwise, so both are measured on the same frames (Mac tests).
    if (const char* ab = std::getenv("REX_METAL_AB_ANISO")) {
      static int ab_period = 0;
      const bool capped = (++ab_period & 1) != 0;
      REXGPU_INFO("Metal: A/B period above had anisotropic_override {}",
                  cvars::anisotropic_override);
      cvars::anisotropic_override = capped ? std::atoi(ab) : -1;
    }
    // Shaders saved by earlier runs are rebuilt in the background after launch; until that is
    // done, a draw can still wait on one of them.
    const auto stored = xe::gpu::metal::SampleCompileActivity();
    REXGPU_INFO("Metal: shader store holds {} pipelines; reload {} of {}{}; backlog {}",
                stored.storage_total, stored.storage_requests_done, stored.storage_requests,
                stored.storage_loading ? " (still loading)" : "", stored.queued - stored.finished);
    ReportMemory();
    frames = 0;
    late_frames = 0;
    longest_ms = 0.0;
    period_start = now;
    last_busy_ns = busy_ns;
    last_wait_ticks = wait_ticks;
    last_compiled = compiled;
  }
  {
    std::lock_guard lock(g_frame_mutex);
    ++g_swap_count;
  }
  g_frame_signal.notify_all();
}

// Gives one renderer option a value written as text. False when there is no such option.
bool SetRendererOption(const std::string& name, const std::string& text) {
  if (!cvar::ConfigVars) {
    return false;
  }
  const auto found = cvar::ConfigVars->find(name);
  if (found == cvar::ConfigVars->end()) {
    return false;
  }
  cvar::IConfigVar* option = found->second;
  if (auto* flag = dynamic_cast<cvar::ConfigVar<bool>*>(option)) {
    flag->SetCommandLineValue(text.empty() || text == "true" || text == "1");
  } else if (auto* number = dynamic_cast<cvar::ConfigVar<int32_t>*>(option)) {
    number->SetCommandLineValue(int32_t(std::strtol(text.c_str(), nullptr, 0)));
  } else if (auto* count = dynamic_cast<cvar::ConfigVar<uint32_t>*>(option)) {
    count->SetCommandLineValue(uint32_t(std::strtoul(text.c_str(), nullptr, 0)));
  } else if (auto* real = dynamic_cast<cvar::ConfigVar<double>*>(option)) {
    real->SetCommandLineValue(std::strtod(text.c_str(), nullptr));
  } else if (auto* word = dynamic_cast<cvar::ConfigVar<std::string>*>(option)) {
    word->SetCommandLineValue(text);
  } else {
    return false;
  }
  return true;
}

// Options for the XeniOS renderer, which has its own set apart from the host's settings: the
// environment variable REX_METAL_OPTIONS holds them as "--name=value" words separated by spaces.
// This library stays loaded from one game to the next, and each game has its own options, so what
// the last one set goes back to its default first.
void ApplyRendererOptions() {
  static std::map<std::string, std::string> defaults;
  for (const auto& [name, value] : defaults) {
    SetRendererOption(name, value);
  }
  const char* text = std::getenv("REX_METAL_OPTIONS");
  std::istringstream stream(text ? text : "");
  for (std::string word; stream >> word;) {
    const size_t equals = word.find('=');
    if (!word.starts_with("--")) {
      REXGPU_WARN("Metal: '{}' is not a renderer option", word);
      continue;
    }
    const std::string name = word.substr(2, equals == std::string::npos ? equals : equals - 2);
    const std::string value = equals == std::string::npos ? "" : word.substr(equals + 1);
    if (cvar::ConfigVars && cvar::ConfigVars->contains(name) && !defaults.contains(name)) {
      std::string original = cvar::ConfigVars->at(name)->default_value();
      std::erase(original, '"');
      defaults[name] = original;
    }
    if (!SetRendererOption(name, value)) {
      REXGPU_WARN("Metal: unknown renderer option '{}'", word);
    }
  }
  REXGPU_INFO("Metal: renderer options {}", text ? text : "");
  if (const std::string timer = pass_timer::Install(); !timer.empty()) {
    REXGPU_INFO("Metal: {}", timer);
  }
}

// Up-front shader build. When the app asks for it (RexMetalSetShaderPrebuild) or the environment
// sets REX_METAL_PREBUILD_SHADERS=1, attaching a title waits until every shader and pipeline stored
// by earlier runs is compiled, so the game starts with none left to build. The storage load itself
// runs on the renderer's command thread and compile threads as usual; this only watches the
// counters they publish and reports progress to the app, which keeps its screen drawn meanwhile.
using ShaderPrebuildProgress = void (*)(uint64_t done, uint64_t total);
std::atomic<bool> g_prebuild_shaders{false};
std::atomic<ShaderPrebuildProgress> g_prebuild_progress{nullptr};

bool ShaderPrebuildRequested() {
  if (g_prebuild_shaders.load(std::memory_order_relaxed)) {
    return true;
  }
  const char* value = std::getenv("REX_METAL_PREBUILD_SHADERS");
  return value && *value && *value != '0';
}

void AwaitStoredShaders(uint32_t generation_before) {
  using namespace std::chrono;
  const auto start = steady_clock::now();
  auto last_log = start;
  const ShaderPrebuildProgress progress = g_prebuild_progress.load(std::memory_order_relaxed);
  REXGPU_INFO("Metal: building stored shaders before the title starts");
  for (;;) {
    const xe::gpu::metal::CompileActivitySample sample = xe::gpu::metal::SampleCompileActivity();
    const bool started = sample.storage_generation != generation_before;
    const auto now = steady_clock::now();
    const double seconds = duration<double>(now - start).count();
    if (started && !sample.storage_loading && sample.finished >= sample.queued) {
      REXGPU_INFO("Metal: {} stored pipelines built before the title started, in {:.1f} s",
                  sample.storage_total, seconds);
      if (progress) {
        progress(sample.storage_requests, sample.storage_requests);
      }
      return;
    }
    if (!started && now - start > 10s) {
      REXGPU_WARN("Metal: the shader store did not start loading; starting the title anyway");
      return;
    }
    if (progress) {
      progress(sample.storage_requests_done, sample.storage_requests);
    }
    if (now - last_log >= 5s) {
      REXGPU_INFO("Metal: building stored shaders, {} of {} after {:.0f} s; backlog {}",
                  sample.storage_requests_done, sample.storage_requests, seconds,
                  sample.queued - sample.finished);
      last_log = now;
    }
    std::this_thread::sleep_for(20ms);
  }
}

// Each game has a folder of its own when the app names one.
std::filesystem::path ShaderStorageRoot() {
  if (const char* folder = std::getenv("REX_METAL_CACHE"); folder && *folder) {
    return folder;
  }
  NSArray<NSString*>* caches =
      NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES);
  if (caches.count == 0) {
    return {};
  }
  return std::filesystem::path([caches[0] fileSystemRepresentation]) / "rexgpu-xenos-metal";
}

class MetalDriver final : public rex::gpu::IXenosGraphicsDriver {
 public:
  std::string_view GetName() const override { return "metal"; }

  static MetalDriver* Current() { return current_; }

  // UI thread.
  void SetFillDisplay(bool fill) {
    g_fill_display.store(fill, std::memory_order_relaxed);
    if (window_) {
      window_->RefreshSurfaceSize();
    }
  }

#if TARGET_OS_IPHONE
  // UI thread. The place of the picture in the window, in points, and whether it fills that place
  // whatever its shape.
  void SetPictureFrame(CGRect frame, bool fill) {
    if (!view_ || CGRectIsEmpty(frame)) {
      return;
    }
    view_.autoresizingMask = UIViewAutoresizingNone;
    const bool fills = g_fill_picture_frame.exchange(fill, std::memory_order_relaxed);
    if (CGRectEqualToRect(view_.frame, frame) && fills == fill) {
      return;
    }
    view_.frame = frame;
    if (window_) {
      window_->RefreshSurfaceSize();
    }
    REXGPU_INFO("Metal: picture at {:.0f},{:.0f}, {:.0f} x {:.0f} points", frame.origin.x, frame.origin.y,
                frame.size.width, frame.size.height);
  }
#endif

  rex::Result<void> Initialize(rex::IDriverContext& context) override {
    context_ = &context;
    current_ = this;
    static std::once_flag logging_once;
    std::call_once(logging_once, [] {
      xe::InitializeLogging("rexgpu-xenos-metal");
    });
    ApplyRendererOptions();
    return {};
  }

  void Shutdown() override {
    DetachTitle();
    window_.reset();
    app_context_.reset();
    view_ = nil;
    context_ = nullptr;
    current_ = nullptr;
  }

  rex::Result<void> SetSurface(const rex::NativeWindow& window) override {
#if TARGET_OS_IPHONE
    // A view's backing layer names that view as its delegate.
    CAMetalLayer* layer = (__bridge CAMetalLayer*)window.layer;
    if (window.type != rex::NativeWindow::Type::kUIKit || !layer ||
        ![layer.delegate isKindOfClass:[UIView class]]) {
      return rex::Err(rex::ErrorCategory::kRuntime,
                      "The Metal driver needs a UIKit window with a Metal view");
    }
    UIView* whole = (UIView*)layer.delegate;
    whole.backgroundColor = [UIColor blackColor];
    view_ = [[XenithPictureView alloc] initWithFrame:whole.bounds];
    view_.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    view_.userInteractionEnabled = NO;
    [whole insertSubview:view_ atIndex:0];
    [view_ release];  // the window's view keeps it
    AnswerDrawableAspectRatio(view_);
#else
    if (window.type != rex::NativeWindow::Type::kCocoa || !window.window) {
      return rex::Err(rex::ErrorCategory::kRuntime, "The Metal driver needs a Cocoa window");
    }
    view_ = [(__bridge NSWindow*)window.window contentView];
#endif
    app_context_ = std::make_unique<HostedAppContext>();
    window_ = std::make_unique<HostedWindow>(*app_context_, view_);
    window_->Open();
    return {};
  }

  rex::Result<void> AttachTitle(const rex::TitleInfo& info, rex::IPhysicalMemory& memory,
                                rex::IPhysicalWriteWatch& watch,
                                rex::IGuestInterrupts& interrupts) override {
    host_ = std::make_unique<Host>(info, memory, watch, interrupts);
    if (!host_->IsValid()) {
      host_.reset();
      return rex::Err(rex::ErrorCategory::kRuntime, "Guest physical memory is not mapped whole");
    }
    xe::set_gpu_host(host_.get());
    memory_ = std::make_unique<xe::Memory>();
    processor_ = std::make_unique<xe::cpu::Processor>(memory_.get());
    kernel_state_ = std::make_unique<xe::kernel::KernelState>(memory_.get());

    if (cvars::metal_prebuild_stored_pipelines) {
      // The compile threads are made at setup only when asynchronous compilation is on.
      g_async_after_prebuild = cvars::async_shader_compilation;
      cvars::async_shader_compilation = true;
    }
    graphics_system_ = std::make_unique<HostedGraphicsSystem>();
    // No app context: the presenter is made here, as nothing pumps the UI thread during attach.
    if (XFAILED(graphics_system_->Setup(processor_.get(), kernel_state_.get(), nullptr,
                                        window_ != nullptr))) {
      DetachTitle();
      return rex::Err(rex::ErrorCategory::kRuntime, "The Metal graphics system did not start");
    }
    // The host owns the guest callback. Any address makes the renderer deliver interrupts.
    graphics_system_->SetInterruptCallback(1, 0);
    xe::ui::Presenter::SetGuestOutputRefreshObserver(&OnGuestOutputRefreshed);

    if (const std::filesystem::path shader_root = ShaderStorageRoot(); !shader_root.empty()) {
      if (cvars::metal_prebuild_stored_pipelines) {
        // Queued on the command processor thread ahead of any guest command, and blocking there:
        // the guest's first draw waits for the whole rebuild, which runs on the compile threads.
        // This thread (and the app's UI) is not held, so the app can show the progress.
        g_prebuild_active.store(true, std::memory_order_relaxed);
        xe::gpu::CommandProcessor* processor = graphics_system_->command_processor();
        const rex::u32 title_id = info.title_id;
        processor->CallInThread([processor, shader_root, title_id] {
          const auto start = std::chrono::steady_clock::now();
          processor->InitializeShaderStorage(shader_root, title_id, true, [start] {
            cvars::async_shader_compilation = g_async_after_prebuild;
            g_prebuild_active.store(false, std::memory_order_relaxed);
            REXGPU_INFO("Metal: stored shaders and pipelines prebuilt in {} ms",
                        std::chrono::duration_cast<std::chrono::milliseconds>(
                            std::chrono::steady_clock::now() - start)
                            .count());
          });
        });
      } else {
        const uint32_t generation = xe::gpu::metal::SampleCompileActivity().storage_generation;
        graphics_system_->InitializeShaderStorage(shader_root, info.title_id, false);
        if (ShaderPrebuildRequested()) {
          AwaitStoredShaders(generation);
        }
      }
    }

    if (g_gpu_gate.IsClosed()) {
      QueuePark();
    }

    if (window_ && graphics_system_->presenter()) {
      xe::ui::Presenter* presenter = graphics_system_->presenter();
      RunOnUIThread([this, presenter] {
        window_->SetPresenter(presenter);
        presenter->AddUIDrawerFromUIThread(&overlay_drawer_, 0);
      });
    }
    return {};
  }

  void DetachTitle() override {
    if (!graphics_system_) {
      return;
    }
    g_prebuild_shaders.store(false, std::memory_order_relaxed);  // the next game asks for itself
    g_frame_interval_ns.store(0, std::memory_order_relaxed);
    cvars::metal_presenter_use_metalfx = false;
    g_prebuild_progress.store(nullptr, std::memory_order_relaxed);
    host_->Close();
    g_gpu_gate.Open();  // A parked command processor could not end.
    xe::ui::Presenter::SetGuestOutputRefreshObserver(nullptr);
    if (window_) {
      RunOnUIThread([this] {
        if (xe::ui::Presenter* presenter = graphics_system_->presenter()) {
          presenter->RemoveUIDrawerFromUIThread(&overlay_drawer_);
        }
        window_->SetPresenter(nullptr);
      });
    }
    graphics_system_->Shutdown();
    graphics_system_.reset();
    kernel_state_.reset();
    processor_.reset();
    memory_.reset();
    xe::set_gpu_host(nullptr);
    host_.reset();
  }

  rex::gpu::FrameStatus WaitForFrame(rex::u32 timeout_ms) override {
    std::unique_lock lock(g_frame_mutex);
    g_frame_signal.wait_for(lock, std::chrono::milliseconds(timeout_ms),
                            [this] { return g_swap_count != swap_seen_; });
    rex::gpu::FrameStatus status;
    status.new_frame = g_swap_count != swap_seen_;
    swap_seen_ = g_swap_count;
    return status;
  }

  void ResizeSurface(rex::u32 width, rex::u32 height) override {
    if (window_) {
      window_->Resize(width, height);
    }
  }

  bool CaptureGuestPicture(xe::ui::RawImage& image) {
    xe::ui::Presenter* presenter = graphics_system_ ? graphics_system_->presenter() : nullptr;
    return presenter && presenter->CaptureGuestOutput(image);
  }

  // From the thread that calls AttachTitle and DetachTitle.
  void SetPaused(bool paused) {
    if (!paused) {
      if (g_gpu_gate.IsClosed()) {
        g_gpu_gate.Open();
        REXGPU_INFO("Metal: GPU work resumed");
      }
      return;
    }
    if (g_gpu_gate.IsClosed()) {
      return;
    }
    g_gpu_gate.Close();
    if (!graphics_system_) {
      return;
    }
    QueuePark();
    const auto start = std::chrono::steady_clock::now();
    // Longer would risk the system ending the app for not going to the background in time.
    const bool idle = g_gpu_gate.WaitUntilIdle(std::chrono::milliseconds(1000));
    REXGPU_INFO("Metal: GPU work paused, {} after {} ms", idle ? "idle" : "still busy",
                std::chrono::duration_cast<std::chrono::milliseconds>(
                    std::chrono::steady_clock::now() - start)
                    .count());
  }

  bool BeginPresent() override {
    if (!window_ || !g_gpu_gate.BeginPresent()) {
      return false;
    }
    app_context_->Pump();
    return true;
  }
  void EndPresent() override {
    if (window_) {
      // The host's present thread has no autorelease pool: without this one the drawable, command
      // buffer and descriptors of every picture stay in memory.
      @autoreleasepool {
        // The draw data lives only until the host's next overlay frame, so it is drawn now.
        window_->Paint(overlay_drawer_.HasDrawData());
      }
    }
    overlay_drawer_.SetDrawData(nullptr);
    g_gpu_gate.EndPresent();
  }
  void RenderOverlays(ImDrawData& draw_data) override { overlay_drawer_.SetDrawData(&draw_data); }

  void InitializeRingBuffer(rex::u32 address, rex::u32 size_log2) override {
    graphics_system_->InitializeRingBuffer(address, size_log2);
  }
  void EnableReadPointerWriteBack(rex::u32 address, rex::u32 block_size_log2) override {
    graphics_system_->EnableReadPointerWriteBack(address, block_size_log2);
  }
  rex::u32 ReadRegister(rex::u32 index) override {
    return graphics_system_->ReadRegisterIndex(index);
  }
  void WriteRegister(rex::u32 index, rex::u32 value) override {
    graphics_system_->WriteRegisterIndex(index, value);
  }

 private:
  void QueuePark() {
    auto* provider =
        static_cast<xe::ui::metal::MetalProvider*>(graphics_system_->provider());
    graphics_system_->command_processor()->CallInThread(
        [queue = provider->GetCommandQueue()] { g_gpu_gate.Park(queue); });
  }

  void RunOnUIThread(rex::MoveOnlyFunction<void()> fn) {
    if (auto ran = context_->RunOnUIThread(std::move(fn)); !ran) {
      XELOGE("UI thread call failed: {}", ran.error().message);
    }
  }

  static inline MetalDriver* current_ = nullptr;
  rex::IDriverContext* context_ = nullptr;
  HostView* view_ = nil;
  std::unique_ptr<HostedAppContext> app_context_;
  std::unique_ptr<HostedWindow> window_;
  OverlayDrawer overlay_drawer_;
  std::unique_ptr<Host> host_;
  std::unique_ptr<xe::Memory> memory_;
  std::unique_ptr<xe::cpu::Processor> processor_;
  std::unique_ptr<xe::kernel::KernelState> kernel_state_;
  std::unique_ptr<HostedGraphicsSystem> graphics_system_;
  uint64_t swap_seen_ = 0;
};

std::unique_ptr<rex::IDriver> CreateDriver() {
  return std::make_unique<MetalDriver>();
}

constexpr std::array<rex::InterfaceType, 1> kRequired = {rex::gpu::IGraphicsSystem::kInterface};

constexpr std::array<rex::DriverRegistration, 1> kDrivers = {rex::DriverRegistration{
    rex::DriverType::kGraphics, "metal", rex::GraphicsFamily::kXenos, &CreateDriver}};

}  // namespace

class MetalXenosProvider final : public rex::IModule, public rex::IDriverModule {
 public:
  REX_MODULE_SERVES(::rex::IDriverModule)

  std::string_view GetName() const override { return "rexgpu-xenos-metal"; }
  std::span<const rex::InterfaceType> GetRequiredInterfaces() const override { return kRequired; }
  [[nodiscard]] rex::Result<void> Connect(rex::IInterfaceFactory& factory) override {
    (void)factory;
    return {};
  }
  void Disconnect() override {}
  [[nodiscard]] rex::Result<void> Init() override { return {}; }
  void Shutdown() override {}
  rex::IInterface* QueryInterface(std::string_view name, rex::u32 version) override {
    return rex::FindModuleInterface<rex::IDriverModule>(*this, name, version);
  }
  std::span<const rex::DriverRegistration> GetDrivers() const override { return kDrivers; }
};

}  // namespace hosted::metal

// For the app's own HUD and display controls, which find these by name.
extern "C" __attribute__((visibility("default"))) uint64_t RexMetalGpuBusyNanoseconds() {
  return xe::gpu::metal::gpu_timing.busy_ns.load(std::memory_order_relaxed);
}

// Shaders and pipelines waiting to compile, which is when the picture stutters.
extern "C" __attribute__((visibility("default"))) uint64_t RexMetalShaderBacklog() {
  const xe::gpu::metal::CompileActivitySample sample = xe::gpu::metal::SampleCompileActivity();
  return sample.queued > sample.finished ? sample.queued - sample.finished : 0;
}

// While the stored shaders and pipelines are rebuilt before the first draw: true, with the
// requests done and the total known so far (which can still grow while the rebuild queues them).
extern "C" __attribute__((visibility("default"))) bool RexMetalShaderPrebuildProgress(
    uint64_t* done, uint64_t* total) {
  if (!hosted::metal::g_prebuild_active.load(std::memory_order_relaxed)) {
    return false;
  }
  const xe::gpu::metal::CompileActivitySample sample = xe::gpu::metal::SampleCompileActivity();
  *done = sample.storage_requests_done;
  *total = std::max({sample.storage_requests, sample.storage_total, sample.storage_requests_done});
  return true;
}

// Before the title launches: build every stored shader before the game starts, calling progress
// (from the thread that launches the title) with requests done and requested until it is finished.
extern "C" __attribute__((visibility("default"))) void RexMetalSetShaderPrebuild(
    bool enabled, void (*progress)(uint64_t done, uint64_t total)) {
  hosted::metal::g_prebuild_progress.store(progress, std::memory_order_relaxed);
  hosted::metal::g_prebuild_shaders.store(enabled, std::memory_order_relaxed);
}

extern "C" __attribute__((visibility("default"))) bool RexMetalGetFillDisplay() {
  return hosted::metal::g_fill_display.load(std::memory_order_relaxed);
}

// UI thread only. False when no Metal driver is running.
extern "C" __attribute__((visibility("default"))) bool RexMetalSetFillDisplay(bool fill) {
  hosted::metal::MetalDriver* driver = hosted::metal::MetalDriver::Current();
  if (!driver) {
    return false;
  }
  driver->SetFillDisplay(fill);
  return true;
}

#if TARGET_OS_IPHONE
extern "C" __attribute__((visibility("default"))) void RexMetalSetPictureFrame(double x, double y, double width,
                                                                              double height, bool fill) {
  if (hosted::metal::MetalDriver* driver = hosted::metal::MetalDriver::Current()) {
    driver->SetPictureFrame(CGRectMake(x, y, width, height), fill);
  }
}
#endif

// Stops GPU work and waits for the renderer to be idle, or lets it go on. Main thread only. The
// app calls it when it stops being active and when it is active again.
extern "C" __attribute__((visibility("default"))) void RexMetalSetPaused(bool paused) {
  if (hosted::metal::MetalDriver* driver = hosted::metal::MetalDriver::Current()) {
    driver->SetPaused(paused);
  }
}

// Pictures a second the game may show at most, or 0 for as many as it likes.
extern "C" __attribute__((visibility("default"))) void RexMetalSetFrameLimit(double fps) {
  hosted::metal::g_frame_interval_ns.store(fps > 0 ? int64_t(1e9 / fps) : 0, std::memory_order_relaxed);
}

// Whether MetalFX enlarges the picture to the screen's size instead of plain filtering. It makes the picture sharper
// and costs GPU time for every picture.
extern "C" __attribute__((visibility("default"))) void RexMetalSetUpscaling(bool metalfx) {
  cvars::metal_presenter_use_metalfx = metalfx;
}

extern "C" int stbi_write_png(const char*, int, int, int, const void*, int);

// Saves the game's current picture as a PNG, without anything drawn over it. On the Mac it is also how tests take
// screenshots, which needs neither the window in front nor permission to record the screen.
extern "C" __attribute__((visibility("default"))) bool RexMetalSaveGuestPicture(const char* path) {
  hosted::metal::MetalDriver* driver = hosted::metal::MetalDriver::Current();
  xe::ui::RawImage image;
  if (!driver || !driver->CaptureGuestPicture(image)) {
    return false;
  }
  for (size_t i = 3; i < image.data.size(); i += 4) {
    image.data[i] = 0xFF;
  }
  return stbi_write_png(path, int(image.width), int(image.height), 4, image.data.data(),
                        int(image.stride)) != 0;
}

REX_DECLARE_MODULE(hosted::metal::MetalXenosProvider)

namespace xe::ui::metal {
// From patches/presenter-lost-signal.patch: the picture check of REX_METAL_PICTURE_CHECK=1.
void ReportPictureCheck(const std::string& line) { REXGPU_INFO("Metal: {}", line); }
}  // namespace xe::ui::metal
