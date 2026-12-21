#include "CalcMega.h"
#include "megaapi.h"
#include <memory>
#include <string>
#include <set>
using namespace mega;

// These one-shot listeners live until the SDK's final callback, including errors.
// Result strings are copied by Swift before the callback returns.
struct Request final : MegaRequestListener {
    C84MegaCallback callback; void *context; bool session;
    Request(C84MegaCallback cb, void *ctx, bool dump = false) : callback(cb), context(ctx), session(dump) {}
    void onRequestFinish(MegaApi *api, MegaRequest *, MegaError *error) override {
        std::unique_ptr<char[]> value(session && error->getErrorCode() == MegaError::API_OK ? api->dumpSession() : nullptr);
        callback(context, error->getErrorCode(), value ? value.get() : ""); delete this;
    }
};
struct Transfer final : MegaTransferListener {
    C84MegaCallback callback; void *context; int temporaryCode = 0;
    Transfer(C84MegaCallback cb, void *ctx) : callback(cb), context(ctx) {}
    void onTransferFinish(MegaApi *, MegaTransfer *transfer, MegaError *error) override {
        const int code = temporaryCode ? temporaryCode : error->getErrorCode();
        std::string result;
        // A connection test may remove only the node returned by this upload.
        if (!code && transfer && transfer->getType() == MegaTransfer::TYPE_UPLOAD)
            result = std::to_string(transfer->getNodeHandle());
        callback(context, code, result.c_str()); delete this;
    }
    void onTransferTemporaryError(MegaApi *api, MegaTransfer *transfer, MegaError *error) override {
        if (error->getErrorCode() == MegaError::API_EOVERQUOTA || error->getErrorCode() == MegaError::API_EGOINGOVERQUOTA ||
            error->getErrorCode() == MegaError::API_EPAYWALL) {
            temporaryCode = error->getErrorCode(); api->cancelTransfer(transfer);
        }
    }
};
static MegaApi *api(void *client) { return static_cast<MegaApi *>(client); }
// The bridge returns newline-separated paths. A user-created name containing
// a newline or slash must never change the page boundary or inject another path.
static bool uuidName(const std::string& value) {
    if (value.size() != 36) return false;
    for (size_t i = 0; i < value.size(); ++i) {
        const char c = value[i];
        if (i == 8 || i == 13 || i == 18 || i == 23) {
            if (c != '-') return false;
        } else if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'))) {
            return false;
        }
    }
    return true;
}
extern "C" {
void *c84mega_create(const char *key, const char *cacheDirectory) {
    if (!key || !*key || !cacheDirectory || *cacheDirectory != '/') return nullptr;
    try {
        MegaApi::setLogLevel(-1);
        auto client = std::make_unique<MegaApi>(key, cacheDirectory, "Calc84/0.17.0");
        // SDK 10.20 always uses HTTPS. Its old useHttpsOnly setter is a no-op.
        client->setPublicKeyPinning(true); client->retrySSLerrors(false);
        return client.release();
    } catch (...) {
        return nullptr;
    }
}
void c84mega_destroy(void *client) { delete api(client); }
void c84mega_login(void *client, const char *email, const char *password, const char *code, C84MegaCallback cb, void *ctx) {
    auto listener = new Request(cb, ctx, true);
    if (code && *code) api(client)->multiFactorAuthLogin(email, password, code, listener);
    else api(client)->login(email, password, listener);
}
void c84mega_resume(void *client, const char *session, C84MegaCallback cb, void *ctx) { api(client)->fastLogin(session, new Request(cb, ctx)); }
void c84mega_fetch(void *client, C84MegaCallback cb, void *ctx) { api(client)->fetchNodes(new Request(cb, ctx)); }
void c84mega_mkdir(void *client, const char *parent, const char *name, C84MegaCallback cb, void *ctx) {
    std::unique_ptr<MegaNode> node(api(client)->getNodeByPath(parent));
    if (!node) { cb(ctx, MegaError::API_ENOENT, ""); return; }
    std::unique_ptr<MegaNode> existing(api(client)->getChildNode(node.get(), name));
    if (existing) { cb(ctx, existing->isFolder() ? 0 : MegaError::API_EEXIST, ""); return; }
    api(client)->createFolder(name, node.get(), new Request(cb, ctx));
}
int64_t c84mega_size(void *client, const char *path) {
    std::unique_ptr<MegaNode> node(api(client)->getNodeByPath(path));
    return node && node->isFile() ? node->getSize() : -1;
}
void c84mega_list(void *client, const char *after, int32_t limit, C84MegaCallback cb, void *ctx) {
    std::unique_ptr<MegaNode> root(api(client)->getNodeByPath("/c84/v1"));
    if (!root) { cb(ctx, 0, ""); return; }
    if (!root->isFolder()) { cb(ctx, MegaError::API_EEXIST, ""); return; }
    if (limit < 1 || limit > 40) { cb(ctx, MegaError::API_EARGS, ""); return; }
    std::set<std::string> page;
    std::unique_ptr<MegaNodeList> libraries(api(client)->getChildren(root.get()));
    if (!libraries) { cb(ctx, MegaError::API_EAGAIN, ""); return; }
    for (int i = 0; i < libraries->size(); ++i) {
        auto library = libraries->get(i);
        if (!library || !library->isFolder() || !library->getName() || !uuidName(library->getName())) continue;
        std::unique_ptr<MegaNode> folder(api(client)->getChildNode(library, "snapshots"));
        if (!folder || !folder->isFolder()) continue;
        std::unique_ptr<MegaNodeList> files(api(client)->getChildren(folder.get()));
        if (!files) { cb(ctx, MegaError::API_EAGAIN, ""); return; }
        for (int j = 0; j < files->size(); ++j) {
            auto file = files->get(j);
            if (!file || !file->isFile() || !file->getName()) continue;
            std::string name(file->getName());
            if (name.size() != 45 || name.substr(36) != ".c84cloud" || !uuidName(name.substr(0, 36))) continue;
            std::string path = "c84/v1/" + std::string(library->getName()) + "/snapshots/" + name;
            if (path.size() >= 512 || path <= std::string(after ? after : "")) continue;
            page.insert(path);
            if (page.size() > static_cast<size_t>(limit)) page.erase(std::prev(page.end()));
        }
    }
    std::string result;
    for (const auto &path : page) result += path + "\n";
    cb(ctx, 0, result.c_str());
}
void c84mega_upload(void *client, const char *local, const char *parent, const char *name, C84MegaCallback cb, void *ctx) {
    std::unique_ptr<MegaNode> node(api(client)->getNodeByPath(parent));
    if (!node) { cb(ctx, MegaError::API_ENOENT, ""); return; }
    if (!node->isFolder()) { cb(ctx, MegaError::API_EEXIST, ""); return; }
    if (std::string(parent) == "/c84/v1/transfer-probes/") {
        std::unique_ptr<MegaNode> existing(api(client)->getChildNode(node.get(), name));
        if (existing) { cb(ctx, MegaError::API_EEXIST, ""); return; }
    }
    MegaUploadOptions options;
    options.fileName = name;
    options.isSourceTemporary = false;
    api(client)->startUpload(local, node.get(), nullptr, &options, new Transfer(cb, ctx));
}
void c84mega_download(void *client, const char *path, const char *local, int64_t expectedSize, C84MegaCallback cb, void *ctx) {
    std::unique_ptr<MegaNode> node(api(client)->getNodeByPath(path));
    if (!node) { cb(ctx, MegaError::API_ENOENT, ""); return; }
    // Path lookup occurs again after the Swift preflight. Never let a folder
    // or a larger replacement turn a bounded file read into a recursive one.
    if (!node->isFile() || expectedSize < 0 || node->getSize() != expectedSize) {
        cb(ctx, MegaError::API_ERANGE, ""); return;
    }
    api(client)->startDownload(node.get(), local, nullptr, nullptr, false, nullptr,
                               MegaTransfer::COLLISION_CHECK_ALWAYSERROR, MegaTransfer::COLLISION_RESOLUTION_NEW_WITH_N,
                               false, new Transfer(cb, ctx));
}
void c84mega_remove_probe(void *client, const char *filename, uint64_t handle, C84MegaCallback cb, void *ctx) {
    const std::string name(filename ? filename : "");
    if (name.size() != 40 || name.substr(36) != ".bin" || !uuidName(name.substr(0, 36)) ||
        name.find_first_of("ABCDEF") != std::string::npos) {
        cb(ctx, MegaError::API_EARGS, ""); return;
    }
    const std::string path = "/c84/v1/transfer-probes/" + name;
    std::unique_ptr<MegaNode> node(api(client)->getNodeByPath(path.c_str()));
    if (!node) { cb(ctx, 0, ""); return; }
    if (!node->isFile() || node->getHandle() != handle || api(client)->hasVersions(node.get())) {
        cb(ctx, MegaError::API_EACCESS, ""); return;
    }
    api(client)->remove(node.get(), new Request(cb, ctx));
}
void c84mega_cancel(void *client) {
    api(client)->cancelTransfers(MegaTransfer::TYPE_UPLOAD);
    api(client)->cancelTransfers(MegaTransfer::TYPE_DOWNLOAD);
}
}
