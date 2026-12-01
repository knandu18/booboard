# Writing-help engine: llama.cpp as libbooboard_writer.so. Included by CMakeLists.txt when BOOBOARD_WRITER is ON.
#
# llama.cpp comes from BOOBOARD_LLAMA_DIR (a local source tree, b10715 / 92cedc8; see third_party/README.md).
# stable-diffusion.cpp's ggml and llama.cpp's ggml both define a CMake target called `ggml`, so llama.cpp cannot be
# add_subdirectory()'d next to the Images engine. It is built by ExternalProject_Add instead: its own configure and
# build with the same toolchain, ABI, platform, STL and generator, producing static libraries that
# booboard_writer links. No network code: curl, OpenSSL, the server, RPC and every GPU backend are off.

if(NOT BOOBOARD_LLAMA_DIR OR NOT EXISTS "${BOOBOARD_LLAMA_DIR}/CMakeLists.txt" OR NOT EXISTS "${BOOBOARD_LLAMA_DIR}/include/llama.h")
    message(FATAL_ERROR "llama.cpp source not found (BOOBOARD_LLAMA_DIR='${BOOBOARD_LLAMA_DIR}'). "
        "Writing help needs a llama.cpp tree (b10715, commit 92cedc8, see third_party/README.md). "
        "Pass its absolute path to Gradle with -P booboardLlamaDir=C:/path/to/llama.cpp "
        "(or to CMake with -DBOOBOARD_LLAMA_DIR=...).")
endif()
get_filename_component(BOOBOARD_LLAMA_SRC "${BOOBOARD_LLAMA_DIR}" ABSOLUTE)

include(ExternalProject)
set(BOOBOARD_LLAMA_BIN "${CMAKE_CURRENT_BINARY_DIR}/llama")

# ---- llama.cpp as an external project --------------------------------------------------------------------
# Passed through so the sub-build is an Android build for the same ABI as this one.
set(BOOBOARD_LLAMA_PASSTHROUGH "")
foreach(var
        CMAKE_TOOLCHAIN_FILE CMAKE_MAKE_PROGRAM CMAKE_SYSTEM_NAME CMAKE_SYSTEM_VERSION
        CMAKE_ANDROID_ARCH_ABI CMAKE_ANDROID_NDK CMAKE_ANDROID_STL_TYPE
        ANDROID_ABI ANDROID_PLATFORM ANDROID_STL ANDROID_NDK ANDROID_ARM_MODE ANDROID_ARM_NEON
        ANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES
        CMAKE_C_COMPILER CMAKE_CXX_COMPILER CMAKE_C_COMPILER_TARGET CMAKE_CXX_COMPILER_TARGET CMAKE_SYSROOT)
    if(DEFINED ${var} AND NOT "${${var}}" STREQUAL "")
        list(APPEND BOOBOARD_LLAMA_PASSTHROUGH "-D${var}:STRING=${${var}}")
    endif()
endforeach()

set(BOOBOARD_LLAMA_ARM_ARCH "")
if("${ANDROID_ABI}" STREQUAL "arm64-v8a" OR "${CMAKE_ANDROID_ARCH_ABI}" STREQUAL "arm64-v8a")
    # Dot-product instructions (ARMv8.2-A) make the int8 matrix kernels of Q4_0 models several times faster.
    # OPEN QUESTION: phones that are ARMv8.0-only (Cortex-A53/A57/A72/A73 generation, before about 2018) would
    # crash with an illegal instruction. They need a plain armv8-a fallback (a second ABI-level library chosen at
    # runtime), or the engine is declared unsupported on them. Decide before shipping.
    list(APPEND BOOBOARD_LLAMA_ARM_ARCH "-DGGML_CPU_ARM_ARCH:STRING=armv8.2-a+dotprod")
endif()

set(BOOBOARD_LLAMA_LIBS
    "${BOOBOARD_LLAMA_BIN}/src/libllama.a"
    "${BOOBOARD_LLAMA_BIN}/ggml/src/libggml.a"
    "${BOOBOARD_LLAMA_BIN}/ggml/src/libggml-cpu.a"
    "${BOOBOARD_LLAMA_BIN}/ggml/src/libggml-base.a")

