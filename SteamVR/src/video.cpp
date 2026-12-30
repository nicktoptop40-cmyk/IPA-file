#include "video.h"

#include <d3d10.h>
#include <d3dcompiler.h>
#include <dxgi1_2.h>
#include <mferror.h>
#include <mmsystem.h>

#include <algorithm>
#include <cstring>

#include "server.h"

// MARK: Codificador

static void SetValue(ICodecAPI* codec, const GUID& key, ULONG value, bool isBool = false) {
    if (!codec) return;
    VARIANT variant;
    VariantInit(&variant);
    if (isBool) {
        variant.vt = VT_BOOL;
        variant.boolVal = value ? VARIANT_TRUE : VARIANT_FALSE;
    } else {
        variant.vt = VT_UI4;
        variant.ulVal = value;
    }
    codec->SetValue(&key, &variant);
}

// Registra os primeiros erros, sem encher o log a cada quadro.
bool Encoder::Fail(const char* step, HRESULT result) {
    if (reported_++ < 12) Log("vrboxos: codificador, %s: %08x", step, (unsigned)result);
    return false;
}

bool Encoder::Start(int width, int height, int fps, int bitrate, bool allowHardware) {
    width_ = width;
    height_ = height;
    fps_ = fps;
    bitrate_ = bitrate;
    MFT_REGISTER_TYPE_INFO output = {MFMediaType_Video, MFVideoFormat_H264};
    for (bool isHardware : {true, false}) {
        if (isHardware && !allowHardware) continue;
        IMFActivate** list = nullptr;
        UINT32 count = 0;
        UINT32 flags = MFT_ENUM_FLAG_SORTANDFILTER | (isHardware ? MFT_ENUM_FLAG_HARDWARE : MFT_ENUM_FLAG_SYNCMFT);
        if (FAILED(MFTEnumEx(MFT_CATEGORY_VIDEO_ENCODER, flags, nullptr, &output, &list, &count))) continue;
        bool isOpen = false;
        for (UINT32 i = 0; i < count; i++) {
            if (!isOpen) isOpen = Open(list[i], isHardware);
            list[i]->Release();
        }
        CoTaskMemFree(list);
        if (isOpen) {
            Log("vrboxos: codificador %s", isHardware ? "da placa de video" : "do processador");
            return true;
        }
    }
    Log("vrboxos: nenhum codificador H.264");
    return false;
}

bool Encoder::Open(IMFActivate* activate, bool isAsync) {
    Stop();
    isAsync_ = isAsync;
    if (FAILED(activate->ActivateObject(IID_PPV_ARGS(&transform_)))) return false;
    if (Configure()) return true;
    Stop();
    activate->ShutdownObject();
    return false;
}

