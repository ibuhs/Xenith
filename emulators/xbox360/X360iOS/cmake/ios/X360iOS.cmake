set(_x360_src "${PROJECT_SOURCE_DIR}/src/xenia/app/x360ios")
set(_x360_deps "${PROJECT_SOURCE_DIR}/third_party/x360ios-ios")
set(_x360_dir "${CMAKE_CURRENT_BINARY_DIR}/x360ios")
set(_x360_swift "${_x360_dir}/X360iOS.o")
set(_x360_const "${_x360_dir}/X360iOS.swiftconstvalues")
set(_x360_metadata "${_x360_dir}/Metadata.appintents")
file(MAKE_DIRECTORY "${_x360_dir}")
execute_process(COMMAND xcrun --sdk "${XE_IOS_SDK}" --show-sdk-path
  OUTPUT_VARIABLE _x360_sdk OUTPUT_STRIP_TRAILING_WHITESPACE COMMAND_ERROR_IS_FATAL ANY)
execute_process(COMMAND xcrun --find swiftc
  OUTPUT_VARIABLE _x360_swift_driver OUTPUT_STRIP_TRAILING_WHITESPACE COMMAND_ERROR_IS_FATAL ANY)
get_filename_component(_x360_toolchain "${_x360_swift_driver}/../../.." ABSOLUTE)
execute_process(COMMAND xcodebuild -version
  OUTPUT_VARIABLE _x360_xcode_version COMMAND_ERROR_IS_FATAL ANY)
string(REGEX MATCH "Build version ([A-Za-z0-9]+)" _x360_xcode_match "${_x360_xcode_version}")
set(_x360_xcode_build "${CMAKE_MATCH_1}")

set(_x360_triple "arm64-apple-ios${CMAKE_OSX_DEPLOYMENT_TARGET}")
set(_x360_sources
  "${_x360_src}/GameShortcuts.swift"
  "${_x360_src}/Developer/DeviceSetup.swift"
  "${_x360_src}/Developer/JITHelperSession.swift"
  "${_x360_src}/Developer/LocalDevicePairing.swift"
  "${_x360_src}/Developer/LocalPairingListener.swift"
  "${_x360_src}/Developer/LocalTunnel.swift"
  "${_x360_src}/Helper/JITService.swift")
set(_x360_include)
if(XE_IOS_SIMULATOR)
  string(APPEND _x360_triple "-simulator")
else()
  set(_x360_include -I "${_x360_deps}/idevice")
endif()
set(_x360_swift_flags
  -target "${_x360_triple}" -sdk "${_x360_sdk}" -swift-version 5
  -module-cache-path "${_x360_dir}/ModuleCache" -O)
set(X360IOS_SWIFT_COMPILER_FLAGS "" CACHE STRING "Additional Swift driver flags")
list(APPEND _x360_swift_flags ${X360IOS_SWIFT_COMPILER_FLAGS})
string(REPLACE ";" "\n" _x360_source_list "${_x360_sources}")
file(GENERATE OUTPUT "${_x360_dir}/sources.txt" CONTENT "${_x360_source_list}\n")
file(GENERATE OUTPUT "${_x360_dir}/constants.txt" CONTENT "${_x360_const}\n")
file(GENERATE OUTPUT "${_x360_dir}/protocols.json"
  CONTENT "[\"AppIntent\",\"AppEntity\",\"AppShortcutsProvider\",\"EntityQuery\",\"DynamicOptionsProvider\",\"IntentValueQuery\"]\n")

add_custom_command(OUTPUT "${_x360_swift}" "${_x360_const}"
  COMMAND "${_x360_swift_driver}" ${_x360_swift_flags}
    -module-name X360iOS -parse-as-library -whole-module-optimization -emit-object
    -import-objc-header "${_x360_src}/Bridge.h" ${_x360_include}
    -emit-const-values-path "${_x360_const}"
    -const-gather-protocols-list "${_x360_dir}/protocols.json"
    ${_x360_sources} -o "${_x360_swift}"
  DEPENDS ${_x360_sources} "${_x360_src}/Bridge.h" "${_x360_dir}/protocols.json"
  VERBATIM)
set_source_files_properties("${_x360_swift}" PROPERTIES GENERATED TRUE EXTERNAL_OBJECT TRUE)
target_sources(xenia-app PRIVATE "${_x360_swift}")
target_link_directories(xenia-app PRIVATE
  "${_x360_sdk}/usr/lib/swift" "${_x360_toolchain}/usr/lib/swift/${XE_IOS_SDK}")
target_link_libraries(xenia-app PRIVATE "-framework AppIntents" "-framework SwiftUI")

add_custom_command(OUTPUT "${_x360_dir}/shortcuts.stamp"
  COMMAND xcrun appintentsmetadataprocessor
    --output "${_x360_dir}" --toolchain-dir "${_x360_toolchain}"
    --module-name X360iOS --sdk-root "${_x360_sdk}"
    --xcode-version "${_x360_xcode_build}" --platform-family iOS
    --deployment-target "${CMAKE_OSX_DEPLOYMENT_TARGET}" --target-triple "${_x360_triple}"
    --source-file-list "${_x360_dir}/sources.txt"
    --swift-const-vals-list "${_x360_dir}/constants.txt"
    --no-app-shortcuts-localization
  COMMAND "${CMAKE_COMMAND}" -E touch "${_x360_dir}/shortcuts.stamp"
  DEPENDS "${_x360_const}" "${_x360_dir}/sources.txt" "${_x360_dir}/constants.txt"
  VERBATIM)
