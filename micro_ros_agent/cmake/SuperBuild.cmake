# Copyright 2019 Proyectos y Sistemas de Mantenimiento SL (eProsima).
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# ---------------------------------------------------------------------------
# Outer SuperBuild for micro_ros_agent.
#
# This file orchestrates the chain:
#   private spdlog (with bundled fmt)
#       -> Micro XRCE-DDS Agent (system FastDDS, system spdlog == private one)
#           -> micro_ros_agent ROS 2 package
#
# Why a private spdlog?
# ---------------------
# Modern conda-forge ROS Jazzy environments ship fmt >= 10 (currently 12.x)
# and a matching spdlog (1.17). fmt >= 10 removed the implicit
# `operator<<`-based formatting that the Micro XRCE-DDS Agent (v2.4.3) and
# Fast DDS rely on for their endpoint / id / address types, so building the
# agent against the system spdlog/fmt fails with errors like:
#
#   error: 'fmt::v12::detail::type_is_unformattable_for<...>' has incomplete
#   type
#
# spdlog 1.10.0 still bundles fmt 8.1.1, which provides full
# auto-`operator<<` formatting. We build that as a private dependency and
# ask the agent's own SuperBuild to "use the system logger" pointing at it.
# ---------------------------------------------------------------------------

include(ExternalProject)

unset(_deps)

enable_language(C)
enable_language(CXX)

# ---------------------------------------------------------------------------
# Pinned versions
# ---------------------------------------------------------------------------
# Micro XRCE-DDS Agent: v2.4.3 matches Fast DDS 2.14.x (the version shipped
# with ROS 2 Jazzy via robostack-jazzy). v3.x of the agent requires Fast DDS
# 3.x and is therefore not usable here.
set(MICROXRCEDDS_AGENT_TAG "v2.4.3"
    CACHE STRING "Git tag of eProsima/Micro-XRCE-DDS-Agent to build.")
set(MICROXRCEDDS_AGENT_MAJOR "2"
    CACHE STRING "Expected MAJOR version of the Micro XRCE-DDS Agent.")

# spdlog 1.10.0 ships bundled fmt 8.1.1 (last release with implicit ostream
# formatting). This is the sweet spot for compatibility with the agent's
# existing log-call sites.
set(MICROROSAGENT_SPDLOG_TAG "v1.10.0"
    CACHE STRING "Git tag of gabime/spdlog to build for the agent.")

# ---------------------------------------------------------------------------
# Private install prefix used by the xrceagent SuperBuild dependencies.
# Keeping these isolated avoids polluting the colcon install/.
# ---------------------------------------------------------------------------
set(_uagent_deps_prefix "${PROJECT_BINARY_DIR}/agent_deps")

# Build a private spdlog with the bundled (older) fmt.
# BUILD_SHARED_LIBS=OFF + PIC=ON => one static archive that we can fold into
# microxrcedds_agent without exposing additional .so files.
ExternalProject_Add(spdlog_for_agent
    GIT_REPOSITORY
        https://github.com/gabime/spdlog.git
    GIT_TAG
        ${MICROROSAGENT_SPDLOG_TAG}
    PREFIX
        ${PROJECT_BINARY_DIR}/spdlog_for_agent
    INSTALL_DIR
        ${_uagent_deps_prefix}
    CMAKE_CACHE_ARGS
        -DCMAKE_INSTALL_PREFIX:PATH=<INSTALL_DIR>
        -DCMAKE_BUILD_TYPE:STRING=${CMAKE_BUILD_TYPE}
        -DCMAKE_C_COMPILER:FILEPATH=${CMAKE_C_COMPILER}
        -DCMAKE_CXX_COMPILER:FILEPATH=${CMAKE_CXX_COMPILER}
        -DCMAKE_POSITION_INDEPENDENT_CODE:BOOL=ON
        -DBUILD_SHARED_LIBS:BOOL=OFF
        -DSPDLOG_BUILD_EXAMPLES:BOOL=OFF
        -DSPDLOG_BUILD_BENCH:BOOL=OFF
        -DSPDLOG_BUILD_TESTS:BOOL=OFF
        -DSPDLOG_INSTALL:BOOL=ON
        -DSPDLOG_FMT_EXTERNAL:BOOL=OFF
)