bool Encoder::Configure() {
    ComPtr<IMFAttributes> attributes;
    if (SUCCEEDED(transform_->GetAttributes(&attributes))) {
        if (isAsync_) attributes->SetUINT32(MF_TRANSFORM_ASYNC_UNLOCK, TRUE);
        attributes->SetUINT32(MF_LOW_LATENCY, TRUE);
    }
    HRESULT result = isAsync_ ? transform_.As(&events_) : S_OK;
    if (FAILED(result)) return Fail("eventos", result);
    transform_.As(&codec_);
    // TEMPORÁRIO: variantes para achar o que a placa exige.
    const int mode = getenv("VRB_MODO") ? atoi(getenv("VRB_MODO")) : 0;
    if (isAsync_ && (mode & 1)) {
        UINT token = 0;
        ComPtr<ID3D10Multithread> guard;
        result = D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, D3D11_CREATE_DEVICE_VIDEO_SUPPORT | D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                                   nullptr, 0, D3D11_SDK_VERSION, &device_, nullptr, nullptr);
        if (SUCCEEDED(result) && SUCCEEDED(device_.As(&guard))) guard->SetMultithreadProtected(TRUE);
        if (SUCCEEDED(result)) result = MFCreateDXGIDeviceManager(&token, &manager_);
        if (SUCCEEDED(result)) result = manager_->ResetDevice(device_.Get(), token);
        if (SUCCEEDED(result)) result = transform_->ProcessMessage(MFT_MESSAGE_SET_D3D_MANAGER, (ULONG_PTR)manager_.Get());
        if (FAILED(result)) Fail("placa", result);
    }
    if (!(mode & 2)) {
    SetValue(codec_.Get(), CODECAPI_AVEncCommonRateControlMode, eAVEncCommonRateControlMode_CBR);
    SetValue(codec_.Get(), CODECAPI_AVEncCommonMeanBitRate, bitrate_);
    SetValue(codec_.Get(), CODECAPI_AVLowLatencyMode, 1, true);
    SetValue(codec_.Get(), CODECAPI_AVEncMPVDefaultBPictureCount, 0);
    // Quadros completos só quando o app pede: a rede é TCP e não perde dados.
    SetValue(codec_.Get(), CODECAPI_AVEncMPVGOPSize, fps_ * 10);
    }

    ComPtr<IMFMediaType> output, input;
    MFCreateMediaType(&output);
    output->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
    output->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_H264);
    output->SetUINT32(MF_MT_AVG_BITRATE, bitrate_);
    output->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
    output->SetUINT32(MF_MT_MPEG2_PROFILE, eAVEncH264VProfile_Main);
    MFSetAttributeSize(output.Get(), MF_MT_FRAME_SIZE, width_, height_);
    MFSetAttributeRatio(output.Get(), MF_MT_FRAME_RATE, fps_, 1);
    MFSetAttributeRatio(output.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);
    result = transform_->SetOutputType(0, output.Get(), 0);
    if (FAILED(result)) return Fail("formato de saida", result);

    MFCreateMediaType(&input);
    input->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
    input->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_NV12);
    input->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
    MFSetAttributeSize(input.Get(), MF_MT_FRAME_SIZE, width_, height_);
    MFSetAttributeRatio(input.Get(), MF_MT_FRAME_RATE, fps_, 1);
    MFSetAttributeRatio(input.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);
    result = transform_->SetInputType(0, input.Get(), 0);
    if (FAILED(result)) return Fail("formato de entrada", result);

    ComPtr<IMFMediaType> current;
    UINT32 size = 0;
    if (SUCCEEDED(transform_->GetOutputCurrentType(0, &current)) &&
        SUCCEEDED(current->GetBlobSize(MF_MT_MPEG_SEQUENCE_HEADER, &size)) && size > 0) {
        parameters_.resize(size);
        current->GetBlob(MF_MT_MPEG_SEQUENCE_HEADER, parameters_.data(), size, nullptr);
    }
    result = transform_->ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0);
    if (SUCCEEDED(result)) result = transform_->ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0);
    return SUCCEEDED(result) || Fail("inicio", result);
}

void Encoder::Stop() {
    if (transform_) transform_->ProcessMessage(MFT_MESSAGE_NOTIFY_END_OF_STREAM, 0);
    ComPtr<IMFShutdown> shutdown;
    if (transform_ && SUCCEEDED(transform_.As(&shutdown))) shutdown->Shutdown();
    events_.Reset();
    codec_.Reset();
    transform_.Reset();
    parameters_.clear();
    needInput_ = haveOutput_ = 0;
    frame_ = 0;
}

bool Encoder::NextEvent(MediaEventType& type, DWORD timeout) {
    ULONGLONG limit = GetTickCount64() + timeout;
    while (true) {
        ComPtr<IMFMediaEvent> event;
        HRESULT result = events_->GetEvent(MF_EVENT_FLAG_NO_WAIT, &event);
        if (SUCCEEDED(result)) return SUCCEEDED(event->GetType(&type));
        if (result != MF_E_NO_EVENTS_AVAILABLE) return Fail("evento", result);
        if (GetTickCount64() >= limit) return false;
        Sleep(1);
    }
}

bool Encoder::Feed(const std::vector<uint8_t>& nv12) {
    ComPtr<IMFMediaBuffer> buffer;
    ComPtr<IMFSample> sample;
    BYTE* target = nullptr;
    if (FAILED(MFCreateMemoryBuffer((DWORD)nv12.size(), &buffer)) || FAILED(buffer->Lock(&target, nullptr, nullptr))) return false;
    memcpy(target, nv12.data(), nv12.size());
    buffer->Unlock();
    buffer->SetCurrentLength((DWORD)nv12.size());
    MFCreateSample(&sample);
    sample->AddBuffer(buffer.Get());
    LONGLONG duration = 10000000 / fps_;
    sample->SetSampleTime(frame_++ * duration);
    sample->SetSampleDuration(duration);
    HRESULT result = transform_->ProcessInput(0, sample.Get(), 0);
    return SUCCEEDED(result) || Fail("entrada", result);
}