add_custom_target(x360ios-shortcuts DEPENDS "${_x360_dir}/shortcuts.stamp")
add_dependencies(xenia-app x360ios-shortcuts)
set_property(TARGET xenia-app APPEND PROPERTY LINK_DEPENDS "${_x360_dir}/shortcuts.stamp")
add_custom_command(TARGET xenia-app POST_BUILD
  COMMAND "${CMAKE_COMMAND}" -E copy_directory "${_x360_metadata}"
    "$<TARGET_BUNDLE_DIR:xenia-app>/Metadata.appintents"
  COMMAND "${CMAKE_COMMAND}" -E copy_directory "${_x360_src}/Notices"
    "$<TARGET_BUNDLE_DIR:xenia-app>/DeveloperNotices"
  VERBATIM)

if(NOT XE_IOS_SIMULATOR)
  target_link_libraries(xenia-app PRIVATE
    "-Wl,-hidden-lidevice_ffi" "-lresolv" "-liconv"
    "-framework NetworkExtension" "-framework SystemConfiguration" "-framework CFNetwork")
  target_link_directories(xenia-app PRIVATE "${_x360_deps}/idevice")

  set(_x360_helper "${_x360_dir}/X360iOSJITHelper.appex")
  set(_x360_tunnel "${_x360_dir}/X360iOSTunnel.appex")
  file(MAKE_DIRECTORY "${_x360_helper}" "${_x360_tunnel}")
  configure_file("${_x360_src}/Helper/Info.plist.in" "${_x360_helper}/Info.plist" @ONLY)
  configure_file("${_x360_src}/Helper/ExtensionPoint.plist.in" "${_x360_dir}/X360iOS.appexpt" @ONLY)
  configure_file("${_x360_src}/Tunnel/Info.plist.in" "${_x360_tunnel}/Info.plist" @ONLY)

  add_custom_command(OUTPUT "${_x360_helper}/X360iOSJITHelper"
    COMMAND "${_x360_swift_driver}" ${_x360_swift_flags}
      -module-name X360iOSJITHelper -parse-as-library -application-extension
      -F "${_x360_deps}" -framework StikJIT
      -Xlinker -rpath -Xlinker @executable_path/../../Frameworks
      -Xlinker -e -Xlinker _NSExtensionMain
      "${_x360_src}/Helper/JITExtension.swift" "${_x360_src}/Helper/JITService.swift"
      -o "${_x360_helper}/X360iOSJITHelper"
    DEPENDS "${_x360_src}/Helper/JITExtension.swift" "${_x360_src}/Helper/JITService.swift"
      "${_x360_deps}/StikJIT.framework/StikJIT"
    VERBATIM)
  set(_x360_tunnel_sources "${_x360_src}/Tunnel/PacketTunnelProvider.swift"
    "${_x360_src}/Tunnel/Constants.swift" "${_x360_src}/Tunnel/CIDRValidator.swift")
  add_custom_command(OUTPUT "${_x360_tunnel}/X360iOSTunnel"
    COMMAND "${_x360_swift_driver}" ${_x360_swift_flags}
      -module-name X360iOSTunnel -parse-as-library -application-extension
      -Xlinker -e -Xlinker _NSExtensionMain -framework NetworkExtension
      ${_x360_tunnel_sources} -o "${_x360_tunnel}/X360iOSTunnel"
    DEPENDS ${_x360_tunnel_sources} VERBATIM)
  set(_x360_extension_files
    "${_x360_helper}/X360iOSJITHelper" "${_x360_helper}/Info.plist"
    "${_x360_tunnel}/X360iOSTunnel" "${_x360_tunnel}/Info.plist"
    "${_x360_dir}/X360iOS.appexpt")
  add_custom_target(x360ios-extensions DEPENDS ${_x360_extension_files})
  add_dependencies(xenia-app x360ios-extensions)
  set_property(TARGET xenia-app APPEND PROPERTY LINK_DEPENDS ${_x360_extension_files})
  add_custom_command(TARGET xenia-app POST_BUILD
    COMMAND "${CMAKE_COMMAND}" -E copy_directory "${_x360_helper}"
      "$<TARGET_BUNDLE_DIR:xenia-app>/Extensions/X360iOSJITHelper.appex"
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${_x360_dir}/X360iOS.appexpt"
      "$<TARGET_BUNDLE_DIR:xenia-app>/Extensions/X360iOS.appexpt"
    COMMAND "${CMAKE_COMMAND}" -E copy_directory "${_x360_tunnel}"
      "$<TARGET_BUNDLE_DIR:xenia-app>/PlugIns/X360iOSTunnel.appex"
    COMMAND "${CMAKE_COMMAND}" -E copy_directory "${_x360_deps}/StikJIT.framework"
      "$<TARGET_BUNDLE_DIR:xenia-app>/Frameworks/StikJIT.framework"
    VERBATIM)
endif()
