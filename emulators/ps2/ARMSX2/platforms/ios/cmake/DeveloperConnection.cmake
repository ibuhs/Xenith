# In-app JIT ("Developer Connection") for device builds: the LocalDevVPN packet
# tunnel, the StikJIT ExtensionKit helper and idevice pairing. Adapted from
# X360iOS. Included from CMakeLists.txt after the ARMSX2iOS target exists.
#
# The two extensions are plain swiftc builds outside the Xcode target, as in
# X360iOS, and are copied into the app after it links. Sign the app, both
# extensions and the frameworks afterwards (scripts/sign-ios-devconnection.sh).

option(ARMSX2_DEVELOPER_CONNECTION "Embed the in-app JIT helper and the LocalDevVPN tunnel" ON)
if(NOT ARMSX2_DEVELOPER_CONNECTION)
	return()
endif()

set(_dc_src "${CMAKE_SOURCE_DIR}/DeveloperConnection")
set(_dc_deps "${CMAKE_SOURCE_DIR}/3rdparty/devconnection")
set(_dc_dir "${CMAKE_BINARY_DIR}/devconnection")
set(_dc_protocol "${CMAKE_SOURCE_DIR}/Swift/DeveloperConnection/JITHelperProtocol.swift")
file(MAKE_DIRECTORY "${_dc_dir}")

foreach(_dc_required
		"${_dc_deps}/idevice/libidevice_ffi.a"
		"${_dc_deps}/idevice/module.modulemap"
		"${_dc_deps}/StikJIT.framework/StikJIT")
	if(NOT EXISTS "${_dc_required}")
		message(FATAL_ERROR "Developer Connection is missing ${_dc_required}. "
			"Turn it off with -DARMSX2_DEVELOPER_CONNECTION=OFF.")
	endif()
endforeach()

execute_process(COMMAND xcrun --sdk iphoneos --show-sdk-path
	OUTPUT_VARIABLE _dc_sdk OUTPUT_STRIP_TRAILING_WHITESPACE COMMAND_ERROR_IS_FATAL ANY)
execute_process(COMMAND xcrun --sdk iphoneos --find swiftc
	OUTPUT_VARIABLE _dc_swiftc OUTPUT_STRIP_TRAILING_WHITESPACE COMMAND_ERROR_IS_FATAL ANY)
execute_process(COMMAND xcrun --sdk iphoneos --find clang
	OUTPUT_VARIABLE _dc_clang OUTPUT_STRIP_TRAILING_WHITESPACE COMMAND_ERROR_IS_FATAL ANY)

# idevice is a Rust static library, as is librashader. Linked side by side their
# Rust runtimes collide, so idevice gets a framework of its own that exports only
# its C API.
set(_dc_ffi "${_dc_dir}/IDeviceFFI.framework")
file(MAKE_DIRECTORY "${_dc_ffi}")
file(WRITE "${_dc_dir}/idevice.exports" "_idevice_*\n_rp_*\n_pairable_*\n")
configure_file("${_dc_src}/IDeviceFFI-Info.plist.in" "${_dc_ffi}/Info.plist" @ONLY)
add_custom_command(OUTPUT "${_dc_ffi}/IDeviceFFI"
	COMMAND "${_dc_clang}" -target "arm64-apple-ios${ARMSX2_IOS_DEPLOYMENT_TARGET}" -isysroot "${_dc_sdk}"
		-dynamiclib -Wl,-force_load,${_dc_deps}/idevice/libidevice_ffi.a
		-Wl,-exported_symbols_list,${_dc_dir}/idevice.exports -Wl,-dead_strip
		-install_name @rpath/IDeviceFFI.framework/IDeviceFFI
		-lresolv -liconv -framework Security -framework SystemConfiguration -framework CFNetwork
		-framework CoreFoundation -framework Foundation
		-o "${_dc_ffi}/IDeviceFFI"
	DEPENDS "${_dc_deps}/idevice/libidevice_ffi.a" "${_dc_dir}/idevice.exports"
	COMMENT "Linking IDeviceFFI.framework"
	VERBATIM)

set(_dc_swift_flags -sdk "${_dc_sdk}" -swift-version 5 -O -module-cache-path "${_dc_dir}/ModuleCache")

