#pragma once
#include <cstdint>

// Protocolo entre o driver e o app, sobre TCP. O mesmo está em Link/LinkProtocol.swift.
// Cada mensagem: tamanho do conteúdo (uint32), tipo (uint8), conteúdo. Tudo em little-endian.
namespace proto {

constexpr uint16_t kPort = 9460;
constexpr uint32_t kMaxIncoming = 4096;

enum Type : uint8_t {
    // PC para iPhone
    kChallenge = 1,  // 16 bytes aleatórios
    kAccepted = 2,   // Accepted
    kRejected = 3,   // vazio: código errado
    kVideo = 4,      // VideoHeader e H.264 Annex B
    // iPhone para PC
    kHello = 16,     // Hello
    kPose = 17,      // Pose
    kKeyframe = 18,  // vazio
    kLaunch = 19,    // uint64: Place ID do Roblox
};

#pragma pack(push, 1)
struct Accepted {
    uint16_t width, height;
    float fps;
    float tangentX, tangentY;
};

struct VideoHeader {
    uint8_t isKeyframe;
    float tangentX, tangentY;
    // Orientação da cabeça usada no quadro: x, y, z, w.
    float orientation[4];
};

struct Hello {
    // HMAC-SHA256 do desafio, com o código de pareamento como chave.
    uint8_t proof[32];
    float tangentX, tangentY;
    float ipd;
};

struct HandState {
    uint8_t isTracked;
    float orientation[4];
    float position[3];
    float stick[2];
    float trigger, grip;
    uint8_t buttons;  // 1: A ou X, 2: B ou Y, 4: menu
};

struct Pose {
    float orientation[4];
    float position[3];
    HandState hands[2];
};
#pragma pack(pop)

static_assert(sizeof(Accepted) == 16 && sizeof(VideoHeader) == 25 && sizeof(Hello) == 44, "layout");
static_assert(sizeof(HandState) == 46 && sizeof(Pose) == 120, "layout");

}  // namespace proto
