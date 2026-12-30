#include "server.h"

#include <bcrypt.h>
#include <windns.h>

#include <algorithm>
#include <cstdarg>
#include <cstdio>
#include <cstring>

void (*g_logSink)(const char*) = nullptr;

void Log(const char* format, ...) {
    char text[512];
    va_list args;
    va_start(args, format);
    vsnprintf(text, sizeof(text), format, args);
    va_end(args);
    if (g_logSink) g_logSink(text);
}

bool Hmac(const std::string& key, const uint8_t* data, size_t size, uint8_t out[32]) {
    BCRYPT_ALG_HANDLE algorithm = nullptr;
    if (BCryptOpenAlgorithmProvider(&algorithm, BCRYPT_SHA256_ALGORITHM, nullptr, BCRYPT_ALG_HANDLE_HMAC_FLAG) < 0) return false;
    BCRYPT_HASH_HANDLE hash = nullptr;
    bool ok = BCryptCreateHash(algorithm, &hash, nullptr, 0, (PUCHAR)key.data(), (ULONG)key.size(), 0) >= 0 &&
              BCryptHashData(hash, (PUCHAR)data, (ULONG)size, 0) >= 0 && BCryptFinishHash(hash, out, 32, 0) >= 0;
    if (hash) BCryptDestroyHash(hash);
    BCryptCloseAlgorithmProvider(algorithm, 0);
    return ok;
}

std::string LoadPairingCode() {
    wchar_t base[MAX_PATH] = {};
    if (!GetEnvironmentVariableW(L"LOCALAPPDATA", base, MAX_PATH)) return "";
    std::wstring folder = std::wstring(base) + L"\\VRBoxOS";
    std::wstring path = folder + L"\\codigo.txt";
    char text[32] = {};
    if (FILE* file = _wfopen(path.c_str(), L"rb")) {
        fread(text, 1, sizeof(text) - 1, file);
        fclose(file);
    }
    std::string code;
    for (char c : std::string(text)) {
        if (c >= '0' && c <= '9') code += c;
    }
    if (code.size() == 8) return code;

    uint32_t value = 0;
    do {
        if (BCryptGenRandom(nullptr, (PUCHAR)&value, sizeof(value), BCRYPT_USE_SYSTEM_PREFERRED_RNG) < 0) return "";
    } while (value >= 4200000000u);
    char digits[16];
    snprintf(digits, sizeof(digits), "%08u", value % 100000000u);
    CreateDirectoryW(folder.c_str(), nullptr);
    if (FILE* file = _wfopen(path.c_str(), L"wb")) {
        fwrite(digits, 1, 8, file);
        fclose(file);
    }
    return digits;
}

bool IsLocalAddress(const sockaddr_in& address) {
    uint32_t ip = ntohl(address.sin_addr.s_addr);
    return (ip >> 24) == 127 || (ip >> 24) == 10 || (ip >> 20) == 0xAC1 || (ip >> 16) == 0xC0A8 || (ip >> 16) == 0xA9FE;
}

static bool SendAll(SOCKET socket, const void* data, size_t size) {
    auto bytes = (const char*)data;
    while (size > 0) {
        int sent = send(socket, bytes, (int)std::min<size_t>(size, 1 << 20), 0);
        if (sent <= 0) return false;
        bytes += sent;
        size -= sent;
    }
    return true;
}

static bool ReceiveAll(SOCKET socket, void* data, size_t size) {
    auto bytes = (char*)data;
    while (size > 0) {
        int got = recv(socket, bytes, (int)size, 0);
        if (got <= 0) return false;
        bytes += got;
        size -= got;
    }
    return true;
}

static bool SendMessageTo(SOCKET socket, uint8_t type, const void* data, uint32_t size) {
    uint8_t header[5];
    memcpy(header, &size, 4);
    header[4] = type;
    return SendAll(socket, header, 5) && (size == 0 || SendAll(socket, data, size));
}

