cmake_minimum_required(VERSION 3.25)

# The library app, and one library per game: the port's own app sources, staged by tools/prepare.py,
# linked with the objects its own iOS build already compiled.
project(xenith_ios LANGUAGES CXX OBJCXX)

set(REXGLUE_SDK "" CACHE PATH "ReXGlue 0.13.1 SDK")
set(REXGLUE_IOS_SOURCE "" CACHE PATH "Patched ReXGlue 0.13.1 source tree")
set(REXGLUE_IOS_LIB_DIR "${REXGLUE_IOS_SOURCE}/out/ios-arm64"
    CACHE PATH "Directory containing the Release iOS runtime libraries")
set(XENITH_STAGE "${CMAKE_CURRENT_SOURCE_DIR}/../local/stage" CACHE PATH "Output of tools/prepare.py")
set(XENITH_METAL_DRIVER "" CACHE FILEPATH "librexgpu-xenos-metal.dylib built by metal-driver/build-ios.sh")
set(XENITH_XENALLOY_DRIVER "" CACHE FILEPATH "Optional librexgpu-xenos-xenalloy.dylib, built by Xenalloy's build.sh")
set(XENITH_BUNDLE_IDENTIFIER "org.xenith.ios" CACHE STRING "Bundle identifier of the local build")
set(XENITH_DISPLAY_NAME "Xenith" CACHE STRING "Name under the app's icon")
set(XENITH_APP_ICON_ASSETS "${CMAKE_CURRENT_SOURCE_DIR}/../local/AppIcon.xcassets"
    CACHE PATH "Optional local asset catalog containing AppIcon")

foreach (needed "${XENITH_STAGE}/games.cmake" "${XENITH_METAL_DRIVER}"
         "${REXGLUE_IOS_SOURCE}/thirdparty/sdl3/include/SDL3/SDL_main.h")
  if (NOT EXISTS "${needed}")
    message(FATAL_ERROR "Missing ${needed}")
  endif ()
endforeach ()
include("${XENITH_STAGE}/games.cmake")

set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_OBJCXX_STANDARD 23)
set(CMAKE_OBJCXX_STANDARD_REQUIRED ON)
set(CMAKE_OBJCXX_EXTENSIONS OFF)
set(CMAKE_BUILD_WITH_INSTALL_RPATH ON)
add_compile_options(-fexperimental-library -fno-char8_t -fobjc-arc)

set(linked_libraries rexbase rexppc rexapp rexkernel rexxam rexxbdm SDL3.0 rexgpu-xenos-vulkan)
set(runtime_modules rexfilesystem rexhid rexapu rexui rexgpu rexapu-sdl3 rexhid-sdl3 rexui-sdl3)
set(linked)
set(bundled)
foreach (name IN LISTS linked_libraries runtime_modules)
  set(library "${REXGLUE_IOS_LIB_DIR}/lib${name}.dylib")
  if (NOT EXISTS "${library}")
    message(FATAL_ERROR "Missing iOS runtime library ${library}")
  endif ()
  list(APPEND bundled "${library}")
  if (name IN_LIST linked_libraries)
    list(APPEND linked "${library}")
  endif ()
endforeach ()
list(APPEND bundled "${XENITH_METAL_DRIVER}")
if (EXISTS "${XENITH_XENALLOY_DRIVER}")
  list(APPEND bundled "${XENITH_XENALLOY_DRIVER}")
endif ()

if (IS_DIRECTORY "${XENITH_APP_ICON_ASSETS}/AppIcon.appiconset")
  set(xenith_icon_info [=[
    <key>CFBundleIcons</key>
    <dict>
        <key>CFBundlePrimaryIcon</key>
        <dict>
            <key>CFBundleIconName</key>
            <string>AppIcon</string>
            <key>CFBundleIconFiles</key>
            <array><string>AppIcon60x60</string></array>
        </dict>
    </dict>
    <key>CFBundleIcons~ipad</key>
    <dict>
        <key>CFBundlePrimaryIcon</key>
        <dict>
            <key>CFBundleIconName</key>
            <string>AppIcon</string>
            <key>CFBundleIconFiles</key>
            <array><string>AppIcon60x60</string><string>AppIcon76x76</string></array>
        </dict>
    </dict>]=])