ExternalProject_Add(booboard_llama_external
    SOURCE_DIR "${BOOBOARD_LLAMA_SRC}"
    BINARY_DIR "${BOOBOARD_LLAMA_BIN}"
    PREFIX "${CMAKE_CURRENT_BINARY_DIR}/llama-ep"
    CMAKE_GENERATOR "${CMAKE_GENERATOR}"
    CMAKE_ARGS ${BOOBOARD_LLAMA_PASSTHROUGH}
    CMAKE_CACHE_ARGS
        # Always optimised: an unoptimised ggml is unusably slow, also in debug builds of the app.
        -DCMAKE_BUILD_TYPE:STRING=Release
        -DCMAKE_POSITION_INDEPENDENT_CODE:BOOL=ON
        "-DCMAKE_C_FLAGS:STRING=-ffunction-sections -fdata-sections"
        "-DCMAKE_CXX_FLAGS:STRING=-ffunction-sections -fdata-sections"
        -DBUILD_SHARED_LIBS:BOOL=OFF
        -DGGML_OPENMP:BOOL=OFF
        -DGGML_NATIVE:BOOL=OFF
        -DGGML_CCACHE:BOOL=OFF
        -DGGML_LTO:BOOL=OFF
        -DGGML_CPU_KLEIDIAI:BOOL=OFF
        -DGGML_VULKAN:BOOL=OFF
        -DGGML_OPENCL:BOOL=OFF
        -DGGML_CUDA:BOOL=OFF
        -DGGML_RPC:BOOL=OFF
        -DLLAMA_CURL:BOOL=OFF
        -DLLAMA_OPENSSL:BOOL=OFF
        -DLLAMA_LLGUIDANCE:BOOL=OFF
        -DLLAMA_BUILD_COMMON:BOOL=OFF
        -DLLAMA_BUILD_SERVER:BOOL=OFF
        -DLLAMA_BUILD_APP:BOOL=OFF
        -DLLAMA_BUILD_UI:BOOL=OFF
        -DLLAMA_USE_PREBUILT_UI:BOOL=OFF
        -DLLAMA_BUILD_TOOLS:BOOL=OFF
        -DLLAMA_BUILD_EXAMPLES:BOOL=OFF
        -DLLAMA_BUILD_TESTS:BOOL=OFF
        -DLLAMA_ALL_WARNINGS:BOOL=OFF
        ${BOOBOARD_LLAMA_ARM_ARCH}
    BUILD_COMMAND "${CMAKE_COMMAND}" --build "${BOOBOARD_LLAMA_BIN}" --target llama
    INSTALL_COMMAND ""
    BUILD_ALWAYS ON
    BUILD_BYPRODUCTS ${BOOBOARD_LLAMA_LIBS}
    USES_TERMINAL_BUILD OFF)

# ---- The engine, as objects shared by the JNI library and the smoke test --------------------------------
add_library(booboard_writer_engine OBJECT writer_engine.cpp)
target_include_directories(booboard_writer_engine PUBLIC
    "${CMAKE_CURRENT_LIST_DIR}"
    "${BOOBOARD_LLAMA_SRC}/include"
    "${BOOBOARD_LLAMA_SRC}/ggml/include")
target_compile_features(booboard_writer_engine PUBLIC cxx_std_17)
# The engine and the bridge are small and run next to ggml: optimise them in every build type.
target_compile_options(booboard_writer_engine PRIVATE -O2 -DNDEBUG)

# Static libraries of llama.cpp in link order (llama -> ggml -> ggml-cpu -> ggml-base).
add_library(booboard_llama_libs INTERFACE)
target_link_libraries(booboard_llama_libs INTERFACE ${BOOBOARD_LLAMA_LIBS} log)
set(BOOBOARD_WRITER_LINK_OPTIONS
    -Wl,--gc-sections
    -Wl,--exclude-libs,ALL
    -Wl,-z,max-page-size=16384
    -Wl,-z,common-page-size=16384
    -Wl,--build-id=none)

# ---- The JNI library -------------------------------------------------------------------------------------
add_library(booboard_writer SHARED booboard_writer_jni.cpp $<TARGET_OBJECTS:booboard_writer_engine>)
add_dependencies(booboard_writer booboard_llama_external)
target_include_directories(booboard_writer PRIVATE "${CMAKE_CURRENT_LIST_DIR}")
target_link_libraries(booboard_writer PRIVATE booboard_llama_libs)
target_compile_features(booboard_writer PRIVATE cxx_std_17)
target_compile_options(booboard_writer PRIVATE -O2 -DNDEBUG)
set_target_properties(booboard_writer PROPERTIES
    CXX_VISIBILITY_PRESET hidden
    VISIBILITY_INLINES_HIDDEN ON)
target_link_options(booboard_writer PRIVATE
    ${BOOBOARD_WRITER_LINK_OPTIONS}
    -Wl,--version-script=${CMAKE_CURRENT_LIST_DIR}/booboard_writer.map
    $<$<OR:$<CONFIG:Release>,$<CONFIG:MinSizeRel>>:-Wl,--strip-all>)
set_property(TARGET booboard_writer APPEND PROPERTY LINK_DEPENDS "${CMAKE_CURRENT_LIST_DIR}/booboard_writer.map")

# ---- Smoke test (not in the APK) -------------------------------------------------------------------------
if(BOOBOARD_WRITER_SMOKE)
    add_executable(writer_smoke writer_smoke.cpp $<TARGET_OBJECTS:booboard_writer_engine>)
    add_dependencies(writer_smoke booboard_llama_external)
    target_include_directories(writer_smoke PRIVATE "${CMAKE_CURRENT_LIST_DIR}")
    target_link_libraries(writer_smoke PRIVATE booboard_llama_libs)
    target_compile_features(writer_smoke PRIVATE cxx_std_17)
    target_link_options(writer_smoke PRIVATE -Wl,--gc-sections)
endif()
