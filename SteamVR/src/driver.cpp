// Driver do SteamVR que faz o iPhone com o VR BOX OS aparecer como headset e dois controles.
#include "server.h"
#include "video.h"

#include <shellapi.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <memory>

#include <openvr_driver.h>

using namespace vr;

static const char* kSection = "driver_vrboxos";

static float Setting(const char* key, float fallback) {
    EVRSettingsError error = VRSettingsError_None;
    float value = VRSettings()->GetFloat(kSection, key, &error);
    return error == VRSettingsError_None && std::isfinite(value) ? value : fallback;
}

static int SettingInt(const char* key, int fallback) {
    EVRSettingsError error = VRSettingsError_None;
    int value = VRSettings()->GetInt32(kSection, key, &error);
    return error == VRSettingsError_None ? value : fallback;
}

static Quat QuatOf(const HmdMatrix34_t& m) {
    auto& a = m.m;
    Quat q;
    q.w = std::sqrt(std::max(0.f, 1 + a[0][0] + a[1][1] + a[2][2])) / 2;
    q.x = std::copysign(std::sqrt(std::max(0.f, 1 + a[0][0] - a[1][1] - a[2][2])) / 2, a[2][1] - a[1][2]);
    q.y = std::copysign(std::sqrt(std::max(0.f, 1 - a[0][0] + a[1][1] - a[2][2])) / 2, a[0][2] - a[2][0]);
    q.z = std::copysign(std::sqrt(std::max(0.f, 1 - a[0][0] - a[1][1] + a[2][2])) / 2, a[1][0] - a[0][1]);
    return q;
}

// Rejeita números inválidos vindos da rede antes que cheguem ao SteamVR.
static bool IsValid(const float* values, int count) {
    for (int i = 0; i < count; i++) {
        if (!std::isfinite(values[i]) || std::fabs(values[i]) > 100) return false;
    }
    return true;
}

static DriverPose_t MakePose(const float orientation[4], const float position[3], float eyeHeight) {
    DriverPose_t pose = {};
    pose.qWorldFromDriverRotation.w = 1;
    pose.qDriverFromHeadRotation.w = 1;
    // O app mede a partir dos olhos; o SteamVR, a partir do chão.
    pose.vecWorldFromDriverTranslation[1] = eyeHeight;
    float length = std::sqrt(orientation[0] * orientation[0] + orientation[1] * orientation[1] +
                             orientation[2] * orientation[2] + orientation[3] * orientation[3]);
    if (length < 0.001f) {
        pose.qRotation.w = 1;
    } else {
        pose.qRotation = {orientation[3] / length, orientation[0] / length, orientation[1] / length, orientation[2] / length};
    }
    for (int i = 0; i < 3; i++) pose.vecPosition[i] = position[i];
    pose.poseIsValid = true;
    pose.deviceIsConnected = true;
    pose.result = TrackingResult_Running_OK;
    return pose;
}

// MARK: Imagem

class DirectMode : public IVRDriverDirectModeComponent {
public:
    explicit DirectMode(VideoPipeline& video) : video_(video) { vsync_ = CreateEventW(nullptr, FALSE, FALSE, nullptr); }
    ~DirectMode() { CloseHandle(vsync_); }
    void Vsync() { SetEvent(vsync_); }

    void CreateSwapTextureSet(uint32_t pid, const SwapTextureSetDesc_t* desc, SwapTextureSet_t* out) override {
        HANDLE handles[3] = {};
        if (!video_.CreateShared(desc->nWidth, desc->nHeight, desc->nFormat, desc->nSampleCount, handles)) return;
        for (int i = 0; i < 3; i++) out->rSharedTextureHandles[i] = (SharedTextureHandle_t)handles[i];
        out->unTextureFlags = 0;
        std::lock_guard<std::mutex> lock(mutex_);
        owners_[handles[0]] = pid;
    }

    void DestroySwapTextureSet(SharedTextureHandle_t handle) override { video_.DestroyShared((HANDLE)handle); }

