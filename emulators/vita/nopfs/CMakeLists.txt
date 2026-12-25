# In place of psvpfstools, which has no licence: build.sh --free (see emulators/vita/stage.py).
add_library(psvpfsparser STATIC nopfs.cpp)
target_include_directories(psvpfsparser PUBLIC ${CMAKE_CURRENT_SOURCE_DIR} ${CMAKE_SOURCE_DIR}/external/psvpfstools/libb64/include)
target_link_libraries(psvpfsparser PUBLIC libb64)
target_compile_features(psvpfsparser PUBLIC cxx_std_17)
