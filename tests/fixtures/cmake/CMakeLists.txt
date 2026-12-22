cmake_minimum_required(VERSION 3.13)
project(calc VERSION 2.1.0 LANGUAGES C CXX)

set(CMAKE_C_STANDARD 11)
set(CMAKE_CXX_STANDARD 14)
set(CMAKE_C_FLAGS "${CMAKE_C_FLAGS} -Wshadow")

option(CALC_TRACE "Trace every operation" OFF)
option(CALC_TOOLS "Build the command line tool" ON)
set(CALC_BANNER "calc ready" CACHE STRING "Text printed at startup")
set(CALC_ROUND "near" CACHE STRING "Rounding mode")
set_property(CACHE CALC_ROUND PROPERTY STRINGS near down)

find_package(Threads REQUIRED)
include(GNUInstallDirs)

set(PLATFORM_SRC src/plat_other.c)
if(CMAKE_SYSTEM_NAME STREQUAL "Linux")
  set(PLATFORM_SRC src/plat_linux.c)
elseif(CMAKE_SYSTEM_NAME MATCHES "FreeBSD|NetBSD")
  set(PLATFORM_SRC src/plat_bsd.c)
endif()

add_subdirectory(lib)

if(CALC_TOOLS)
  add_executable(calc src/main.cpp ${PLATFORM_SRC})
  target_link_libraries(calc PRIVATE calc_core Threads::Threads)
  target_compile_definitions(calc PRIVATE BANNER="${CALC_BANNER}" VERSION="${PROJECT_VERSION}")
  if(CMAKE_C_COMPILER_ID MATCHES "GNU|Clang" AND NOT WIN32)
    target_compile_options(calc PRIVATE -Wextra)
  endif()
  install(TARGETS calc DESTINATION ${CMAKE_INSTALL_BINDIR})
endif()

install(FILES include/calc/calc.h DESTINATION ${CMAKE_INSTALL_INCLUDEDIR}/calc)