    void DestroyAllSwapTextureSets(uint32_t pid) override {
        std::lock_guard<std::mutex> lock(mutex_);
        for (auto item = owners_.begin(); item != owners_.end();) {
            if (item->second == pid) {
                video_.DestroyShared(item->first);
                item = owners_.erase(item);
            } else {
                ++item;
            }
        }
    }

    void GetNextSwapTextureSetIndex(SharedTextureHandle_t[2], uint32_t (*indices)[2]) override {
        (*indices)[0] = ((*indices)[0] + 1) % 3;
        (*indices)[1] = ((*indices)[1] + 1) % 3;
    }

    void SubmitLayer(const SubmitLayerPerEye_t (&eyes)[2]) override {
        if (layers_.size() >= 16) return;
        Layer layer;
        for (int i = 0; i < 2; i++) {
            layer.eyes[i] = {(HANDLE)eyes[i].hTexture, eyes[i].bounds.uMin, eyes[i].bounds.vMin, eyes[i].bounds.uMax, eyes[i].bounds.vMax};
        }
        layer.orientation = QuatOf(eyes[0].mHmdPose);
        layers_.push_back(layer);
    }

    void Present(SharedTextureHandle_t sync) override {
        if (isActive_ && isActive_()) video_.Present(layers_, (HANDLE)sync);
        layers_.clear();
    }

    void PostPresent(const Throttling_t*) override { WaitForSingleObject(vsync_, 40); }

    std::function<bool()> isActive_;

private:
    VideoPipeline& video_;
    HANDLE vsync_;
    std::mutex mutex_;
    std::map<HANDLE, uint32_t> owners_;
    std::vector<Layer> layers_;
};

// MARK: Headset

class Headset : public ITrackedDeviceServerDriver, public IVRDisplayComponent {
public:
    Headset(VideoPipeline& video, int eyeSize)
        : direct_(video), video_(video), eye_(eyeSize) {
        fps_ = std::clamp(Setting("displayFrequency", 60), 30.f, 120.f);
        ipd_ = std::clamp(Setting("ipd", 0.064f), 0.05f, 0.08f);
        height_ = std::clamp(Setting("eyeHeight", 1.6f), 0.5f, 2.2f);
        // Valem até o SteamVR reiniciar: os jogos leem a projeção uma vez.
        tangentX = std::clamp(Setting("tangentX", 0.85f), 0.4f, 1.5f);
        tangentY = std::clamp(Setting("tangentY", 0.80f), 0.4f, 1.5f);
        const float still[4] = {0, 0, 0, 1}, origin[3] = {};
        pose_ = MakePose(still, origin, height_);
    }

    ~Headset() { StopVsync(); }

    float tangentX, tangentY;
    float EyeHeight() const { return height_; }
    float Fps() const { return fps_; }
    DirectMode& Direct() { return direct_; }