bool Encoder::Drain(std::vector<uint8_t>& out, bool& isKeyframe) {
    MFT_OUTPUT_STREAM_INFO info = {};
    transform_->GetOutputStreamInfo(0, &info);
    MFT_OUTPUT_DATA_BUFFER output = {};
    ComPtr<IMFSample> own;
    if (!(info.dwFlags & (MFT_OUTPUT_STREAM_PROVIDES_SAMPLES | MFT_OUTPUT_STREAM_CAN_PROVIDE_SAMPLES))) {
        ComPtr<IMFMediaBuffer> buffer;
        MFCreateSample(&own);
        if (FAILED(MFCreateMemoryBuffer(std::max<DWORD>(info.cbSize, width_ * height_ * 2), &buffer))) return false;
        own->AddBuffer(buffer.Get());
        output.pSample = own.Get();
    }
    DWORD status = 0;
    HRESULT result = transform_->ProcessOutput(0, 1, &output, &status);
    if (output.pEvents) output.pEvents->Release();
    if (result == MF_E_TRANSFORM_STREAM_CHANGE) {
        ComPtr<IMFMediaType> type;
        if (SUCCEEDED(transform_->GetOutputAvailableType(0, 0, &type))) transform_->SetOutputType(0, type.Get(), 0);
        if (output.pSample && output.pSample != own.Get()) output.pSample->Release();
        return false;
    }
    if (result == MF_E_TRANSFORM_NEED_MORE_INPUT) return false;
    if (FAILED(result) || !output.pSample) return Fail("saida", result);

    ComPtr<IMFSample> sample;
    if (output.pSample == own.Get()) sample = own; else sample.Attach(output.pSample);
    UINT32 clean = 0;
    if (SUCCEEDED(sample->GetUINT32(MFSampleExtension_CleanPoint, &clean)) && clean) isKeyframe = true;
    ComPtr<IMFMediaBuffer> buffer;
    BYTE* data = nullptr;
    DWORD size = 0;
    if (FAILED(sample->ConvertToContiguousBuffer(&buffer)) || FAILED(buffer->Lock(&data, nullptr, &size))) return false;
    out.insert(out.end(), data, data + size);
    buffer->Unlock();
    return true;
}

static bool HasParameters(const std::vector<uint8_t>& data) {
    for (size_t i = 0; i + 3 < data.size() && i < 256; i++) {
        if (data[i] == 0 && data[i + 1] == 0 && data[i + 2] == 1 && (data[i + 3] & 31) == 7) return true;
    }
    return false;
}

bool Encoder::Encode(const std::vector<uint8_t>& nv12, bool forceKeyframe, std::vector<uint8_t>& out, bool& isKeyframe) {
    out.clear();
    isKeyframe = false;
    if (!transform_) return false;
    if (forceKeyframe && !(frame_ == 0 && getenv("VRB_MODO") && (atoi(getenv("VRB_MODO")) & 4))) SetValue(codec_.Get(), CODECAPI_AVEncVideoForceKeyFrame, 1);
    if (isAsync_) {
        MediaEventType type;
        while (needInput_ == 0) {
            if (!NextEvent(type, 500)) return Fail("sem pedido de quadro", 0);
            if (type == METransformNeedInput) needInput_++;
            if (type == METransformHaveOutput) haveOutput_++;
        }
        needInput_--;
        if (!Feed(nv12)) return false;
        // Em baixa latência cada quadro sai logo. Sem resposta, ele vem junto do próximo.
        while (haveOutput_ == 0 && NextEvent(type, 40)) {
            if (type == METransformNeedInput) needInput_++;
            if (type == METransformHaveOutput) haveOutput_++;
        }
        while (haveOutput_ > 0) {
            haveOutput_--;
            Drain(out, isKeyframe);
        }
    } else {
        if (!Feed(nv12)) return false;
        while (Drain(out, isKeyframe)) {}
    }
    if (out.empty()) return Fail("quadro sem saida", 0);
    if (isKeyframe && !HasParameters(out) && !parameters_.empty()) {
        out.insert(out.begin(), parameters_.begin(), parameters_.end());
    }
    return true;
}

