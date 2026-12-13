# Streaming engine

`rebuild.sh` builds the device and Apple silicon simulator archives. They contain the iOS Chiaki library from [Pylux `ca87a49a12bab071948f565ca53ffdad790775d3`](https://github.com/ForWard-Technologies-LLC/Pylux/tree/ca87a49a12bab071948f565ca53ffdad790775d3) and the static dependencies selected by its CMake build. They are not in the repository. The app links the matching archive for its SDK. Engine source and build configuration come from this pinned revision. The iOS adapters in `apps/playstation/Streaming` retain their original license headers.

To build both archives, run `bash apps/playstation/Vendor/Chiaki/rebuild.sh` from the repository with Xcode, CMake, Ninja, Python 3 with the `protobuf` module, and `protoc` on `PATH`. The script downloads the pinned sources into a temporary directory. Build prerequisites and dependency licenses are separate from the app’s Swift code.