endif ()

# The runtime has its own operator new and delete. The system's C++ library only uses them too when
# the main program defines them; a port gets that from the game's code in it, this app has none.
add_executable(xenith MACOSX_BUNDLE main.mm host.mm library.mm app_page.mm added_apps.mm play_time.mm page.mm settings.mm storage.mm dialogs.mm
  linked_folder.mm save_backup.mm controller_input.mm catalog.mm switch_games.mm emulators.mm jit_room.cpp importer.cpp game_files.cpp save_archive.cpp save_sets.cpp save_history.mm
  play_menu.mm controls_page.mm achievements.mm pads.cpp pad_rules.cpp
  statistics.mm performance.cpp collections.mm launch_requests.mm import_page.mm
  "${REXGLUE_SDK}/lib/cmake/rexglue/rexglue_host_alloc_stub.cpp")
set_target_properties(xenith PROPERTIES
  MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/Info.plist.in"
  MACOSX_BUNDLE_GUI_IDENTIFIER "${XENITH_BUNDLE_IDENTIFIER}"
  INSTALL_RPATH "@executable_path/Frameworks")
target_include_directories(xenith PRIVATE "${REXGLUE_IOS_SOURCE}/include" "${REXGLUE_SDK}/include"
  "${REXGLUE_IOS_SOURCE}/thirdparty/sdl3/include")
target_compile_definitions(xenith PRIVATE REX_PHYSICAL_OFFSET_IN_CODE=1)  # as the runtime was built
target_link_libraries(xenith PRIVATE ${linked} "-framework Foundation" "-framework UIKit"
  "-framework CoreGraphics" "-framework QuartzCore" "-framework GameController" "-framework UniformTypeIdentifiers" "-framework PhotosUI" "-framework CoreSpotlight" "-framework Intents" "-framework CoreMotion" z)

add_library(xenith_remoteio SHARED remoteio.mm)
set_target_properties(xenith_remoteio PROPERTIES OUTPUT_NAME rexapu-remoteio INSTALL_RPATH "@loader_path")
target_include_directories(xenith_remoteio PRIVATE "${REXGLUE_SDK}/include")
target_link_libraries(xenith_remoteio PRIVATE "${REXGLUE_IOS_LIB_DIR}/librexbase.dylib" objc
  "-framework Foundation" "-framework AVFoundation" "-framework AudioToolbox")
add_dependencies(xenith xenith_remoteio)
list(APPEND bundled "$<TARGET_FILE:xenith_remoteio>")

foreach (id IN LISTS XENITH_GAMES)
  set(target "game_${id}")
  set(program "${XENITH_${id}_PROGRAM}")
  add_library(${target} SHARED ${XENITH_${id}_SOURCES})
  set_target_properties(${target} PROPERTIES INSTALL_RPATH "@loader_path"
    LINK_DEPENDS "${XENITH_${id}_OBJECTS}")
  target_include_directories(${target} PRIVATE
    "${REXGLUE_IOS_SOURCE}/include" "${REXGLUE_SDK}/include" "${XENITH_${id}_GENERATED}"
    "${XENITH_${id}_ROOT}" "${REXGLUE_IOS_SOURCE}/thirdparty/sdl3/include")
  # The same class names are in every port: each game's get its name in front.
  target_compile_definitions(${target} PRIVATE REX_PHYSICAL_OFFSET_IN_CODE=1 SDL_MAIN_NOIMPL=1)
  foreach (class IN LISTS XENITH_${id}_CLASSES)
    target_compile_definitions(${target} PRIVATE "${class}=${program}_${class}")
  endforeach ()
  target_compile_options(${target} PRIVATE
    "SHELL:-include \"${CMAKE_CURRENT_SOURCE_DIR}/../game-host/prefix.h\"")
  # Only the entry point is visible. The translated functions of different games share their names,
  # and the loader would let one game run another's.
  target_link_options(${target} PRIVATE "@${XENITH_${id}_OBJECTS}" "-Wl,-exported_symbol,_SDL_main")
  target_link_libraries(${target} PRIVATE ${XENITH_${id}_LINKED} ${linked} "-framework Foundation" "-framework UIKit"
    "-framework CoreGraphics" "-framework UniformTypeIdentifiers")
  add_dependencies(xenith ${target})
  list(APPEND bundled "$<TARGET_FILE:${target}>" ${XENITH_${id}_MODULES})
