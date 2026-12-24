#include "napi/native_api.h"
#include <string>

extern "C" {
const char* fc_abi_version();
const char* fc_init(const char* filesDir);
const char* fc_run_python(const char* code);
const char* fc_model_primitive(const char* kind, const char* paramsJson);
const char* fc_export_model(const char* kind, const char* paramsJson, const char* outDir);
const char* fc_info();
void fc_free(char* s);
}

namespace {

std::string ArgString(napi_env env, napi_value v) {
    size_t len = 0;
    if (napi_get_value_string_utf8(env, v, nullptr, 0, &len) != napi_ok) {
        return std::string();
    }
    std::string s(len, '\0');
    size_t copied = 0;
    napi_get_value_string_utf8(env, v, &s[0], len, &copied);
    s.resize(copied);
    return s;
}

napi_value TakeResult(napi_env env, char* raw) {
    std::string s = raw ? raw : "";
    if (raw) {
        fc_free(raw);
    }
    napi_value out = nullptr;
    napi_create_string_utf8(env, s.c_str(), s.size(), &out);
    return out;
}

napi_value AbiVersion(napi_env env, napi_callback_info info) {
    (void)info;
    return TakeResult(env, strdup(fc_abi_version()));
}

napi_value InitBridge(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string filesDir = argc > 0 ? ArgString(env, args[0]) : std::string();
    return TakeResult(env, const_cast<char*>(fc_init(filesDir.c_str())));
}

napi_value RunPython(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string code = argc > 0 ? ArgString(env, args[0]) : std::string();
    return TakeResult(env, const_cast<char*>(fc_run_python(code.c_str())));
}

napi_value ModelPrimitive(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string kind = argc > 0 ? ArgString(env, args[0]) : std::string();
    std::string params = argc > 1 ? ArgString(env, args[1]) : std::string("{}");
    return TakeResult(env, const_cast<char*>(fc_model_primitive(kind.c_str(), params.c_str())));
}

napi_value ExportModel(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string kind = argc > 0 ? ArgString(env, args[0]) : std::string();
    std::string params = argc > 1 ? ArgString(env, args[1]) : std::string("{}");
    std::string outDir = argc > 2 ? ArgString(env, args[2]) : std::string(".");
    return TakeResult(env, const_cast<char*>(fc_export_model(kind.c_str(), params.c_str(), outDir.c_str())));
}

napi_value Info(napi_env env, napi_callback_info info) {
    (void)info;
    return TakeResult(env, const_cast<char*>(fc_info()));
}

}  // namespace

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor desc[] = {
        {"abiVersion", nullptr, AbiVersion, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"initBridge", nullptr, InitBridge, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"runPython", nullptr, RunPython, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"modelPrimitive", nullptr, ModelPrimitive, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"exportModel", nullptr, ExportModel, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"info", nullptr, Info, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    return exports;
}
EXTERN_C_END

static napi_module freecadModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "freecad_napi",
    .nm_priv = ((void*)0),
    .reserved = {0},
};

extern "C" __attribute__((constructor)) void RegisterFreecadModule(void) {
    napi_module_register(&freecadModule);
}