// MARK: Imagem

static const char* kShaders = R"(
cbuffer Constants : register(b0) { float4 bounds; float4 options; };
Texture2D image : register(t0);
SamplerState linearSampler : register(s0);
struct V { float4 position : SV_Position; float2 uv : TEXCOORD0; };

V vs(uint id : SV_VertexID) {
    float2 corner = float2((id << 1) & 2, id & 2);
    V v;
    v.position = float4(corner.x * 2 - 1, 1 - corner.y * 2, 0, 1);
    v.uv = corner;
    return v;
}
float4 layer(V v) : SV_Target {
    float4 color = image.Sample(linearSampler, lerp(bounds.xy, bounds.zw, v.uv));
    // Texturas comuns de 8 bits guardam a cor já com gama.
    if (options.x > 0) color.rgb = color.rgb <= 0.04045 ? color.rgb / 12.92 : pow(abs(color.rgb + 0.055) / 1.055, 2.4);
    return color;
}
// BT.709, faixa de video.
float luma(V v) : SV_Target {
    float3 c = image.Sample(linearSampler, v.uv).rgb;
    return 16.0 / 255 + dot(c, float3(0.18259, 0.61423, 0.06201));
}
float2 chroma(V v) : SV_Target {
    float3 c = image.Sample(linearSampler, v.uv).rgb;
    return 128.0 / 255 + float2(dot(c, float3(-0.10064, -0.33857, 0.43922)), dot(c, float3(0.43922, -0.39894, -0.04027)));
}
)";

static DXGI_FORMAT ViewFormat(DXGI_FORMAT format, bool& isGamma) {
    isGamma = false;
    switch (format) {
        case DXGI_FORMAT_R8G8B8A8_TYPELESS: return DXGI_FORMAT_R8G8B8A8_UNORM_SRGB;
        case DXGI_FORMAT_B8G8R8A8_TYPELESS: return DXGI_FORMAT_B8G8R8A8_UNORM_SRGB;
        case DXGI_FORMAT_B8G8R8X8_TYPELESS: return DXGI_FORMAT_B8G8R8X8_UNORM_SRGB;
        case DXGI_FORMAT_R16G16B16A16_TYPELESS: return DXGI_FORMAT_R16G16B16A16_FLOAT;
        case DXGI_FORMAT_R10G10B10A2_TYPELESS: isGamma = true; return DXGI_FORMAT_R10G10B10A2_UNORM;
        case DXGI_FORMAT_R8G8B8A8_UNORM:
        case DXGI_FORMAT_B8G8R8A8_UNORM:
        case DXGI_FORMAT_B8G8R8X8_UNORM:
        case DXGI_FORMAT_R10G10B10A2_UNORM: isGamma = true; return format;
        default: return format;
    }
}

static bool IsDepth(uint32_t format) {
    switch (format) {
        case DXGI_FORMAT_R32G8X24_TYPELESS: case DXGI_FORMAT_D32_FLOAT_S8X24_UINT:
        case DXGI_FORMAT_R32_TYPELESS: case DXGI_FORMAT_D32_FLOAT:
        case DXGI_FORMAT_R24G8_TYPELESS: case DXGI_FORMAT_D24_UNORM_S8_UINT:
        case DXGI_FORMAT_R16_TYPELESS: case DXGI_FORMAT_D16_UNORM: return true;
        default: return false;
    }
}

