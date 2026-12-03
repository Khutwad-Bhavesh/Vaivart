cmake_minimum_required(VERSION 3.18.1)
project(vaivart_audio C)

set(LAME_DIR ${CMAKE_CURRENT_SOURCE_DIR}/third_party/lame)
set(FLAC_DIR ${CMAKE_CURRENT_SOURCE_DIR}/third_party/flac)

add_library(lame STATIC
    ${LAME_DIR}/libmp3lame/VbrTag.c
    ${LAME_DIR}/libmp3lame/bitstream.c
    ${LAME_DIR}/libmp3lame/encoder.c
    ${LAME_DIR}/libmp3lame/fft.c
    ${LAME_DIR}/libmp3lame/gain_analysis.c
    ${LAME_DIR}/libmp3lame/id3tag.c
    ${LAME_DIR}/libmp3lame/lame.c
    ${LAME_DIR}/libmp3lame/newmdct.c
    ${LAME_DIR}/libmp3lame/presets.c
    ${LAME_DIR}/libmp3lame/psymodel.c
    ${LAME_DIR}/libmp3lame/quantize.c
    ${LAME_DIR}/libmp3lame/quantize_pvt.c
    ${LAME_DIR}/libmp3lame/reservoir.c
    ${LAME_DIR}/libmp3lame/set_get.c
    ${LAME_DIR}/libmp3lame/tables.c
    ${LAME_DIR}/libmp3lame/takehiro.c
    ${LAME_DIR}/libmp3lame/util.c
    ${LAME_DIR}/libmp3lame/vbrquantize.c
    ${LAME_DIR}/libmp3lame/version.c
)
target_include_directories(lame PRIVATE
    ${LAME_DIR}/config
    ${LAME_DIR}/include
    ${LAME_DIR}/libmp3lame
)
target_compile_definitions(lame PRIVATE HAVE_CONFIG_H=1)
target_compile_options(lame PRIVATE -O2 -fPIC)
target_link_libraries(lame PRIVATE m)

add_library(flac STATIC
    ${FLAC_DIR}/src/libFLAC/bitmath.c
    ${FLAC_DIR}/src/libFLAC/bitreader.c
    ${FLAC_DIR}/src/libFLAC/bitwriter.c
    ${FLAC_DIR}/src/libFLAC/cpu.c
    ${FLAC_DIR}/src/libFLAC/crc.c
    ${FLAC_DIR}/src/libFLAC/fixed.c
    ${FLAC_DIR}/src/libFLAC/float.c
    ${FLAC_DIR}/src/libFLAC/format.c
    ${FLAC_DIR}/src/libFLAC/lpc.c
    ${FLAC_DIR}/src/libFLAC/lpc_intrin_neon.c
    ${FLAC_DIR}/src/libFLAC/md5.c
    ${FLAC_DIR}/src/libFLAC/memory.c
    ${FLAC_DIR}/src/libFLAC/metadata_iterators.c
    ${FLAC_DIR}/src/libFLAC/metadata_object.c
    ${FLAC_DIR}/src/libFLAC/stream_decoder.c
    ${FLAC_DIR}/src/libFLAC/stream_encoder.c
    ${FLAC_DIR}/src/libFLAC/stream_encoder_framing.c
    ${FLAC_DIR}/src/libFLAC/window.c
)
target_include_directories(flac PRIVATE
    ${FLAC_DIR}/config
    ${FLAC_DIR}/include
    ${FLAC_DIR}/src/libFLAC/include
)
target_compile_definitions(flac PRIVATE
    HAVE_CONFIG_H=1
    FLAC__NO_DLL=1
    NDEBUG=1
)
target_compile_options(flac PRIVATE -O2 -fPIC)
target_link_libraries(flac PRIVATE m)

add_library(vaivart_audio SHARED
    vaivart_audio_jni.c
)
target_include_directories(vaivart_audio PRIVATE
    ${LAME_DIR}/include
    ${FLAC_DIR}/include
)
target_compile_definitions(vaivart_audio PRIVATE FLAC__NO_DLL=1)
target_compile_options(vaivart_audio PRIVATE -O2 -Wall)
target_link_options(vaivart_audio PRIVATE "-Wl,-z,max-page-size=16384")
target_link_libraries(vaivart_audio PRIVATE lame flac m log)
