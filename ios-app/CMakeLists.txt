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
option(XENITH_EMULATORS_ONLY "Without the native ports and their runtime (ios-app/edition.h)" OFF)
set(XENITH_APP_ICON_ASSETS "${CMAKE_CURRENT_SOURCE_DIR}/../local/AppIcon.xcassets"
    CACHE PATH "Optional local asset catalog containing AppIcon")

set(needed_files "${XENITH_STAGE}/games.cmake")
if (NOT XENITH_EMULATORS_ONLY)
  list(APPEND needed_files "${XENITH_METAL_DRIVER}" "${REXGLUE_IOS_SOURCE}/thirdparty/sdl3/include/SDL3/SDL_main.h")
endif ()
foreach (needed IN LISTS needed_files)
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
if (XENITH_EMULATORS_ONLY)
  if (XENITH_GAMES)
    message(FATAL_ERROR "XENITH_EMULATORS_ONLY, but ${XENITH_STAGE} has games: run tools/prepare.py with XENITH_NO_PORTS=1")
  endif ()
  set(linked_libraries)
  set(runtime_modules)
endif ()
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
if (NOT XENITH_EMULATORS_ONLY)
  list(APPEND bundled "${XENITH_METAL_DRIVER}")
endif ()
if (EXISTS "${XENITH_XENALLOY_DRIVER}")
  list(APPEND bundled "${XENITH_XENALLOY_DRIVER}")
endif ()