bool VideoPipeline::Start(int eyeSize, int fps, int bitrate, Sink sink, bool useWarp) {
    eye_ = eyeSize / 16 * 16;
    fps_ = fps;
    bitrate_ = bitrate;
    sink_ = std::move(sink);
    D3D_FEATURE_LEVEL level = D3D_FEATURE_LEVEL_11_0;
    if (FAILED(D3D11CreateDevice(nullptr, useWarp ? D3D_DRIVER_TYPE_WARP : D3D_DRIVER_TYPE_HARDWARE, nullptr,
                                 D3D11_CREATE_DEVICE_BGRA_SUPPORT, &level, 1, D3D11_SDK_VERSION, &device_, nullptr, &context_))) {
        Log("vrboxos: Direct3D 11 indisponivel");
        return false;
    }
    ComPtr<IDXGIDevice> dxgi;
    ComPtr<IDXGIAdapter> adapter;
    DXGI_ADAPTER_DESC description = {};
    if (SUCCEEDED(device_.As(&dxgi)) && SUCCEEDED(dxgi->GetAdapter(&adapter)) && SUCCEEDED(adapter->GetDesc(&description))) {
        memcpy(&luid_, &description.AdapterLuid, sizeof(luid_));
    }
    if (!CreateShaders() || !CreateTargets()) {
        Log("vrboxos: falha ao preparar a imagem");
        return false;
    }
    hasFrame_ = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    running_ = true;
    thread_ = std::thread([this] { EncodeLoop(); });
    return true;
}

void VideoPipeline::Stop() {
    if (running_.exchange(false)) {
        SetEvent(hasFrame_);
        if (thread_.joinable()) thread_.join();
        CloseHandle(hasFrame_);
    }
}

bool VideoPipeline::CreateShaders() {
    auto compile = [](const char* entry, const char* target, ComPtr<ID3DBlob>& blob) {
        ComPtr<ID3DBlob> errors;
        HRESULT result = D3DCompile(kShaders, strlen(kShaders), nullptr, nullptr, nullptr, entry, target, 0, 0, &blob, &errors);
        if (errors) Log("vrboxos: %s", (const char*)errors->GetBufferPointer());
        return SUCCEEDED(result);
    };
    ComPtr<ID3DBlob> vertex, layer, luma, chroma;
    if (!compile("vs", "vs_5_0", vertex) || !compile("layer", "ps_5_0", layer) || !compile("luma", "ps_5_0", luma) ||
        !compile("chroma", "ps_5_0", chroma)) return false;
    device_->CreateVertexShader(vertex->GetBufferPointer(), vertex->GetBufferSize(), nullptr, &vertex_);
    device_->CreatePixelShader(layer->GetBufferPointer(), layer->GetBufferSize(), nullptr, &layerShader_);
    device_->CreatePixelShader(luma->GetBufferPointer(), luma->GetBufferSize(), nullptr, &lumaShader_);
    device_->CreatePixelShader(chroma->GetBufferPointer(), chroma->GetBufferSize(), nullptr, &chromaShader_);

    D3D11_SAMPLER_DESC sampler = {};
    sampler.Filter = D3D11_FILTER_MIN_MAG_MIP_LINEAR;
    sampler.AddressU = sampler.AddressV = sampler.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
    device_->CreateSamplerState(&sampler, &sampler_);
    D3D11_BLEND_DESC blend = {};
    auto& target = blend.RenderTarget[0];
    target.BlendEnable = TRUE;
    target.SrcBlend = D3D11_BLEND_SRC_ALPHA;
    target.DestBlend = D3D11_BLEND_INV_SRC_ALPHA;
    target.BlendOp = target.BlendOpAlpha = D3D11_BLEND_OP_ADD;
    target.SrcBlendAlpha = D3D11_BLEND_ONE;
    target.DestBlendAlpha = D3D11_BLEND_INV_SRC_ALPHA;
    target.RenderTargetWriteMask = D3D11_COLOR_WRITE_ENABLE_ALL;
    device_->CreateBlendState(&blend, &blend_);
    D3D11_RASTERIZER_DESC raster = {};
    raster.FillMode = D3D11_FILL_SOLID;
    raster.CullMode = D3D11_CULL_NONE;
    raster.DepthClipEnable = TRUE;
    device_->CreateRasterizerState(&raster, &raster_);
    D3D11_BUFFER_DESC buffer = {32, D3D11_USAGE_DEFAULT, D3D11_BIND_CONSTANT_BUFFER, 0, 0, 0};
    device_->CreateBuffer(&buffer, nullptr, &constants_);
    return vertex_ && layerShader_ && lumaShader_ && chromaShader_ && sampler_ && blend_ && raster_ && constants_;
}