static bool ReceiveMessage(SOCKET socket, uint8_t& type, std::vector<uint8_t>& body) {
    uint8_t header[5];
    if (!ReceiveAll(socket, header, 5)) return false;
    uint32_t size;
    memcpy(&size, header, 4);
    if (size > proto::kMaxIncoming) return false;
    type = header[4];
    body.resize(size);
    return size == 0 || ReceiveAll(socket, body.data(), size);
}

bool LinkServer::Start(uint16_t port, const std::string& code, ServerCallbacks callbacks) {
    // Sem código, qualquer aparelho da rede poderia controlar o PC.
    if (code.empty()) return false;
    WSADATA data;
    if (WSAStartup(MAKEWORD(2, 2), &data) != 0) return false;
    code_ = code;
    callbacks_ = std::move(callbacks);

    SOCKET listener = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    BOOL exclusive = TRUE;
    setsockopt(listener, SOL_SOCKET, SO_EXCLUSIVEADDRUSE, (char*)&exclusive, sizeof(exclusive));
    sockaddr_in address = {};
    address.sin_family = AF_INET;
    address.sin_port = htons(port);
    address.sin_addr.s_addr = INADDR_ANY;
    if (bind(listener, (sockaddr*)&address, sizeof(address)) != 0 || listen(listener, 2) != 0) {
        Log("vrboxos: porta %u indisponivel (%d)", port, WSAGetLastError());
        closesocket(listener);
        return false;
    }
    listener_ = listener;
    running_ = true;
    thread_ = std::thread([this] { Run(); });
    Announce(port);
    Log("vrboxos: esperando o iPhone na porta %u", port);
    return true;
}

void LinkServer::Stop() {
    if (!running_.exchange(false)) return;
    if (instance_) {
        DNS_SERVICE_REGISTER_REQUEST request = {};
        request.Version = DNS_QUERY_REQUEST_VERSION1;
        request.pServiceInstance = (PDNS_SERVICE_INSTANCE)instance_;
        request.pRegisterCompletionCallback = [](DWORD, PVOID, PDNS_SERVICE_INSTANCE copy) {
            if (copy) DnsServiceFreeInstance(copy);
        };
        DnsServiceDeRegister(&request, nullptr);
        // A retirada é assíncrona e ainda usa a instância, que fica para o fim do processo.
        instance_ = nullptr;
    }
    closesocket(listener_.exchange(INVALID_SOCKET));
    SOCKET client = pending_.load();
    if (client != INVALID_SOCKET) shutdown(client, SD_BOTH);
    if (thread_.joinable()) thread_.join();
    WSACleanup();
}

// Bonjour: o app acha o PC sem digitar o endereço.
void LinkServer::Announce(uint16_t port) {
    wchar_t name[MAX_COMPUTERNAME_LENGTH + 1] = {};
    DWORD size = MAX_COMPUTERNAME_LENGTH + 1;
    if (!GetComputerNameW(name, &size)) return;
    std::wstring service = std::wstring(name) + L"._vrboxos._tcp.local";
    std::wstring host = std::wstring(name) + L".local";
    auto instance = DnsServiceConstructInstance(service.c_str(), host.c_str(), nullptr, nullptr, port, 0, 0, 0, nullptr, nullptr);
    if (!instance) return;
    DNS_SERVICE_REGISTER_REQUEST request = {};
    request.Version = DNS_QUERY_REQUEST_VERSION1;
    request.pServiceInstance = instance;
    request.pRegisterCompletionCallback = [](DWORD, PVOID, PDNS_SERVICE_INSTANCE copy) {
        if (copy) DnsServiceFreeInstance(copy);
    };
    if (DnsServiceRegister(&request, nullptr) == DNS_REQUEST_PENDING) {
        instance_ = instance;
    } else {
        DnsServiceFreeInstance(instance);
        Log("vrboxos: Bonjour indisponivel, use o endereco IP");
    }
}

