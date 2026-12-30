#pragma once
#include <winsock2.h>
#include <ws2tcpip.h>

#include <atomic>
#include <functional>
#include <string>
#include <thread>
#include <vector>

#include "protocol.h"

void Log(const char* format, ...);
extern void (*g_logSink)(const char*);

struct ServerCallbacks {
    std::function<proto::Accepted(const proto::Hello&)> onHello;
    std::function<void(const proto::Pose&)> onPose;
    std::function<void()> onKeyframe;
    std::function<void(uint64_t)> onLaunch;
    std::function<void()> onDisconnect;
};

// Atende um iPhone por vez, só na rede local e só com o código certo.
class LinkServer {
public:
    ~LinkServer() { Stop(); }
    bool Start(uint16_t port, const std::string& code, ServerCallbacks callbacks);
    void Stop();
    bool IsConnected() const { return client_.load() != INVALID_SOCKET; }
    // Bloqueia enquanto a rede está cheia. Assim os quadros atrasados são pulados antes de codificar.
    bool SendVideo(const proto::VideoHeader& header, const std::vector<uint8_t>& data);

private:
    void Run();
    void Serve(SOCKET socket);
    void Announce(uint16_t port);

    std::string code_;
    ServerCallbacks callbacks_;
    std::thread thread_;
    std::atomic<bool> running_{false};
    std::atomic<SOCKET> listener_{INVALID_SOCKET};
    std::atomic<SOCKET> client_{INVALID_SOCKET};
    std::atomic<SOCKET> pending_{INVALID_SOCKET};
    void* instance_ = nullptr;
};

// Lê ou cria o código em %LOCALAPPDATA%\VRBoxOS\codigo.txt.
std::string LoadPairingCode();
bool Hmac(const std::string& key, const uint8_t* data, size_t size, uint8_t out[32]);
bool IsLocalAddress(const sockaddr_in& address);