bool VideoPipeline::CreateTargets() {
    auto make = [&](int width, int height, DXGI_FORMAT format, bool isStaging, ComPtr<ID3D11Texture2D>& texture) {
        D3D11_TEXTURE2D_DESC desc = {};
        desc.Width = width;
        desc.Height = height;
        desc.MipLevels = desc.ArraySize = desc.SampleDesc.Count = 1;
        desc.Format = format;
        desc.Usage = isStaging ? D3D11_USAGE_STAGING : D3D11_USAGE_DEFAULT;
        desc.BindFlags = isStaging ? 0 : D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
        desc.CPUAccessFlags = isStaging ? D3D11_CPU_ACCESS_READ : 0;
        return SUCCEEDED(device_->CreateTexture2D(&desc, nullptr, &texture));
    };
    int width = eye_ * 2;
    if (!make(width, eye_, DXGI_FORMAT_B8G8R8A8_TYPELESS, false, composed_) || !make(width, eye_, DXGI_FORMAT_R8_UNORM, false, luma_) ||
        !make(eye_, eye_ / 2, DXGI_FORMAT_R8G8_UNORM, false, chroma_)) return false;
    // Mistura as camadas em luz linear e lê o resultado com gama, como o vídeo espera.
    D3D11_RENDER_TARGET_VIEW_DESC target = {};
    target.Format = DXGI_FORMAT_B8G8R8A8_UNORM_SRGB;
    target.ViewDimension = D3D11_RTV_DIMENSION_TEXTURE2D;
    D3D11_SHADER_RESOURCE_VIEW_DESC view = {};
    view.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
    view.ViewDimension = D3D11_SRV_DIMENSION_TEXTURE2D;
    view.Texture2D.MipLevels = 1;
    if (FAILED(device_->CreateRenderTargetView(composed_.Get(), &target, &composedTarget_)) ||
        FAILED(device_->CreateShaderResourceView(composed_.Get(), &view, &composedView_)) ||
        FAILED(device_->CreateRenderTargetView(luma_.Get(), nullptr, &lumaTarget_)) ||
        FAILED(device_->CreateRenderTargetView(chroma_.Get(), nullptr, &chromaTarget_))) return false;
    for (auto& staging : staging_) {
        if (!make(width, eye_, DXGI_FORMAT_R8_UNORM, true, staging.luma) ||
            !make(eye_, eye_ / 2, DXGI_FORMAT_R8G8_UNORM, true, staging.chroma)) return false;
    }
    return true;
}

bool VideoPipeline::CreateShared(uint32_t width, uint32_t height, uint32_t format, uint32_t samples, HANDLE handles[3]) {
    std::lock_guard<std::mutex> lock(gpu_);
    std::vector<HANDLE> set;
    for (int i = 0; i < 3; i++) {
        D3D11_TEXTURE2D_DESC desc = {};
        desc.Width = width;
        desc.Height = height;
        desc.MipLevels = desc.ArraySize = 1;
        desc.Format = (DXGI_FORMAT)format;
        desc.SampleDesc.Count = std::max(samples, 1u);
        desc.Usage = D3D11_USAGE_DEFAULT;
        desc.BindFlags = D3D11_BIND_SHADER_RESOURCE | (IsDepth(format) ? D3D11_BIND_DEPTH_STENCIL : D3D11_BIND_RENDER_TARGET);
        desc.MiscFlags = D3D11_RESOURCE_MISC_SHARED;
        Shared shared;
        ComPtr<IDXGIResource> resource;
        HANDLE handle = nullptr;
        HRESULT result = device_->CreateTexture2D(&desc, nullptr, &shared.texture);
        if (FAILED(result) || FAILED(shared.texture.As(&resource)) || FAILED(resource->GetSharedHandle(&handle))) {
            Log("vrboxos: textura %ux%u formato %u falhou (%08x)", width, height, format, (unsigned)result);
            for (HANDLE made : set) shared_.erase(made);
            return false;
        }
        shared_[handle] = shared;
        set.push_back(handle);
        handles[i] = handle;
    }
    for (HANDLE handle : set) sets_[handle] = set;
    return true;
}