endforeach ()

# The streaming apps, built by tools/build-apps.sh.
set(XENITH_APPS "${CMAKE_CURRENT_SOURCE_DIR}/../local/build-apps/ios" CACHE PATH "Folder with the streaming apps' libraries")
file(GLOB apps "${XENITH_APPS}/libapp_*.dylib")
list(APPEND bundled ${apps})

# Nintendo Switch: the part built by switch/build.sh and the games NX2Apple built, each a framework of its own.
set(XENITH_SWITCH "${CMAKE_CURRENT_SOURCE_DIR}/../local/switch/ios" CACHE PATH "Folder with the Switch part's frameworks")
file(GLOB switch_frameworks "${XENITH_SWITCH}/*.framework")
set(copy_switch)
foreach (framework IN LISTS switch_frameworks)
  get_filename_component(name "${framework}" NAME)
  list(APPEND copy_switch COMMAND ${CMAKE_COMMAND} -E copy_directory "${framework}" "$<TARGET_BUNDLE_DIR:xenith>/Frameworks/${name}")
endforeach ()

# Emulators: each a part built by emulators/<console>/build.sh, a framework of its own, and what it needs in the app
# itself (app extensions, frameworks they share) in bundle/.
set(XENITH_EMULATORS "${CMAKE_CURRENT_SOURCE_DIR}/../local/emulators/ios" CACHE PATH "Folder with the emulator parts")
file(GLOB emulator_frameworks "${XENITH_EMULATORS}/*.framework")
foreach (framework IN LISTS emulator_frameworks)
  get_filename_component(name "${framework}" NAME)
  list(APPEND copy_switch COMMAND ${CMAKE_COMMAND} -E copy_directory "${framework}" "$<TARGET_BUNDLE_DIR:xenith>/Frameworks/${name}")
endforeach ()
if (IS_DIRECTORY "${XENITH_EMULATORS}/bundle")
  list(APPEND copy_switch COMMAND ${CMAKE_COMMAND} -E copy_directory "${XENITH_EMULATORS}/bundle" "$<TARGET_BUNDLE_DIR:xenith>")
endif ()

add_custom_target(xenith_bundle ALL
  COMMAND ${CMAKE_COMMAND} -E make_directory "$<TARGET_BUNDLE_DIR:xenith>/Frameworks"
  COMMAND ${CMAKE_COMMAND} -E copy_if_different ${bundled} "$<TARGET_BUNDLE_DIR:xenith>/Frameworks"
  COMMAND ${CMAKE_COMMAND} -E copy_directory "${XENITH_STAGE}/bundle" "$<TARGET_BUNDLE_DIR:xenith>"
  ${copy_switch}
  VERBATIM)
add_dependencies(xenith_bundle xenith)
if (xenith_icon_info)
  add_custom_command(TARGET xenith_bundle POST_BUILD
    COMMAND xcrun actool --compile "$<TARGET_BUNDLE_DIR:xenith>"
            --platform iphoneos --minimum-deployment-target "${CMAKE_OSX_DEPLOYMENT_TARGET}"
            --target-device iphone --target-device ipad --app-icon AppIcon
            --output-partial-info-plist "${CMAKE_CURRENT_BINARY_DIR}/AppIcon-info.plist"
            "${XENITH_APP_ICON_ASSETS}"
    VERBATIM)
endif ()