    EVRInitError Activate(uint32_t id) override {
        id_ = id;
        auto properties = VRProperties();
        PropertyContainerHandle_t box = properties->TrackedDeviceToPropertyContainer(id);
        properties->SetStringProperty(box, Prop_TrackingSystemName_String, "vrboxos");
        properties->SetStringProperty(box, Prop_ManufacturerName_String, "VR BOX OS");
        properties->SetStringProperty(box, Prop_ModelNumber_String, "VR BOX OS iPhone");
        properties->SetStringProperty(box, Prop_RenderModelName_String, "generic_hmd");
        properties->SetFloatProperty(box, Prop_UserIpdMeters_Float, ipd_);
        properties->SetFloatProperty(box, Prop_UserHeadToEyeDepthMeters_Float, 0);
        properties->SetFloatProperty(box, Prop_DisplayFrequency_Float, fps_);
        properties->SetFloatProperty(box, Prop_SecondsFromVsyncToPhotons_Float, 0.04f);
        // Um número próprio evita usar a sala calibrada de outro headset.
        properties->SetUint64Property(box, Prop_CurrentUniverseId_Uint64, 0x5642584F53ull);
        properties->SetUint64Property(box, Prop_GraphicsAdapterLuid_Uint64, video_.AdapterLuid());
        properties->SetBoolProperty(box, Prop_IsOnDesktop_Bool, false);
        properties->SetBoolProperty(box, Prop_DriverDirectModeSendsVsyncEvents_Bool, true);
        properties->SetBoolProperty(box, Prop_ContainsProximitySensor_Bool, false);

        HmdMatrix34_t left = {{{1, 0, 0, -ipd_ / 2}, {0, 1, 0, 0}, {0, 0, 1, 0}}};
        HmdMatrix34_t right = left;
        right.m[0][3] = ipd_ / 2;
        VRServerDriverHost()->SetDisplayEyeToHead(id, left, right);

        running_ = true;
        vsync_ = std::thread([this] {
            using Clock = std::chrono::steady_clock;
            auto step = std::chrono::duration_cast<Clock::duration>(std::chrono::duration<double>(1.0 / fps_));
            auto next = Clock::now();
            while (running_) {
                next += step;
                std::this_thread::sleep_until(next);
                if (Clock::now() - next > step * 4) next = Clock::now();
                VRServerDriverHost()->VsyncEvent(0);
                direct_.Vsync();
            }
        });
        return VRInitError_None;
    }

    void Deactivate() override {
        StopVsync();
        id_ = k_unTrackedDeviceIndexInvalid;
    }

    void EnterStandby() override {}
    void DebugRequest(const char*, char* response, uint32_t size) override { if (size) response[0] = 0; }

    void* GetComponent(const char* name) override {
        if (!_stricmp(name, IVRDisplayComponent_Version)) return static_cast<IVRDisplayComponent*>(this);
        if (!_stricmp(name, IVRDriverDirectModeComponent_Version)) return static_cast<IVRDriverDirectModeComponent*>(&direct_);
        return nullptr;
    }

    DriverPose_t GetPose() override {
        std::lock_guard<std::mutex> lock(mutex_);
        return pose_;
    }

    void Update(const proto::Pose& input) {
        DriverPose_t pose = MakePose(input.orientation, input.position, height_);
        {
            std::lock_guard<std::mutex> lock(mutex_);
            pose_ = pose;
        }
        Refresh();
    }

    // O SteamVR espera poses constantes, mesmo sem o iPhone.
    void Refresh() {
        uint32_t id = id_;
        if (id != k_unTrackedDeviceIndexInvalid) VRServerDriverHost()->TrackedDevicePoseUpdated(id, GetPose(), sizeof(DriverPose_t));
    }

    void GetWindowBounds(int32_t* x, int32_t* y, uint32_t* width, uint32_t* height) override {
        *x = *y = 0;
        *width = eye_ * 2;
        *height = eye_;
    }
    bool IsDisplayOnDesktop() override { return false; }
    bool IsDisplayRealDisplay() override { return false; }
    void GetRecommendedRenderTargetSize(uint32_t* width, uint32_t* height) override { *width = *height = eye_; }
    void GetEyeOutputViewport(EVREye eye, uint32_t* x, uint32_t* y, uint32_t* width, uint32_t* height) override {
        *x = eye == Eye_Left ? 0 : eye_;
        *y = 0;
        *width = *height = eye_;
    }
    void GetProjectionRaw(EVREye, float* left, float* right, float* top, float* bottom) override {
        *left = -tangentX;
        *right = tangentX;
        *top = -tangentY;
        *bottom = tangentY;
    }
    // A correção das lentes é feita no iPhone.
    DistortionCoordinates_t ComputeDistortion(EVREye, float u, float v) override { return {{u, v}, {u, v}, {u, v}}; }
    bool ComputeInverseDistortion(HmdVector2_t* result, EVREye, uint32_t, float u, float v) override {
        result->v[0] = u;
        result->v[1] = v;
        return true;
    }

private:
    void StopVsync() {
        running_ = false;
        if (vsync_.joinable()) vsync_.join();
    }

