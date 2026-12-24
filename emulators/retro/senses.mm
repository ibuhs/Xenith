// What the DS and 3DS have besides buttons: the phone's motion and microphone, given to a core that asks for them, and
// the memory for a core that makes code while it runs.

#import <CoreMotion/CoreMotion.h>

#import "retro.h"

#include "../XenithJITRoom.h"

namespace xr {

// ---- Motion -----------------------------------------------------------------------------------------------------------

namespace {

CMMotionManager* g_motion;
std::array<std::atomic<float>, 6> g_moved;  // as RETRO_SENSOR_ACCELEROMETER_X to RETRO_SENSOR_GYROSCOPE_Z

bool SetSensor(unsigned port, enum retro_sensor_action action, unsigned) {
  const bool on = action == RETRO_SENSOR_ACCELEROMETER_ENABLE || action == RETRO_SENSOR_GYROSCOPE_ENABLE;
  if (port || (!on && action != RETRO_SENSOR_ACCELEROMETER_DISABLE && action != RETRO_SENSOR_GYROSCOPE_DISABLE)) {
    return false;
  }
  if (on) {
    dispatch_async(dispatch_get_main_queue(), ^{
      if (!g_motion) {
        g_motion = [CMMotionManager new];
        g_motion.deviceMotionUpdateInterval = 1.0 / 60;
      }
      if (g_run && g_motion.deviceMotionAvailable && !g_motion.deviceMotionActive) {
        [g_motion startDeviceMotionUpdatesToQueue:[NSOperationQueue new] withHandler:^(CMDeviceMotion* now, NSError*) {
          if (!now) {
            return;
          }
          const double values[6] = {now.gravity.x + now.userAcceleration.x, now.gravity.y + now.userAcceleration.y,
                                    now.gravity.z + now.userAcceleration.z, now.rotationRate.x, now.rotationRate.y, now.rotationRate.z};
          for (size_t i = 0; i < 6; ++i) {
            g_moved[i] = float(values[i]);
          }
        }];
      }
    });
  }
  return true;
}
float GetSensor(unsigned port, unsigned id) {
  return port || id > RETRO_SENSOR_GYROSCOPE_Z ? 0 : g_moved[id - RETRO_SENSOR_ACCELEROMETER_X].load();
}

// ---- Microphone ----

struct Heard {
  std::mutex lock;
  std::deque<int16_t> samples;
  std::atomic<bool> on{false};
};
Heard g_heard;
AVAudioEngine* g_listener;
constexpr unsigned kMicRate = 44100;

void StopListening() {
  [g_listener.inputNode removeTapOnBus:0];
  [g_listener stop];
  g_listener = nil;
}

void Listen() {  // the main thread
  if (g_listener || !g_run || !g_heard.on) {
    return;
  }
  [AVAudioApplication requestRecordPermissionWithCompletionHandler:^(BOOL granted) {
    dispatch_async(dispatch_get_main_queue(), ^{
      if (!g_run || !g_heard.on || g_listener) {
        return;
      }
      if (!granted) {
        [g_screen say:@"Xenith may not use the microphone. Allow it in the Settings app." picture:nil];
        return;
      }
      AVAudioSession* session = AVAudioSession.sharedInstance;
      [session setCategory:AVAudioSessionCategoryPlayAndRecord
                      mode:AVAudioSessionModeDefault
                   options:AVAudioSessionCategoryOptionDefaultToSpeaker | AVAudioSessionCategoryOptionAllowBluetoothA2DP
                     error:nil];
      AVAudioEngine* engine = [AVAudioEngine new];
      AVAudioFormat* from = [engine.inputNode outputFormatForBus:0];
      if (from.sampleRate <= 0 || !from.channelCount) {
        Trace(@"no microphone");
        return;
      }
      __block double at = 0;
      const double step = from.sampleRate / kMicRate;
      [engine.inputNode installTapOnBus:0 bufferSize:1024 format:from block:^(AVAudioPCMBuffer* buffer, AVAudioTime*) {
        const float* data = buffer.floatChannelData ? buffer.floatChannelData[0] : nullptr;
        if (!data) {
          return;
        }
        std::lock_guard guard(g_heard.lock);
        for (; at < buffer.frameLength; at += step) {
          g_heard.samples.push_back(int16_t(std::clamp(data[size_t(at)], -1.0f, 1.0f) * 32767));
        }
        at -= buffer.frameLength;
        while (g_heard.samples.size() > kMicRate / 5) {  // no more than a fifth of a second behind
          g_heard.samples.pop_front();
        }
      }];
      NSError* error = nil;
      if (![engine startAndReturnError:&error]) {
        Trace([@"no microphone: " stringByAppendingString:error.localizedDescription ?: @"?"]);
        [engine.inputNode removeTapOnBus:0];
        return;
      }
      g_listener = engine;
      Trace(@"the game listens to the microphone");
    });
  }];
}

retro_microphone_t* OpenMic(const retro_microphone_params_t*) { return reinterpret_cast<retro_microphone_t*>(&g_heard); }
bool MicState(retro_microphone_t*, bool on) {
  if (g_heard.on.exchange(on) != on) {
    dispatch_async(dispatch_get_main_queue(), ^{ on ? Listen() : StopListening(); });
  }
  return true;
}
void CloseMic(retro_microphone_t* mic) { MicState(mic, false); }
bool MicParams(const retro_microphone_t*, retro_microphone_params_t* params) {
  params->rate = kMicRate;
  return true;
}
bool MicOn(const retro_microphone_t*) { return g_heard.on; }
int ReadMic(retro_microphone_t*, int16_t* samples, size_t count) {
  std::lock_guard guard(g_heard.lock);
  for (size_t i = 0; i < count; ++i) {  // silence where there is nothing
    samples[i] = g_heard.samples.empty() ? 0 : g_heard.samples.front();
    if (!g_heard.samples.empty()) {
      g_heard.samples.pop_front();
    }
  }
  return int(count);
}

}  // namespace

bool Senses(unsigned command, void* data) {
  if (command == RETRO_ENVIRONMENT_GET_SENSOR_INTERFACE) {
    *static_cast<retro_sensor_interface*>(data) = {SetSensor, GetSensor};
    return true;
  }
  if (command == RETRO_ENVIRONMENT_GET_MICROPHONE_INTERFACE) {
    auto& mic = *static_cast<retro_microphone_interface*>(data);
    mic = {RETRO_MICROPHONE_INTERFACE_VERSION, OpenMic, CloseMic, MicParams, MicState, MicOn, ReadMic};
    return true;
  }
  return false;
}

void StopSenses() {
  [g_motion stopDeviceMotionUpdates];
  g_heard.on = false;
  StopListening();
}

// ---- The code region -------------------------------------------------------------------------------------------------

// Whether the core's region is ready to use. It is the core's turn in Xenith's room then.
bool CodeReady(const CoreKind& kind) {
  size_t size = size_t(kind.code_mb) << 20;
  void* start = XenithRoomBorrow(&size, kind.code_name);
  return start && size >= size_t(kind.code_mb) << 20 && XenithRoomPrepared(start, size);
}

// Whether there is a region at all, for which a debugger is worth asking.
bool CodeRoom(const CoreKind& kind) {
  size_t size = size_t(kind.code_mb) << 20;
  return XenithRoomBorrow(&size, kind.code_name) && size >= size_t(kind.code_mb) << 20;
}

// With the debugger attached.
bool PrepareCode(const CoreKind& kind) {
  size_t size = size_t(kind.code_mb) << 20;
  void* start = XenithRoomBorrow(&size, kind.code_name);
  return start && XenithRoomPrepare(start, size);
}

void LetDebuggerGo() { XenithRoomLetGo(); }

}  // namespace xr