void VideoPipeline::DestroyShared(HANDLE handle) {
    std::lock_guard<std::mutex> lock(gpu_);
    auto found = sets_.find(handle);
    if (found == sets_.end()) return;
    std::vector<HANDLE> set = found->second;
    for (HANDLE item : set) {
        shared_.erase(item);
        sets_.erase(item);
    }
}

ID3D11ShaderResourceView* VideoPipeline::ViewOf(HANDLE handle, bool& isGamma) {
    auto found = shared_.find(handle);
    if (found == shared_.end()) return nullptr;
    Shared& shared = found->second;
    if (!shared.view) {
        D3D11_TEXTURE2D_DESC desc;
        shared.texture->GetDesc(&desc);
        D3D11_SHADER_RESOURCE_VIEW_DESC view = {};
        view.Format = ViewFormat(desc.Format, shared.isGamma);
        view.ViewDimension = D3D11_SRV_DIMENSION_TEXTURE2D;
        view.Texture2D.MipLevels = 1;
        if (desc.SampleDesc.Count > 1 || FAILED(device_->CreateShaderResourceView(shared.texture.Get(), &view, &shared.view))) return nullptr;
    }
    isGamma = shared.isGamma;
    return shared.view.Get();
}

void VideoPipeline::Present(const std::vector<Layer>& layers, HANDLE sync) {
    if (layers.empty()) return;
    std::lock_guard<std::mutex> lock(gpu_);

    // A textura de sincronia garante que o jogo terminou de desenhar.
    ComPtr<IDXGIKeyedMutex> mutex;
    if (sync) {
        auto& cached = syncs_[sync];
        ComPtr<ID3D11Texture2D> texture;
        if (!cached && SUCCEEDED(device_->OpenSharedResource(sync, IID_PPV_ARGS(&texture)))) texture.As(&cached);
        mutex = cached;
    }
    if (mutex && mutex->AcquireSync(0, 10) != S_OK) return;

    int slot = -1;
    {
        std::lock_guard<std::mutex> slots(slots_);
        for (int i = 0; i < 3 && slot < 0; i++) {
            if (i != ready_ && i != reading_) slot = i;
        }
    }

    ID3D11Buffer* constants = constants_.Get();
    ID3D11SamplerState* sampler = sampler_.Get();
    context_->ClearState();
    context_->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    context_->VSSetShader(vertex_.Get(), nullptr, 0);
    context_->RSSetState(raster_.Get());
    context_->PSSetSamplers(0, 1, &sampler);
    context_->PSSetConstantBuffers(0, 1, &constants);

    const float black[4] = {0, 0, 0, 1};
    context_->ClearRenderTargetView(composedTarget_.Get(), black);
    ID3D11RenderTargetView* target = composedTarget_.Get();
    context_->OMSetRenderTargets(1, &target, nullptr);
    context_->PSSetShader(layerShader_.Get(), nullptr, 0);
    for (size_t index = 0; index < layers.size(); index++) {
        // A primeira camada é o jogo, opaca. As outras são menus por cima.
        context_->OMSetBlendState(index == 0 ? nullptr : blend_.Get(), nullptr, 0xffffffff);
        for (int eye = 0; eye < 2; eye++) {
            const EyeLayer& source = layers[index].eyes[eye];
            bool isGamma = false;
            ID3D11ShaderResourceView* view = ViewOf(source.texture, isGamma);
            if (!view) continue;
            float values[8] = {source.uMin, source.vMin, source.uMax, source.vMax, isGamma ? 1.f : 0.f, 0, 0, 0};
            context_->UpdateSubresource(constants, 0, nullptr, values, 0, 0);
            D3D11_VIEWPORT viewport = {(float)(eye * eye_), 0, (float)eye_, (float)eye_, 0, 1};
            context_->RSSetViewports(1, &viewport);
            context_->PSSetShaderResources(0, 1, &view);
            context_->Draw(3, 0);
        }
    }
    ID3D11RenderTargetView* none = nullptr;
    context_->OMSetRenderTargets(1, &none, nullptr);
    if (mutex) {
        context_->Flush();
        mutex->ReleaseSync(0);
    }

    context_->OMSetBlendState(nullptr, nullptr, 0xffffffff);
    ID3D11ShaderResourceView* composed = composedView_.Get();
    auto convert = [&](ID3D11RenderTargetView* output, ID3D11PixelShader* shader, float width, float height) {
        D3D11_VIEWPORT viewport = {0, 0, width, height, 0, 1};
        context_->RSSetViewports(1, &viewport);
        context_->OMSetRenderTargets(1, &output, nullptr);
        context_->PSSetShaderResources(0, 1, &composed);
        context_->PSSetShader(shader, nullptr, 0);
        context_->Draw(3, 0);
    };
    convert(lumaTarget_.Get(), lumaShader_.Get(), (float)eye_ * 2, (float)eye_);
    convert(chromaTarget_.Get(), chromaShader_.Get(), (float)eye_, (float)eye_ / 2);
    context_->CopyResource(staging_[slot].luma.Get(), luma_.Get());
    context_->CopyResource(staging_[slot].chroma.Get(), chroma_.Get());
    context_->Flush();
    staging_[slot].orientation = layers[0].orientation;
    {
        std::lock_guard<std::mutex> slots(slots_);
        ready_ = slot;
    }
    SetEvent(hasFrame_);
}