    DirectMode direct_;
    VideoPipeline& video_;
    uint32_t eye_;
    float fps_, ipd_, height_;
    std::atomic<uint32_t> id_{k_unTrackedDeviceIndexInvalid};
    std::mutex mutex_;
    DriverPose_t pose_;
    std::atomic<bool> running_{false};
    std::thread vsync_;
};

// MARK: Controles

// Usa o perfil Touch que já vem no SteamVR, conhecido por todos os jogos.
class Controller : public ITrackedDeviceServerDriver {
public:
    Controller(bool isRight, float eyeHeight) : isRight_(isRight), height_(eyeHeight) {
        const float still[4] = {0, 0, 0, 1}, origin[3] = {};
        pose_ = MakePose(still, origin, height_);
        pose_.poseIsValid = false;
        pose_.deviceIsConnected = false;
        pose_.result = TrackingResult_Uninitialized;
    }

    EVRInitError Activate(uint32_t id) override {
        auto properties = VRProperties();
        PropertyContainerHandle_t box = properties->TrackedDeviceToPropertyContainer(id);
        const char* side = isRight_ ? "Right" : "Left";
        std::string model = std::string("Oculus Quest2 (") + side + " Controller)";
        std::string registered = std::string("oculus/VRBOXOS_Controller_") + side;
        std::string render = std::string("oculus_quest2_controller_") + (isRight_ ? "right" : "left");
        properties->SetStringProperty(box, Prop_TrackingSystemName_String, "oculus");
        properties->SetStringProperty(box, Prop_ManufacturerName_String, "Oculus");
        properties->SetStringProperty(box, Prop_ModelNumber_String, model.c_str());
        properties->SetStringProperty(box, Prop_RenderModelName_String, render.c_str());
        properties->SetStringProperty(box, Prop_RegisteredDeviceType_String, registered.c_str());
        properties->SetStringProperty(box, Prop_InputProfilePath_String, "{oculus}/input/touch_profile.json");
        properties->SetStringProperty(box, Prop_ControllerType_String, "oculus_touch");
        properties->SetInt32Property(box, Prop_ControllerRoleHint_Int32,
                                     isRight_ ? TrackedControllerRole_RightHand : TrackedControllerRole_LeftHand);

        auto input = VRDriverInput();
        auto scalar = [&](const char* path, VRInputComponentHandle_t& handle, bool isStick) {
            input->CreateScalarComponent(box, path, &handle, VRScalarType_Absolute,
                                         isStick ? VRScalarUnits_NormalizedTwoSided : VRScalarUnits_NormalizedOneSided);
        };
        scalar("/input/joystick/x", stickX_, true);
        scalar("/input/joystick/y", stickY_, true);
        scalar("/input/trigger/value", trigger_, false);
        scalar("/input/grip/value", grip_, false);
        input->CreateBooleanComponent(box, "/input/joystick/touch", &stickTouch_);
        input->CreateBooleanComponent(box, "/input/trigger/touch", &triggerTouch_);
        input->CreateBooleanComponent(box, "/input/grip/touch", &gripTouch_);
        input->CreateBooleanComponent(box, isRight_ ? "/input/a/click" : "/input/x/click", &primary_);
        input->CreateBooleanComponent(box, isRight_ ? "/input/b/click" : "/input/y/click", &secondary_);
        input->CreateBooleanComponent(box, "/input/system/click", &system_);
        input->CreateHapticComponent(box, "/output/haptic", &haptic_);
        id_ = id;
        return VRInitError_None;
    }

    void Deactivate() override { id_ = k_unTrackedDeviceIndexInvalid; }
    void EnterStandby() override {}
    void* GetComponent(const char*) override { return nullptr; }
    void DebugRequest(const char*, char* response, uint32_t size) override { if (size) response[0] = 0; }
    DriverPose_t GetPose() override {
        std::lock_guard<std::mutex> lock(mutex_);
        return pose_;
    }