# The JIT helper: an ExtensionKit extension (iOS 26) that runs StikJIT.
set(_dc_helper "${_dc_dir}/ARMSX2JITHelper.appex")
file(MAKE_DIRECTORY "${_dc_helper}")
configure_file("${_dc_src}/Helper/Info.plist.in" "${_dc_helper}/Info.plist" @ONLY)
configure_file("${_dc_src}/Helper/ExtensionPoint.plist.in" "${_dc_dir}/ARMSX2.appexpt" @ONLY)
add_custom_command(OUTPUT "${_dc_helper}/ARMSX2JITHelper"
	COMMAND "${_dc_swiftc}" -target arm64-apple-ios26.0 ${_dc_swift_flags}
		-module-name ARMSX2JITHelper -parse-as-library -application-extension
		-F "${_dc_deps}" -framework StikJIT
		-Xlinker -rpath -Xlinker @executable_path/../../Frameworks
		-Xlinker -e -Xlinker _NSExtensionMain
		"${_dc_src}/Helper/JITExtension.swift" "${_dc_protocol}"
		-o "${_dc_helper}/ARMSX2JITHelper"
	DEPENDS "${_dc_src}/Helper/JITExtension.swift" "${_dc_protocol}" "${_dc_deps}/StikJIT.framework/StikJIT"
	COMMENT "Building ARMSX2JITHelper.appex"
	VERBATIM)

# The LocalDevVPN packet tunnel.
set(_dc_tunnel "${_dc_dir}/ARMSX2Tunnel.appex")
file(MAKE_DIRECTORY "${_dc_tunnel}")
configure_file("${_dc_src}/Tunnel/Info.plist.in" "${_dc_tunnel}/Info.plist" @ONLY)
set(_dc_tunnel_sources
	"${_dc_src}/Tunnel/PacketTunnelProvider.swift"
	"${_dc_src}/Tunnel/Constants.swift"
	"${_dc_src}/Tunnel/CIDRValidator.swift")
add_custom_command(OUTPUT "${_dc_tunnel}/ARMSX2Tunnel"
	COMMAND "${_dc_swiftc}" -target "arm64-apple-ios${ARMSX2_IOS_DEPLOYMENT_TARGET}" ${_dc_swift_flags}
		-module-name ARMSX2Tunnel -parse-as-library -application-extension
		-Xlinker -e -Xlinker _NSExtensionMain -framework NetworkExtension
		${_dc_tunnel_sources} -o "${_dc_tunnel}/ARMSX2Tunnel"
	DEPENDS ${_dc_tunnel_sources}
	COMMENT "Building ARMSX2Tunnel.appex"
	VERBATIM)

add_custom_target(armsx2_devconnection DEPENDS
	"${_dc_ffi}/IDeviceFFI" "${_dc_helper}/ARMSX2JITHelper" "${_dc_tunnel}/ARMSX2Tunnel")
add_dependencies(ARMSX2iOS armsx2_devconnection)

# The app side: Swift/DeveloperConnection compiles its device code under this condition.
set_target_properties(ARMSX2iOS PROPERTIES
	XCODE_ATTRIBUTE_SWIFT_ACTIVE_COMPILATION_CONDITIONS "$(inherited) ARMSX2_DEVELOPER_CONNECTION"
	XCODE_ATTRIBUTE_SWIFT_INCLUDE_PATHS "$(inherited) ${_dc_deps}/idevice"
	XCODE_ATTRIBUTE_FRAMEWORK_SEARCH_PATHS "$(inherited) ${_dc_dir}")
target_link_libraries(ARMSX2iOS PRIVATE
	"-framework IDeviceFFI"
	"-framework NetworkExtension"
	"-framework ExtensionFoundation"
	"-framework BackgroundTasks"
	"-framework UserNotifications")

add_custom_command(TARGET ARMSX2iOS POST_BUILD
	COMMAND /bin/bash "${CMAKE_SOURCE_DIR}/scripts/install-devconnection.sh"
		"$<TARGET_BUNDLE_DIR:ARMSX2iOS>" "${_dc_dir}" "${_dc_deps}" "${_dc_src}/Notices"
	VERBATIM)
