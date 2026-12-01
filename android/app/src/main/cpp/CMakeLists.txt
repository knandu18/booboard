cmake_minimum_required(VERSION 3.22.1)
project(booboard_native LANGUAGES C CXX)

# BooBoard's native engines, one CMake project because AGP allows a single top-level CMakeLists.txt:
#   BOOBOARD_IMAGES  libbooboard_images.so  stable-diffusion.cpp (offline images)  -> images.cmake
#   BOOBOARD_WRITER  libbooboard_writer.so  llama.cpp (writing help)               -> writer.cmake
# Both are OFF unless asked for; android/app/build.gradle.kts passes them from `-P booboardImages=true` and
# `-P booboardWriter=true`. Built for arm64-v8a and x86_64 only. No network code in either library.
option(BOOBOARD_IMAGES "Build libbooboard_images.so (stable-diffusion.cpp)" OFF)
option(BOOBOARD_WRITER "Build libbooboard_writer.so (llama.cpp)" OFF)
# Absolute path of a llama.cpp source tree (the repository does not contain one yet, see third_party/README.md).
set(BOOBOARD_LLAMA_DIR "" CACHE PATH "llama.cpp source directory (needed when BOOBOARD_WRITER is ON)")
# Desktop-free command line test of the writer engine (not part of the APK): see writer_smoke.cpp.
option(BOOBOARD_WRITER_SMOKE "Also build the writer_smoke test executable" OFF)

if(NOT BOOBOARD_IMAGES AND NOT BOOBOARD_WRITER)
    message(FATAL_ERROR "Nothing to build: configure with -DBOOBOARD_IMAGES=ON and/or -DBOOBOARD_WRITER=ON")
endif()

# ---- Compiler and linker flags ---------------------------------------------------------------------------
# Optimise in every build type: an unoptimised ggml is unusably slow even for debugging the app.
set(CMAKE_C_FLAGS_DEBUG "-O2 -DNDEBUG")
set(CMAKE_CXX_FLAGS_DEBUG "-O2 -DNDEBUG")
set(CMAKE_C_FLAGS_RELEASE "-O3 -DNDEBUG")
set(CMAKE_CXX_FLAGS_RELEASE "-O3 -DNDEBUG")
# Hide everything except the JNI exports (version script in each engine); one section per function so
# --gc-sections can drop the model families this app never uses.
set(CMAKE_C_FLAGS "${CMAKE_C_FLAGS} -fvisibility=hidden -ffunction-sections -fdata-sections")
set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -fvisibility=hidden -fvisibility-inlines-hidden -ffunction-sections -fdata-sections")
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

if(BOOBOARD_IMAGES)
    include("${CMAKE_CURRENT_LIST_DIR}/images.cmake")
endif()

if(BOOBOARD_WRITER)
    include("${CMAKE_CURRENT_LIST_DIR}/writer.cmake")
endif()