    void Update(const proto::HandState& hand) {
        uint32_t id = id_;
        if (id == k_unTrackedDeviceIndexInvalid) return;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            if (hand.isTracked) {
                pose_ = MakePose(hand.orientation, hand.position, height_);
            } else if (pose_.deviceIsConnected) {
                // Fora da câmera a mão fica onde estava.
                pose_.result = TrackingResult_Running_OutOfRange;
            }
        }
        VRServerDriverHost()->TrackedDevicePoseUpdated(id, GetPose(), sizeof(DriverPose_t));

        auto input = VRDriverInput();
        float x = std::clamp(hand.stick[0], -1.f, 1.f), y = std::clamp(hand.stick[1], -1.f, 1.f);
        input->UpdateScalarComponent(stickX_, x, 0);
        input->UpdateScalarComponent(stickY_, y, 0);
        input->UpdateBooleanComponent(stickTouch_, std::fabs(x) + std::fabs(y) > 0.05f, 0);
        input->UpdateScalarComponent(trigger_, std::clamp(hand.trigger, 0.f, 1.f), 0);
        input->UpdateBooleanComponent(triggerTouch_, hand.trigger > 0.05f, 0);
        input->UpdateScalarComponent(grip_, std::clamp(hand.grip, 0.f, 1.f), 0);
        input->UpdateBooleanComponent(gripTouch_, hand.grip > 0.05f, 0);
        input->UpdateBooleanComponent(primary_, hand.buttons & 1, 0);
        input->UpdateBooleanComponent(secondary_, hand.buttons & 2, 0);
        input->UpdateBooleanComponent(system_, hand.buttons & 4, 0);
    }

    // Sem o iPhone, solta todos os botões e some da cena.
    void Disconnect() {
        proto::HandState released = {};
        Update(released);
        uint32_t id = id_;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            pose_.deviceIsConnected = false;
            pose_.poseIsValid = false;
        }
        if (id != k_unTrackedDeviceIndexInvalid) VRServerDriverHost()->TrackedDevicePoseUpdated(id, GetPose(), sizeof(DriverPose_t));
    }

private:
    bool isRight_;
    float height_;
    std::atomic<uint32_t> id_{k_unTrackedDeviceIndexInvalid};
    std::mutex mutex_;
    DriverPose_t pose_;
    VRInputComponentHandle_t stickX_ = 0, stickY_ = 0, stickTouch_ = 0, trigger_ = 0, triggerTouch_ = 0, grip_ = 0, gripTouch_ = 0;
    VRInputComponentHandle_t primary_ = 0, secondary_ = 0, system_ = 0, haptic_ = 0;
};

// MARK: Driver

