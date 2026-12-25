// The picture of a core that draws with the phone's graphics chip (Azahar and Beetle PSX, through Vulkan and MoltenVK). The core makes
// its image on our Vulkan device; each finished one is copied into memory the program can read and goes the same way as
// every other core's picture from there, so shaders, screenshots, states and skins need not know.
//
// Everything here is the game's thread's, except what the core calls from threads of its own (the queue's lock).

#import "retro.h"

#include <Accelerate/Accelerate.h>
#include <dlfcn.h>

#define VK_NO_PROTOTYPES
#include "vulkan/libretro_vulkan.h"

namespace xr {
namespace {

constexpr uint32_t kSlots = 3;  // pictures under way at once

#define INSTANCE_FUNCTIONS(X)                                                                                         \
  X(vkDestroyInstance) X(vkEnumeratePhysicalDevices) X(vkGetPhysicalDeviceMemoryProperties)                          \
  X(vkGetPhysicalDeviceProperties) X(vkGetPhysicalDeviceQueueFamilyProperties) X(vkGetPhysicalDeviceFeatures)        \
  X(vkCreateDevice) X(vkGetDeviceProcAddr) X(vkDestroyDevice) X(vkDeviceWaitIdle) X(vkGetDeviceQueue)                \
  X(vkCreateCommandPool) X(vkDestroyCommandPool) X(vkAllocateCommandBuffers) X(vkBeginCommandBuffer)                 \
  X(vkEndCommandBuffer) X(vkCreateFence) X(vkDestroyFence) X(vkWaitForFences) X(vkResetFences) X(vkGetFenceStatus)   \
  X(vkCreateBuffer) X(vkDestroyBuffer) X(vkGetBufferMemoryRequirements) X(vkAllocateMemory) X(vkFreeMemory)          \
  X(vkBindBufferMemory) X(vkMapMemory) X(vkInvalidateMappedMemoryRanges) X(vkCmdPipelineBarrier)                     \
  X(vkCmdCopyImageToBuffer) X(vkQueueSubmit)
#define X(name) PFN_##name name;
INSTANCE_FUNCTIONS(X)
#undef X

struct Slot {
  VkCommandBuffer commands = VK_NULL_HANDLE;
  VkFence fence = VK_NULL_HANDLE;
  VkBuffer buffer = VK_NULL_HANDLE;
  VkDeviceMemory memory = VK_NULL_HANDLE;
  uint8_t* bytes = nullptr;
  size_t size = 0;
  bool busy = false;   // given to the chip, its fence not waited for yet
  bool shown = true;   // its picture has gone on
  VkFormat format = VK_FORMAT_R8G8B8A8_UNORM;
  unsigned width = 0, height = 0;
  uint64_t number = 0;
};

struct Hardware {
  retro_hw_render_callback asked{};
  const retro_hw_render_context_negotiation_interface_vulkan* negotiation = nullptr;
  bool wanted = false, open = false;
  PFN_vkGetInstanceProcAddr address = nullptr;
  VkInstance instance = VK_NULL_HANDLE;
  retro_vulkan_context context{};
  VkCommandPool pool = VK_NULL_HANDLE;
  std::array<Slot, kSlots> slots;
  uint32_t slot = 0;
  uint64_t number = 0, last = 0;  // pictures; the newest that went on
  std::recursive_mutex queue;
  retro_hw_render_interface_vulkan interface{};
  // What the core said for the next picture:
  const retro_vulkan_image* image = nullptr;
  std::vector<VkSemaphore> wait;
  std::vector<VkCommandBuffer> commands;
  VkSemaphore signal = VK_NULL_HANDLE;
};
Hardware g_hw;

bool Failed(VkResult result, const char* what) {
  if (result == VK_SUCCESS) {
    return false;
  }
  Trace([NSString stringWithFormat:@"Vulkan: %s: %d", what, int(result)]);
  return true;
}

// ---- What the core calls ----

void SetImage(void*, const retro_vulkan_image* image, uint32_t count, const VkSemaphore* semaphores, uint32_t) {
  g_hw.image = image;
  g_hw.wait.assign(semaphores, semaphores + count);
}
uint32_t SyncIndex(void*) { return g_hw.slot; }
uint32_t SyncMask(void*) { return (1u << kSlots) - 1; }
void SetCommands(void*, uint32_t count, const VkCommandBuffer* commands) { g_hw.commands.assign(commands, commands + count); }
void SetSignal(void*, VkSemaphore semaphore) { g_hw.signal = semaphore; }
void LockQueue(void*) { g_hw.queue.lock(); }
void UnlockQueue(void*) { g_hw.queue.unlock(); }

bool Short(VkFormat format) {
  return format == VK_FORMAT_A1R5G5B5_UNORM_PACK16 || format == VK_FORMAT_R5G5B5A1_UNORM_PACK16 ||
         format == VK_FORMAT_R5G6B5_UNORM_PACK16;
}

// A finished picture goes on: it is copied to where the screen takes it from.
void Show(Slot& slot) {
  if (slot.shown || slot.number < g_hw.last) {
    slot.shown = true;
    return;
  }
  slot.shown = true;
  g_hw.last = slot.number;
  VkMappedMemoryRange range{VK_STRUCTURE_TYPE_MAPPED_MEMORY_RANGE, nullptr, slot.memory, 0, VK_WHOLE_SIZE};
  vkInvalidateMappedMemoryRanges(g_hw.context.device, 1, &range);
  std::lock_guard guard(g_run->lock);
  g_run->picture.resize(size_t(slot.width) * slot.height);
  if (Short(slot.format)) {  // 16 bits a pixel (Beetle PSX)
    const auto* from = reinterpret_cast<const uint16_t*>(slot.bytes);
    const auto wide = [](uint32_t five) { return five << 3 | five >> 2; };
    const bool green6 = slot.format == VK_FORMAT_R5G6B5_UNORM_PACK16;
    const unsigned lowest = slot.format == VK_FORMAT_R5G5B5A1_UNORM_PACK16 ? 1 : 0;
    for (uint32_t& to : g_run->picture) {
      const uint32_t p = uint32_t(*from++) >> lowest;
      const uint32_t low = wide(p & 31), high = wide(green6 ? p >> 11 : p >> 10 & 31);
      const uint32_t green = green6 ? (p >> 5 & 63) << 2 | (p >> 9 & 3) : wide(p >> 5 & 31);
      to = 0xFF000000u | high << 16 | green << 8 | low;
    }
  } else if (slot.format != VK_FORMAT_B8G8R8A8_UNORM && slot.format != VK_FORMAT_B8G8R8A8_SRGB) {
    vImage_Buffer from{slot.bytes, slot.height, slot.width, size_t(slot.width) * 4};
    vImage_Buffer to{g_run->picture.data(), slot.height, slot.width, size_t(slot.width) * 4};
    const uint8_t order[4] = {2, 1, 0, 3};
    vImagePermuteChannels_ARGB8888(&from, &to, order, kvImageNoFlags);
  } else {
    memcpy(g_run->picture.data(), slot.bytes, g_run->picture.size() * 4);
  }
  g_run->width = slot.width;
  g_run->height = slot.height;
  ++g_run->pictures;
}

void Finish(Slot& slot) {  // waits for it
  if (!slot.busy) {
    return;
  }
  vkWaitForFences(g_hw.context.device, 1, &slot.fence, VK_TRUE, UINT64_MAX);
  slot.busy = false;
  Show(slot);
}
void WaitIndex(void*) { Finish(g_hw.slots[g_hw.slot]); }

VkInstance MakeInstance(void*, const VkInstanceCreateInfo* info) {
  const auto create = reinterpret_cast<PFN_vkCreateInstance>(g_hw.address(VK_NULL_HANDLE, "vkCreateInstance"));
  VkInstance instance = VK_NULL_HANDLE;
  return create && !Failed(create(info, nullptr, &instance), "instance") ? instance : VK_NULL_HANDLE;
}
VkDevice MakeDevice(VkPhysicalDevice gpu, void*, const VkDeviceCreateInfo* info) {
  VkDevice device = VK_NULL_HANDLE;
  return Failed(vkCreateDevice(gpu, info, nullptr, &device), "device") ? VK_NULL_HANDLE : device;
}

bool OpenDevice(VkPhysicalDevice gpu) {
  const auto* core = g_hw.negotiation;
  if (core && core->interface_version >= 2 && core->create_device2) {
    if (core->create_device2(&g_hw.context, g_hw.instance, gpu, VK_NULL_HANDLE, g_hw.address, MakeDevice, nullptr)) {
      return true;
    }
  } else if (core && core->create_device) {
    const VkPhysicalDeviceFeatures none{};
    if (core->create_device(&g_hw.context, g_hw.instance, gpu, VK_NULL_HANDLE, g_hw.address, nullptr, 0, nullptr, 0, &none)) {
      return true;
    }
  }
  // One of our own, with all the chip can do.
  uint32_t count = 0;
  vkGetPhysicalDeviceQueueFamilyProperties(gpu, &count, nullptr);
  std::vector<VkQueueFamilyProperties> families(count);
  vkGetPhysicalDeviceQueueFamilyProperties(gpu, &count, families.data());
  constexpr VkQueueFlags both = VK_QUEUE_GRAPHICS_BIT | VK_QUEUE_COMPUTE_BIT;
  uint32_t family = 0;
  while (family < count && (families[family].queueFlags & both) != both) {
    ++family;
  }
  VkPhysicalDeviceFeatures features;
  vkGetPhysicalDeviceFeatures(gpu, &features);
  const float priority = 1;
  const VkDeviceQueueCreateInfo queue{VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, nullptr, 0, family, 1, &priority};
  VkDeviceCreateInfo info{VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO};
  info.queueCreateInfoCount = 1;
  info.pQueueCreateInfos = &queue;
  info.pEnabledFeatures = &features;
  g_hw.context = {gpu, family < count ? MakeDevice(gpu, nullptr, &info) : VK_NULL_HANDLE, VK_NULL_HANDLE, family, VK_NULL_HANDLE, family};
  if (!g_hw.context.device) {
    return false;
  }
  vkGetDeviceQueue(g_hw.context.device, family, 0, &g_hw.context.queue);
  return true;
}

// Room for a picture that the program can read.
bool MakeRoom(Slot& slot, size_t size) {
  if (slot.size >= size) {
    return true;
  }
  const VkDevice device = g_hw.context.device;
  vkDestroyBuffer(device, slot.buffer, nullptr);
  vkFreeMemory(device, slot.memory, nullptr);
  slot.buffer = VK_NULL_HANDLE;
  slot.memory = VK_NULL_HANDLE;
  slot.size = 0;
  VkBufferCreateInfo buffer{VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO};
  buffer.size = size;
  buffer.usage = VK_BUFFER_USAGE_TRANSFER_DST_BIT;
  if (Failed(vkCreateBuffer(device, &buffer, nullptr, &slot.buffer), "buffer")) {
    return false;
  }
  VkMemoryRequirements needs;
  vkGetBufferMemoryRequirements(device, slot.buffer, &needs);
  VkPhysicalDeviceMemoryProperties kinds;
  vkGetPhysicalDeviceMemoryProperties(g_hw.context.gpu, &kinds);
  uint32_t best = UINT32_MAX;
  for (uint32_t i = 0; i < kinds.memoryTypeCount; ++i) {
    const VkMemoryPropertyFlags has = kinds.memoryTypes[i].propertyFlags;
    if (!(needs.memoryTypeBits >> i & 1) || !(has & VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT)) {
      continue;
    }
    if (best == UINT32_MAX || (has & VK_MEMORY_PROPERTY_HOST_CACHED_BIT)) {  // reading memory that is not cached is slow
      best = i;
    }
  }
  VkMemoryAllocateInfo memory{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, nullptr, needs.size, best};
  void* bytes = nullptr;
  if (best == UINT32_MAX || Failed(vkAllocateMemory(device, &memory, nullptr, &slot.memory), "memory") ||
      Failed(vkBindBufferMemory(device, slot.buffer, slot.memory, 0), "bind") ||
      Failed(vkMapMemory(device, slot.memory, 0, VK_WHOLE_SIZE, 0, &bytes), "map")) {
    return false;
  }
  slot.bytes = static_cast<uint8_t*>(bytes);
  slot.size = size;
  return true;
}

void Barrier(VkCommandBuffer commands, const retro_vulkan_image& image, VkImageLayout from, VkImageLayout to, VkAccessFlags before,
             VkAccessFlags after, VkPipelineStageFlags first, VkPipelineStageFlags second) {
  VkImageMemoryBarrier barrier{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER};
  barrier.srcAccessMask = before;
  barrier.dstAccessMask = after;
  barrier.oldLayout = from;
  barrier.newLayout = to;
  barrier.srcQueueFamilyIndex = barrier.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
  barrier.image = image.create_info.image;
  barrier.subresourceRange = image.create_info.subresourceRange;
  vkCmdPipelineBarrier(commands, first, second, 0, 0, nullptr, 0, nullptr, 1, &barrier);
}

}  // namespace

// ---- For the player ----

bool HardwareAsked(retro_hw_render_callback* asked) {
  if (asked->context_type != RETRO_HW_CONTEXT_VULKAN) {
    return false;
  }
  g_hw.asked = *asked;
  g_hw.wanted = true;
  return true;
}

void HardwareNegotiation(const void* interface) {
  const auto* core = static_cast<const retro_hw_render_context_negotiation_interface_vulkan*>(interface);
  g_hw.negotiation = core && core->interface_type == RETRO_HW_RENDER_CONTEXT_NEGOTIATION_INTERFACE_VULKAN ? core : nullptr;
}

const void* HardwareInterface() { return g_hw.open ? &g_hw.interface : nullptr; }

// After the core has loaded the game: the device, and the core is told that it is there.
bool HardwareOpen() {
  if (!g_hw.wanted) {
    return true;
  }
  static void* const library = dlopen([NSBundle.mainBundle.privateFrameworksPath
      stringByAppendingPathComponent:@"MoltenVK.framework/MoltenVK"].fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
  g_hw.address = library ? reinterpret_cast<PFN_vkGetInstanceProcAddr>(dlsym(library, "vkGetInstanceProcAddr")) : nullptr;
  if (!g_hw.address) {
    Trace([NSString stringWithFormat:@"no Vulkan: %s", dlerror() ?: ""]);
    return false;
  }
  VkApplicationInfo app{VK_STRUCTURE_TYPE_APPLICATION_INFO, nullptr, "Xenith", 1, "Xenith", 1, VK_API_VERSION_1_1};
  if (g_hw.negotiation && g_hw.negotiation->get_application_info) {
    if (const VkApplicationInfo* own = g_hw.negotiation->get_application_info()) {
      app = *own;
      app.apiVersion = std::max<uint32_t>(app.apiVersion, VK_API_VERSION_1_1);
    }
  }
  if (g_hw.negotiation && g_hw.negotiation->interface_version >= 2 && g_hw.negotiation->create_instance) {
    g_hw.instance = g_hw.negotiation->create_instance(g_hw.address, &app, MakeInstance, nullptr);
  } else {
    VkInstanceCreateInfo info{VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO};
    info.pApplicationInfo = &app;
    g_hw.instance = MakeInstance(nullptr, &info);
  }
  if (!g_hw.instance) {
    return false;
  }
#define X(name)                                                                                   \
  if (!(name = reinterpret_cast<PFN_##name>(g_hw.address(g_hw.instance, #name)))) {                \
    Trace(@"Vulkan has no " #name);                                                               \
    return false;                                                                                 \
  }
  INSTANCE_FUNCTIONS(X)
#undef X
  VkPhysicalDevice gpu = VK_NULL_HANDLE;
  uint32_t count = 1;
  vkEnumeratePhysicalDevices(g_hw.instance, &count, &gpu);
  if (!gpu || !OpenDevice(gpu)) {
    Trace(@"Vulkan: the core got no device");
    return false;
  }
  const VkDevice device = g_hw.context.device;
  VkPhysicalDeviceProperties about;
  vkGetPhysicalDeviceProperties(g_hw.context.gpu, &about);
  const VkCommandPoolCreateInfo pool{VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, nullptr,
                                     VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT, g_hw.context.queue_family_index};
  if (Failed(vkCreateCommandPool(device, &pool, nullptr, &g_hw.pool), "pool")) {
    return false;
  }
  for (Slot& slot : g_hw.slots) {
    slot = {};
    const VkCommandBufferAllocateInfo commands{VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, nullptr, g_hw.pool,
                                               VK_COMMAND_BUFFER_LEVEL_PRIMARY, 1};
    const VkFenceCreateInfo fence{VK_STRUCTURE_TYPE_FENCE_CREATE_INFO};
    if (Failed(vkAllocateCommandBuffers(device, &commands, &slot.commands), "commands") ||
        Failed(vkCreateFence(device, &fence, nullptr, &slot.fence), "fence")) {
      return false;
    }
  }
  g_hw.slot = 0;
  g_hw.number = g_hw.last = 0;
  g_hw.interface = {RETRO_HW_RENDER_INTERFACE_VULKAN, RETRO_HW_RENDER_INTERFACE_VULKAN_VERSION, &g_hw, g_hw.instance, g_hw.context.gpu,
                    device, vkGetDeviceProcAddr, g_hw.address, g_hw.context.queue, g_hw.context.queue_family_index, SetImage, SyncIndex,
                    SyncMask, SetCommands, WaitIndex, LockQueue, UnlockQueue, SetSignal};
  g_hw.open = true;
  Trace([NSString stringWithFormat:@"Vulkan on %s", about.deviceName]);
  if (g_hw.asked.context_reset) {
    g_hw.asked.context_reset();
  }
  return true;
}

// Before the core unloads the game. The device stays until after that, as the core's own threads may still use it.
void HardwareLeave() {
  if (g_hw.open && g_hw.asked.context_destroy) {
    g_hw.asked.context_destroy();
  }
}

// The core gave up in the middle of something: its device is left as it is, and the next core gets one of its own.
void HardwareForget() {
  g_hw.open = false;
  g_hw.pool = VK_NULL_HANDLE;
  g_hw.negotiation = nullptr;
  g_hw.context = {};
  for (Slot& slot : g_hw.slots) {
    slot = {};
  }
}

// After it.
void HardwareClose() {
  g_hw.open = false;
  if (g_hw.context.device) {
    const VkDevice device = g_hw.context.device;
    vkDeviceWaitIdle(device);
    for (Slot& slot : g_hw.slots) {
      vkDestroyFence(device, slot.fence, nullptr);
      vkDestroyBuffer(device, slot.buffer, nullptr);
      vkFreeMemory(device, slot.memory, nullptr);
      slot = {};
    }
    vkDestroyCommandPool(device, g_hw.pool, nullptr);
    g_hw.pool = VK_NULL_HANDLE;
    if (g_hw.negotiation && g_hw.negotiation->destroy_device) {
      g_hw.negotiation->destroy_device();
    }
    vkDestroyDevice(device, nullptr);
  }
  if (g_hw.instance) {
    if (vkDestroyInstance) {
      vkDestroyInstance(g_hw.instance, nullptr);
    }
    g_hw.instance = VK_NULL_HANDLE;
  }
  g_hw.context = {};
  g_hw.negotiation = nullptr;
  g_hw.wanted = false;
  g_hw.image = nullptr;
  g_hw.wait.clear();
  g_hw.commands.clear();
  g_hw.signal = VK_NULL_HANDLE;
}

// Between two of the game's frames: what is done goes on, and the next frame gets a slot of its own.
void HardwareNext() {
  if (!g_hw.open) {
    return;
  }
  HardwareShow();
  g_hw.slot = (g_hw.slot + 1) % kSlots;
  Finish(g_hw.slots[g_hw.slot]);
}

void HardwareShow() {
  if (!g_hw.open) {
    return;
  }
  Slot* newest = nullptr;
  for (Slot& slot : g_hw.slots) {
    if (slot.busy && vkGetFenceStatus(g_hw.context.device, slot.fence) == VK_SUCCESS) {
      slot.busy = false;
    }
    if (!slot.busy && !slot.shown && (!newest || slot.number > newest->number)) {
      newest = &slot;
    }
  }
  if (newest) {
    Show(*newest);
  }
}

// The core's frame is in the image it named: copied by the chip.
void HardwarePicture(unsigned width, unsigned height) {
  if (!g_hw.open || !g_hw.image || !width || !height) {
    return;
  }
  const retro_vulkan_image image = *g_hw.image;
  Slot& slot = g_hw.slots[g_hw.slot];
  Finish(slot);
  if (!MakeRoom(slot, size_t(width) * height * 4)) {
    return;
  }
  const VkCommandBufferBeginInfo begin{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO, nullptr, VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT};
  vkBeginCommandBuffer(slot.commands, &begin);
  const bool general = image.image_layout == VK_IMAGE_LAYOUT_GENERAL;  // such an image stays as it is
  const VkImageLayout during = general ? VK_IMAGE_LAYOUT_GENERAL : VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
  Barrier(slot.commands, image, image.image_layout, during, VK_ACCESS_MEMORY_WRITE_BIT, VK_ACCESS_TRANSFER_READ_BIT,
          VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT);
  VkBufferImageCopy copy{};
  copy.imageSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, image.create_info.subresourceRange.baseMipLevel,
                           image.create_info.subresourceRange.baseArrayLayer, 1};
  copy.imageExtent = {width, height, 1};
  vkCmdCopyImageToBuffer(slot.commands, image.create_info.image, during, slot.buffer, 1, &copy);
  Barrier(slot.commands, image, during, image.image_layout, VK_ACCESS_TRANSFER_READ_BIT, VK_ACCESS_MEMORY_WRITE_BIT | VK_ACCESS_MEMORY_READ_BIT,
          VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT);
  VkMemoryBarrier readable{VK_STRUCTURE_TYPE_MEMORY_BARRIER, nullptr, VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_HOST_READ_BIT};
  vkCmdPipelineBarrier(slot.commands, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_HOST_BIT, 0, 1, &readable, 0, nullptr, 0, nullptr);
  vkEndCommandBuffer(slot.commands);

  std::vector<VkCommandBuffer> commands = std::move(g_hw.commands);
  g_hw.commands.clear();
  const std::vector<VkSemaphore> wait = commands.empty() ? std::move(g_hw.wait) : std::vector<VkSemaphore>{};
  g_hw.wait.clear();
  commands.push_back(slot.commands);
  const std::vector<VkPipelineStageFlags> stages(wait.size(), VK_PIPELINE_STAGE_ALL_COMMANDS_BIT);
  VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO};
  submit.waitSemaphoreCount = uint32_t(wait.size());
  submit.pWaitSemaphores = wait.data();
  submit.pWaitDstStageMask = stages.data();
  submit.commandBufferCount = uint32_t(commands.size());
  submit.pCommandBuffers = commands.data();
  const VkSemaphore signal = std::exchange(g_hw.signal, VkSemaphore(VK_NULL_HANDLE));
  submit.signalSemaphoreCount = signal ? 1 : 0;
  submit.pSignalSemaphores = &signal;
  vkResetFences(g_hw.context.device, 1, &slot.fence);
  VkResult result;
  {
    std::lock_guard guard(g_hw.queue);
    result = vkQueueSubmit(g_hw.context.queue, 1, &submit, slot.fence);
  }
  if (Failed(result, "submit")) {
    return;
  }
  slot.busy = true;
  slot.shown = false;
  slot.number = ++g_hw.number;
  slot.width = width;
  slot.height = height;
  slot.format = image.create_info.format;
}

}  // namespace xr
