#pragma once
#include <winsock2.h>
#include <windows.h>
#include <strmif.h>
#include <codecapi.h>
#include <d3d11_4.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mftransform.h>
#include <wrl/client.h>

#include <atomic>
#include <functional>
#include <map>
#include <mutex>
#include <thread>
#include <vector>

using Microsoft::WRL::ComPtr;

struct Quat {
    float x = 0, y = 0, z = 0, w = 1;
};

struct EyeLayer {
    HANDLE texture = nullptr;
    float uMin = 0, vMin = 0, uMax = 1, vMax = 1;
};

struct Layer {
    EyeLayer eyes[2];
    Quat orientation;
};

// Codificador H.264 do Windows: o da placa de vídeo quando existe, senão o do processador.
class Encoder {
public:
    bool Start(int width, int height, int fps, int bitrate, bool allowHardware);
    void Stop();
    // `nv12` tem width * height * 3 / 2 bytes.
    bool Encode(const std::vector<uint8_t>& nv12, bool forceKeyframe, std::vector<uint8_t>& out, bool& isKeyframe);
    bool IsHardware() const { return isAsync_; }

private:
    bool Fail(const char* step, HRESULT result);
    bool Open(IMFActivate* activate, bool isAsync);
    bool Configure();
    bool Feed(const std::vector<uint8_t>& nv12);
    bool Drain(std::vector<uint8_t>& out, bool& isKeyframe);
    bool NextEvent(MediaEventType& type, DWORD timeout);

    int width_ = 0, height_ = 0, fps_ = 60, bitrate_ = 0;
    int64_t frame_ = 0;
    bool isAsync_ = false;
    int needInput_ = 0, haveOutput_ = 0;
    int reported_ = 0;
    ComPtr<IMFTransform> transform_;
    ComPtr<IMFMediaEventGenerator> events_;
    ComPtr<ICodecAPI> codec_;
    ComPtr<ID3D11Device> device_;
    ComPtr<IMFDXGIDeviceManager> manager_;
    std::vector<uint8_t> parameters_;
};

// Junta as camadas dos dois olhos em uma imagem lado a lado e codifica em outra thread.
class VideoPipeline {
public:
    using Sink = std::function<void(const std::vector<uint8_t>& data, bool isKeyframe, Quat orientation)>;

    ~VideoPipeline() { Stop(); }
    bool Start(int eyeSize, int fps, int bitrate, Sink sink, bool useWarp = false);
    void Stop();

    ID3D11Device* Device() const { return device_.Get(); }
    uint64_t AdapterLuid() const { return luid_; }
    bool CreateShared(uint32_t width, uint32_t height, uint32_t format, uint32_t samples, HANDLE handles[3]);
    void DestroyShared(HANDLE handle);
    void Present(const std::vector<Layer>& layers, HANDLE sync);
    void RequestKeyframe() { wantsKeyframe_ = true; }

private:
    struct Staging {
        ComPtr<ID3D11Texture2D> luma, chroma;
        Quat orientation;
    };

    bool CreateTargets();
    bool CreateShaders();
    ID3D11ShaderResourceView* ViewOf(HANDLE handle, bool& isGamma);
    void EncodeLoop();
    bool ReadBack(Staging& staging, std::vector<uint8_t>& nv12);

    int eye_ = 0, fps_ = 60, bitrate_ = 0;
    uint64_t luid_ = 0;
    Sink sink_;
    ComPtr<ID3D11Device> device_;
    ComPtr<ID3D11DeviceContext> context_;
    std::mutex gpu_;

    ComPtr<ID3D11VertexShader> vertex_;
    ComPtr<ID3D11PixelShader> layerShader_, lumaShader_, chromaShader_;
    ComPtr<ID3D11SamplerState> sampler_;
    ComPtr<ID3D11BlendState> blend_;
    ComPtr<ID3D11RasterizerState> raster_;
    ComPtr<ID3D11Buffer> constants_;
    ComPtr<ID3D11Texture2D> composed_, luma_, chroma_;
    ComPtr<ID3D11RenderTargetView> composedTarget_, lumaTarget_, chromaTarget_;
    ComPtr<ID3D11ShaderResourceView> composedView_;

    struct Shared {
        ComPtr<ID3D11Texture2D> texture;
        ComPtr<ID3D11ShaderResourceView> view;
        bool isGamma = false;
    };
    std::map<HANDLE, Shared> shared_;
    std::map<HANDLE, std::vector<HANDLE>> sets_;
    std::map<HANDLE, ComPtr<IDXGIKeyedMutex>> syncs_;

    Staging staging_[3];
    // Índices entre a thread do SteamVR e a do codificador: -1 quando vazio.
    std::mutex slots_;
    int ready_ = -1, reading_ = -1;
    HANDLE hasFrame_ = nullptr;
    std::atomic<bool> running_{false};
    std::atomic<bool> wantsKeyframe_{true};
    std::thread thread_;
};