void LinkServer::Run() {
    while (running_) {
        sockaddr_in address = {};
        int size = sizeof(address);
        SOCKET socket = accept(listener_, (sockaddr*)&address, &size);
        if (socket == INVALID_SOCKET) {
            if (running_) Sleep(100);
            continue;
        }
        pending_ = socket;
        if (running_ && IsLocalAddress(address)) Serve(socket);
        bool wasConnected = client_.exchange(INVALID_SOCKET) != INVALID_SOCKET;
        pending_ = INVALID_SOCKET;
        if (wasConnected) callbacks_.onDisconnect();
        closesocket(socket);
    }
}

void LinkServer::Serve(SOCKET socket) {
    int noDelay = 1, buffer = 192 * 1024;
    DWORD timeout = 5000;
    setsockopt(socket, IPPROTO_TCP, TCP_NODELAY, (char*)&noDelay, sizeof(noDelay));
    setsockopt(socket, SOL_SOCKET, SO_SNDBUF, (char*)&buffer, sizeof(buffer));
    // O app envia poses o tempo todo: cinco segundos de silêncio são uma queda.
    setsockopt(socket, SOL_SOCKET, SO_RCVTIMEO, (char*)&timeout, sizeof(timeout));
    setsockopt(socket, SOL_SOCKET, SO_SNDTIMEO, (char*)&timeout, sizeof(timeout));

    uint8_t nonce[16], expected[32], type;
    std::vector<uint8_t> body;
    if (BCryptGenRandom(nullptr, nonce, sizeof(nonce), BCRYPT_USE_SYSTEM_PREFERRED_RNG) < 0) return;
    if (!Hmac(code_, nonce, sizeof(nonce), expected)) return;
    if (!SendMessageTo(socket, proto::kChallenge, nonce, sizeof(nonce))) return;
    if (!ReceiveMessage(socket, type, body) || type != proto::kHello || body.size() != sizeof(proto::Hello)) return;
    proto::Hello hello;
    memcpy(&hello, body.data(), sizeof(hello));
    uint8_t difference = 0;
    for (int i = 0; i < 32; i++) difference |= hello.proof[i] ^ expected[i];
    if (difference != 0) {
        Log("vrboxos: codigo errado");
        SendMessageTo(socket, proto::kRejected, nullptr, 0);
        // Uma tentativa por segundo torna inviável adivinhar os oito dígitos.
        Sleep(1000);
        return;
    }
    proto::Accepted accepted = callbacks_.onHello(hello);
    if (!SendMessageTo(socket, proto::kAccepted, &accepted, sizeof(accepted))) return;
    client_ = socket;
    callbacks_.onKeyframe();
    Log("vrboxos: iPhone conectado");

    while (running_ && ReceiveMessage(socket, type, body)) {
        if (type == proto::kPose && body.size() == sizeof(proto::Pose)) {
            proto::Pose pose;
            memcpy(&pose, body.data(), sizeof(pose));
            callbacks_.onPose(pose);
        } else if (type == proto::kKeyframe) {
            callbacks_.onKeyframe();
        } else if (type == proto::kLaunch && body.size() == 8) {
            uint64_t place;
            memcpy(&place, body.data(), 8);
            callbacks_.onLaunch(place);
        }
    }
    Log("vrboxos: iPhone desconectado");
}

bool LinkServer::SendVideo(const proto::VideoHeader& header, const std::vector<uint8_t>& data) {
    SOCKET socket = client_.load();
    if (socket == INVALID_SOCKET) return false;
    uint32_t size = (uint32_t)(sizeof(header) + data.size());
    uint8_t prefix[5 + sizeof(header)];
    memcpy(prefix, &size, 4);
    prefix[4] = proto::kVideo;
    memcpy(prefix + 5, &header, sizeof(header));
    if (SendAll(socket, prefix, sizeof(prefix)) && SendAll(socket, data.data(), data.size())) return true;
    // Uma mensagem pela metade estraga a sequência: derruba a conexão, e o app reconecta.
    shutdown(socket, SD_BOTH);
    return false;
}