if (IS_DIRECTORY "${XENITH_APP_ICON_ASSETS}/AppIcon.appiconset")
  # The other icons, which Settings offers (tools/app_icons.swift, drawn by prepare.py).
  set(alternate_icons "")
  set(icon_catalogs "${XENITH_APP_ICON_ASSETS}")
  set(icon_options "")
  file(GLOB icon_sets CONFIGURE_DEPENDS LIST_DIRECTORIES true "${XENITH_STAGE}/AppIcons.xcassets/*.appiconset")
  foreach (icon_set IN LISTS icon_sets)
    get_filename_component(icon "${icon_set}" NAME_WE)
    list(APPEND icon_options --alternate-app-icon ${icon})
    string(APPEND alternate_icons "
            <key>${icon}</key>
            <dict>
                <key>CFBundleIconName</key>
                <string>${icon}</string>
                <key>CFBundleIconFiles</key>
                <array><string>${icon}60x60</string></array>
            </dict>")
  endforeach ()
  if (icon_sets)
    list(APPEND icon_catalogs "${XENITH_STAGE}/AppIcons.xcassets")
    set(alternate_icons "
        <key>CFBundleAlternateIcons</key>
        <dict>${alternate_icons}
        </dict>")
  endif ()
  set(xenith_icon_info "
    <key>CFBundleIcons</key>
    <dict>
        <key>CFBundlePrimaryIcon</key>
        <dict>
            <key>CFBundleIconName</key>
            <string>AppIcon</string>
            <key>CFBundleIconFiles</key>
            <array><string>AppIcon60x60</string></array>
        </dict>${alternate_icons}
    </dict>
    <key>CFBundleIcons~ipad</key>
    <dict>
        <key>CFBundlePrimaryIcon</key>
        <dict>
            <key>CFBundleIconName</key>
            <string>AppIcon</string>
            <key>CFBundleIconFiles</key>
            <array><string>AppIcon60x60</string><string>AppIcon76x76</string></array>
        </dict>${alternate_icons}
    </dict>")
endif ()

# libsmb2, for the games on a network drive: network/build.sh iphoneos.
set(XENITH_NETWORK "${CMAKE_CURRENT_SOURCE_DIR}/../local/network/iphoneos" CACHE PATH "Folder with libsmb2")
if (NOT EXISTS "${XENITH_NETWORK}/libsmb2.dylib")
  message(FATAL_ERROR "Missing ${XENITH_NETWORK}/libsmb2.dylib: run network/build.sh iphoneos")
endif ()
list(APPEND bundled "${XENITH_NETWORK}/libsmb2.dylib")

# The runtime has its own operator new and delete. The system's C++ library only uses them too when
# the main program defines them; a port gets that from the game's code in it, this app has none.
add_executable(xenith MACOSX_BUNDLE main.mm host.mm library.mm app_page.mm added_apps.mm play_time.mm page.mm settings.mm storage.mm dialogs.mm
  linked_folder.mm save_backup.mm controller_input.mm catalog.mm switch_games.mm switch_pad.mm emulators.mm jit_room.cpp outside_jit.mm importer.cpp game_files.cpp save_archive.cpp save_sets.cpp save_history.mm sync_rules.cpp shader_files.cpp cloud_sync.mm
  play_menu.mm test_script.mm controls_page.mm achievements.mm trophies.mm pads.cpp pad_rules.cpp
  statistics.mm performance.cpp collections.mm launch_requests.mm import_page.mm pad_skins.mm cover_search.mm
  room.mm shelf_rules.cpp file_check.cpp unpack/unpack.cpp unpack/unpack_zip.cpp unpack/unpack_rar.cpp unpack/unpack_system.cpp unpack/rar_decoder.cpp unpack/rar_ppmd.cpp archives.mm net_drive.cpp remote_drive.cpp ftp_drive.cpp web_drive.mm game_status.mm game_facts.mm discover.mm store.mm free_games.mm drive_shelf.cpp health.mm downloads.mm drive_pages.mm continue_row.mm rows_view.mm consoles.mm welcome.mm backup_core.mm backup.mm backup_pages.mm backups_elsewhere.mm sent_marks.mm
  tab_order.mm year_review.mm report_page.mm updates.mm arrivals.mm web_door.mm cloud_games.mm phone_link.mm transfer_pages.mm theme.mm clip_editor.mm recap.mm jit_page.mm widget_feed.mm gallery.mm gallery_store.cpp capture.mm tv_mode.mm play_overlay.mm
  ../emulators/retro/skins.mm ../emulators/retro/cover_index.mm)
if (XENITH_EMULATORS_ONLY)
  target_compile_definitions(xenith PRIVATE XENITH_EMULATORS_ONLY=1 XENITH_EDITION="${XENITH_BUNDLE_IDENTIFIER}")
  # LiveContainer adds load commands to the program.
  target_link_options(xenith PRIVATE "-Wl,-headerpad,0x1000")
else ()
  target_sources(xenith PRIVATE "${REXGLUE_SDK}/lib/cmake/rexglue/rexglue_host_alloc_stub.cpp")
endif ()
set_target_properties(xenith PROPERTIES
  MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/Info.plist.in"
  MACOSX_BUNDLE_GUI_IDENTIFIER "${XENITH_BUNDLE_IDENTIFIER}"
  INSTALL_RPATH "@executable_path/Frameworks;@loader_path/Frameworks")
target_include_directories(xenith PRIVATE "${XENITH_NETWORK}/include")
if (NOT XENITH_EMULATORS_ONLY)
  target_include_directories(xenith PRIVATE "${REXGLUE_IOS_SOURCE}/include" "${REXGLUE_SDK}/include"
    "${REXGLUE_IOS_SOURCE}/thirdparty/sdl3/include")
  target_compile_definitions(xenith PRIVATE REX_PHYSICAL_OFFSET_IN_CODE=1)  # as the runtime was built
endif ()
target_link_libraries(xenith PRIVATE ${linked} "-framework Foundation" "-framework UIKit"
  "-framework CoreGraphics" "-framework QuartzCore" "-framework GameController" "-framework UniformTypeIdentifiers" "-framework PhotosUI" "-framework CoreSpotlight" "-framework Intents" "-framework CoreMotion" "-framework Network" "-framework Security" "-framework SafariServices"
  "-framework BackgroundTasks" "-framework ReplayKit" "-framework AVFoundation" "-framework AVKit" "-framework Photos"
  "-framework ImageIO" "-framework CoreImage" "-framework CoreMedia" "-framework CoreVideo" "${XENITH_NETWORK}/libsmb2.dylib" z archive)

if (NOT XENITH_EMULATORS_ONLY)
add_library(xenith_remoteio SHARED remoteio.mm)
set_target_properties(xenith_remoteio PROPERTIES OUTPUT_NAME rexapu-remoteio INSTALL_RPATH "@loader_path")
target_include_directories(xenith_remoteio PRIVATE "${REXGLUE_SDK}/include")
target_link_libraries(xenith_remoteio PRIVATE "${REXGLUE_IOS_LIB_DIR}/librexbase.dylib" objc
  "-framework Foundation" "-framework AVFoundation" "-framework AudioToolbox")
add_dependencies(xenith xenith_remoteio)
list(APPEND bundled "$<TARGET_FILE:xenith_remoteio>")
endif ()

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
  # emptied first, so that a file the part no longer has goes away
  list(APPEND copy_switch COMMAND ${CMAKE_COMMAND} -E rm -rf "$<TARGET_BUNDLE_DIR:xenith>/Frameworks/${name}")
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
add_custom_command(TARGET xenith_bundle POST_BUILD
  COMMAND xcrun ibtool --target-device iphone --target-device ipad --minimum-deployment-target "${CMAKE_OSX_DEPLOYMENT_TARGET}"
          --compile "$<TARGET_BUNDLE_DIR:xenith>/Launch.storyboardc" "${CMAKE_CURRENT_SOURCE_DIR}/Launch.storyboard"
  VERBATIM)
if (xenith_icon_info)
  add_custom_command(TARGET xenith_bundle POST_BUILD
    COMMAND xcrun actool --compile "$<TARGET_BUNDLE_DIR:xenith>"
            --platform iphoneos --minimum-deployment-target "${CMAKE_OSX_DEPLOYMENT_TARGET}"
            --target-device iphone --target-device ipad --app-icon AppIcon
            --output-partial-info-plist "${CMAKE_CURRENT_BINARY_DIR}/AppIcon-info.plist"
            ${icon_options} ${icon_catalogs}
    VERBATIM)
endif ()