class Provider : public IServerTrackedDeviceProvider {
public:
    EVRInitError Init(IVRDriverContext* context) override {
        VR_INIT_SERVER_DRIVER_CONTEXT(context);
        g_logSink = [](const char* text) { VRDriverLog()->Log(text); };

        int eye = std::clamp(SettingInt("eyeSize", 960), 512, 2048) / 16 * 16;
        int fps = (int)std::clamp(Setting("displayFrequency", 60), 30.f, 120.f);
        int bitrate = std::clamp(SettingInt("bitrateMbps", 25), 2, 100) * 1000000;
        bool isReady = video_.Start(eye, fps, bitrate, [this](const std::vector<uint8_t>& data, bool isKeyframe, Quat q) {
            proto::VideoHeader header = {(uint8_t)isKeyframe, headset_->tangentX, headset_->tangentY, {q.x, q.y, q.z, q.w}};
            server_.SendVideo(header, data);
        });
        if (!isReady) return VRInitError_Driver_Failed;

        headset_ = std::make_unique<Headset>(video_, eye);
        headset_->Direct().isActive_ = [this] { return server_.IsConnected(); };
        left_ = std::make_unique<Controller>(false, headset_->EyeHeight());
        right_ = std::make_unique<Controller>(true, headset_->EyeHeight());
        auto host = VRServerDriverHost();
        if (!host->TrackedDeviceAdded("VRBOXOS_HMD", TrackedDeviceClass_HMD, headset_.get())) return VRInitError_Driver_Failed;
        host->TrackedDeviceAdded("VRBOXOS_Controller_Left", TrackedDeviceClass_Controller, left_.get());
        host->TrackedDeviceAdded("VRBOXOS_Controller_Right", TrackedDeviceClass_Controller, right_.get());

        ServerCallbacks callbacks;
        callbacks.onHello = [this, eye](const proto::Hello& hello) {
            Remember(hello);
            return proto::Accepted{(uint16_t)(eye * 2), (uint16_t)eye, headset_->Fps(), headset_->tangentX, headset_->tangentY};
        };
        callbacks.onPose = [this](const proto::Pose& pose) {
            if (IsValid(pose.orientation, 7)) headset_->Update(pose);
            Controller* controllers[2] = {left_.get(), right_.get()};
            for (int i = 0; i < 2; i++) {
                if (IsValid(pose.hands[i].orientation, 11)) controllers[i]->Update(pose.hands[i]);
            }
        };
        callbacks.onKeyframe = [this] { video_.RequestKeyframe(); };
        callbacks.onDisconnect = [this] {
            left_->Disconnect();
            right_->Disconnect();
        };
        callbacks.onLaunch = [](uint64_t place) {
            // Só um número entra no endereço: nada mais vindo da rede é executado.
            if (place == 0) return;
            std::wstring link = L"roblox://placeId=" + std::to_wstring(place);
            ShellExecuteW(nullptr, L"open", link.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
        };
        server_.Start((uint16_t)SettingInt("port", proto::kPort), LoadPairingCode(), callbacks);
        return VRInitError_None;
    }

    void Cleanup() override {
        server_.Stop();
        video_.Stop();
        headset_.reset();
        left_.reset();
        right_.reset();
        g_logSink = nullptr;
        VR_CLEANUP_SERVER_DRIVER_CONTEXT();
    }

    const char* const* GetInterfaceVersions() override { return k_InterfaceVersions; }

    void RunFrame() override {
        VREvent_t event;
        while (VRServerDriverHost()->PollNextEvent(&event, sizeof(event))) {}
        if (headset_ && !server_.IsConnected()) headset_->Refresh();
    }

    bool ShouldBlockStandbyMode() override { return true; }
    void EnterStandby() override {}
    void LeaveStandby() override {}

private:
    // Guarda a abertura das lentes do iPhone para a próxima vez que o SteamVR abrir.
    void Remember(const proto::Hello& hello) {
        const float values[3] = {hello.tangentX, hello.tangentY, hello.ipd};
        if (!IsValid(values, 3) || hello.tangentX <= 0 || hello.tangentY <= 0) return;
        // A folga esconde as bordas quando a cabeça gira antes do próximo quadro.
        VRSettings()->SetFloat(kSection, "tangentX", std::clamp(hello.tangentX * 1.12f, 0.4f, 1.5f));
        VRSettings()->SetFloat(kSection, "tangentY", std::clamp(hello.tangentY * 1.12f, 0.4f, 1.5f));
        VRSettings()->SetFloat(kSection, "ipd", std::clamp(hello.ipd, 0.05f, 0.08f));
    }

    VideoPipeline video_;
    LinkServer server_;
    std::unique_ptr<Headset> headset_;
    std::unique_ptr<Controller> left_, right_;
};

static Provider g_provider;

extern "C" __declspec(dllexport) void* HmdDriverFactory(const char* name, int* error) {
    if (!strcmp(IServerTrackedDeviceProvider_Version, name)) return static_cast<IServerTrackedDeviceProvider*>(&g_provider);
    if (error) *error = VRInitError_Init_InterfaceNotFound;
    return nullptr;
}