# ---------------------------------------------------------------------------
# Build the Micro XRCE-DDS Agent itself, telling it to use the FastDDS,
# Fast-CDR and spdlog already provided to it (the latter being our private
# build above). Push our deps prefix to the *front* of CMAKE_PREFIX_PATH so
# that the inner SuperBuild's `find_package(spdlog 1)` resolves to ours
# first, instead of the (incompatible) conda spdlog 1.17.
# ---------------------------------------------------------------------------
set(_uagent_prefix_path "${_uagent_deps_prefix}")
list(APPEND _uagent_prefix_path "${CMAKE_INSTALL_PREFIX}")
list(APPEND _uagent_prefix_path "${CMAKE_PREFIX_PATH}")
if(DEFINED ENV{CMAKE_PREFIX_PATH})
    list(APPEND _uagent_prefix_path "$ENV{CMAKE_PREFIX_PATH}")
endif()
list(REMOVE_DUPLICATES _uagent_prefix_path)
# ExternalProject's CMAKE_CACHE_ARGS uses ';' as its arg separator, so we
# pass our list joined with '|' and tell ExternalProject about it via
# LIST_SEPARATOR.
string(REPLACE ";" "|" _uagent_prefix_path_arg "${_uagent_prefix_path}")

unset(xrceagent_DIR CACHE)
find_package(xrceagent ${MICROXRCEDDS_AGENT_MAJOR} EXACT QUIET)
if(NOT xrceagent_FOUND)
    ExternalProject_Add(xrceagent
            GIT_REPOSITORY
                https://github.com/eProsima/Micro-XRCE-DDS-Agent.git
            GIT_TAG
                ${MICROXRCEDDS_AGENT_TAG}
            PREFIX
                ${PROJECT_BINARY_DIR}/agent
            INSTALL_DIR
                ${CMAKE_INSTALL_PREFIX}
            DEPENDS
                spdlog_for_agent
            LIST_SEPARATOR "|"
            CMAKE_CACHE_ARGS
                -DCMAKE_CXX_COMPILER:FILEPATH=${CMAKE_CXX_COMPILER}
                -DCMAKE_C_COMPILER:FILEPATH=${CMAKE_C_COMPILER}
                -DCMAKE_BUILD_TYPE:STRING=${CMAKE_BUILD_TYPE}
                -DCMAKE_C_FLAGS:STRING=${CMAKE_C_FLAGS}
                -DCMAKE_CXX_FLAGS:STRING=${CMAKE_CXX_FLAGS}
                -DCMAKE_EXE_LINKER_FLAGS:STRING=${CMAKE_EXE_LINKER_FLAGS}
                -DCMAKE_SHARED_LINKER_FLAGS:STRING=${CMAKE_SHARED_LINKER_FLAGS}
                -DCMAKE_INSTALL_PREFIX:PATH=<INSTALL_DIR>
                -DCMAKE_PREFIX_PATH:STRING=${_uagent_prefix_path_arg}
                -DCMAKE_SYSTEM_NAME:STRING=${CMAKE_SYSTEM_NAME}
                -DCMAKE_POSITION_INDEPENDENT_CODE:BOOL=ON
                -DUAGENT_USE_SYSTEM_FASTDDS:BOOL=ON
                -DUAGENT_USE_SYSTEM_FASTCDR:BOOL=ON
                -DUAGENT_USE_SYSTEM_LOGGER:BOOL=ON
                -DUAGENT_CED_PROFILE:BOOL=OFF
                -DUAGENT_P2P_PROFILE:BOOL=OFF
                -DUAGENT_BUILD_EXECUTABLE:BOOL=OFF
                -DUAGENT_ISOLATED_INSTALL:BOOL=OFF
            )
endif()

# Main project (the ament `micro_ros_agent` package itself).
ExternalProject_Add(micro_ros_agent
    SOURCE_DIR
        ${PROJECT_SOURCE_DIR}
    BINARY_DIR
        ${CMAKE_CURRENT_BINARY_DIR}
    CMAKE_CACHE_ARGS
        -DMICROROSAGENT_SUPERBUILD:BOOL=OFF
    INSTALL_COMMAND
        ""
    DEPENDS
        xrceagent
    )