bool VideoPipeline::ReadBack(Staging& staging, std::vector<uint8_t>& nv12) {
    const int width = eye_ * 2, height = eye_;
    auto copy = [&](ID3D11Texture2D* texture, int rows, uint8_t* target) {
        for (int attempt = 0; attempt < 200; attempt++) {
            {
                std::lock_guard<std::mutex> lock(gpu_);
                D3D11_MAPPED_SUBRESOURCE mapped = {};
                HRESULT result = context_->Map(texture, 0, D3D11_MAP_READ, D3D11_MAP_FLAG_DO_NOT_WAIT, &mapped);
                if (SUCCEEDED(result)) {
                    for (int y = 0; y < rows; y++) memcpy(target + (size_t)y * width, (uint8_t*)mapped.pData + (size_t)y * mapped.RowPitch, width);
                    context_->Unmap(texture, 0);
                    return true;
                }
                if (result != DXGI_ERROR_WAS_STILL_DRAWING) return false;
            }
            Sleep(1);
        }
        return false;
    };
    nv12.resize((size_t)width * height * 3 / 2);
    return copy(staging.luma.Get(), height, nv12.data()) && copy(staging.chroma.Get(), height / 2, nv12.data() + (size_t)width * height);
}

void VideoPipeline::EncodeLoop() {
    CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    MFStartup(MF_VERSION, MFSTARTUP_LITE);
    timeBeginPeriod(1);
    {
        Encoder encoder;
        bool allowHardware = true, hasWorked = false;
        bool isOpen = encoder.Start(eye_ * 2, eye_, fps_, bitrate_, allowHardware);
        int failures = 0;
        std::vector<uint8_t> nv12, data;
        while (running_ && isOpen) {
            WaitForSingleObject(hasFrame_, 200);
            int slot;
            {
                std::lock_guard<std::mutex> slots(slots_);
                slot = reading_ = ready_;
                ready_ = -1;
            }
            if (slot < 0) continue;
            Quat orientation = staging_[slot].orientation;
            bool isRead = ReadBack(staging_[slot], nv12);
            {
                std::lock_guard<std::mutex> slots(slots_);
                reading_ = -1;
            }
            if (!isRead) continue;
            bool force = wantsKeyframe_.exchange(false), isKeyframe = false;
            if (encoder.Encode(nv12, force, data, isKeyframe)) {
                failures = 0;
                hasWorked = true;
                sink_(data, isKeyframe, orientation);
            } else {
                if (force) wantsKeyframe_ = true;
                if (++failures > (hasWorked ? 30 : 4)) {
                    Log("vrboxos: reiniciando o codificador");
                    failures = 0;
                    // Se a placa de vídeo nunca entregou um quadro, passa para o processador.
                    if (!hasWorked) allowHardware = false;
                    wantsKeyframe_ = true;
                    isOpen = encoder.Start(eye_ * 2, eye_, fps_, bitrate_, allowHardware);
                }
            }
        }
        encoder.Stop();
    }
    timeEndPeriod(1);
    MFShutdown();
    CoUninitialize();
}
