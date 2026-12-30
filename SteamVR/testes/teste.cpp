// Exercita vídeo e rede sem o SteamVR: desenha um padrão e o serve como o driver faria.
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <thread>

#include "server.h"
#include "video.h"

#include <mmsystem.h>

int main(int argc, char** argv) {
    int seconds = argc > 1 ? atoi(argv[1]) : 8;
    bool useWarp = argc > 2 && !strcmp(argv[2], "warp");
    g_logSink = [](const char* text) { printf("%s\n", text); fflush(stdout); };

    LinkServer server;
    VideoPipeline video;
    std::atomic<int> sent{0}, poses{0};
    const int eye = argc > 3 ? atoi(argv[3]) : 640;  // quadrado, um por olho
    bool ok = video.Start(eye, 60, eye > 640 ? 25000000 : 12000000, [&](const std::vector<uint8_t>& data, bool isKeyframe, Quat q) {
        proto::VideoHeader header = {(uint8_t)isKeyframe, 1, 1, {q.x, q.y, q.z, q.w}};
        if (server.SendVideo(header, data)) sent++;
    }, useWarp);
    if (!ok) return 1;

    HANDLE handles[2][3] = {};
    for (auto& set : handles) {
        if (!video.CreateShared(eye, eye, DXGI_FORMAT_R8G8B8A8_TYPELESS, 1, set)) return 2;
    }
    ServerCallbacks callbacks;
    callbacks.onHello = [&](const proto::Hello&) { return proto::Accepted{(uint16_t)(eye * 2), (uint16_t)eye, 60, 1, 1}; };
    callbacks.onPose = [&](const proto::Pose&) { poses++; };
    callbacks.onKeyframe = [&] { video.RequestKeyframe(); };
    callbacks.onLaunch = [](uint64_t place) { printf("abrir %llu\n", place); };
    callbacks.onDisconnect = [] { printf("desconectou\n"); };
    if (!server.Start(19460, "12345678", callbacks)) return 3;

    // Esquerda vermelha, direita azul, com uma faixa branca em cima e um bloco verde que anda.
    ComPtr<ID3D11Device1> device;
    ComPtr<ID3D11DeviceContext> context;
    ComPtr<ID3D11Device> writer;
    D3D11CreateDevice(nullptr, useWarp ? D3D_DRIVER_TYPE_WARP : D3D_DRIVER_TYPE_HARDWARE, nullptr, 0, nullptr, 0, D3D11_SDK_VERSION,
                      &writer, nullptr, &context);
    ComPtr<ID3D11Texture2D> textures[2][3];
    for (int e = 0; e < 2; e++) {
        for (int i = 0; i < 3; i++) {
            if (FAILED(writer->OpenSharedResource(handles[e][i], IID_PPV_ARGS(&textures[e][i])))) return 4;
        }
    }
    std::vector<uint8_t> pixels((size_t)eye * eye * 4);
    timeBeginPeriod(1);
    auto start = std::chrono::steady_clock::now();
    for (int frame = 0; frame < seconds * 60; frame++) {
        int index = frame % 3;
        for (int e = 0; e < 2; e++) {
            int block = (frame * 4) % (eye - 80);
            for (int y = 0; y < eye; y++) {
                for (int x = 0; x < eye; x++) {
                    uint8_t* p = &pixels[((size_t)y * eye + x) * 4];
                    bool isGreen = y >= 400 && y < 480 && x >= block && x < block + 80;
                    bool isWhite = y < 80;
                    p[0] = isWhite ? 255 : isGreen ? 0 : e == 0 ? 200 : 0;
                    p[1] = isWhite ? 255 : isGreen ? 200 : 0;
                    p[2] = isWhite ? 255 : isGreen ? 0 : e == 1 ? 200 : 0;
                    p[3] = 255;
                }
            }
            context->UpdateSubresource(textures[e][index].Get(), 0, nullptr, pixels.data(), eye * 4, 0);
        }
        context->Flush();
        Layer layer;
        layer.eyes[0].texture = handles[0][index];
        layer.eyes[1].texture = handles[1][index];
        layer.orientation = {0, std::sin(frame * 0.01f), 0, std::cos(frame * 0.01f)};
        if (server.IsConnected()) video.Present({layer}, nullptr);
        // Ritmo fixo de 60 quadros, para medir o codificador e não este desenho.
        std::this_thread::sleep_until(start + std::chrono::microseconds((frame + 1) * 1000000LL / 60));
    }
    printf("quadros %d poses %d\n", sent.load(), poses.load());
    server.Stop();
    video.Stop();
    return sent > 0 && poses > 0 ? 0 : 5;
}
