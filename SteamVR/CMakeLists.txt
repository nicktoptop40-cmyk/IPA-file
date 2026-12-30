cmake_minimum_required(VERSION 3.20)
project(vrboxos CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
# Runtime estático: o driver não depende do pacote do Visual C++.
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
# Pasta com o openvr_driver.h oficial da Valve.
set(OPENVR_HEADERS "" CACHE PATH "Pasta com openvr_driver.h")

add_library(link STATIC src/video.cpp src/server.cpp)
target_include_directories(link PUBLIC src "${OPENVR_HEADERS}")
target_compile_definitions(link PUBLIC UNICODE _UNICODE NOMINMAX WIN32_LEAN_AND_MEAN _WIN32_WINNT=0x0A00 _CRT_SECURE_NO_WARNINGS)
target_compile_options(link PUBLIC /utf-8 /W3 /EHsc)
target_link_libraries(link PUBLIC d3d11 dxgi d3dcompiler mfplat mfuuid mf ole32 oleaut32 ws2_32 bcrypt dnsapi winmm shell32)

add_library(driver_vrboxos SHARED src/driver.cpp)
target_link_libraries(driver_vrboxos PRIVATE link)

add_executable(teste_driver testes/teste.cpp)
target_link_libraries(teste_driver PRIVATE link)
