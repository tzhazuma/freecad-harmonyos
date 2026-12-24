// Standalone (non-NAPI) smoke runner for the FreeCAD OHOS bridge, used by the optional
// QEMU arm64 check in CI: links the same staged libs and drives fc_init / fc_run_python /
// fc_model_primitive / fc_export_model exactly like libfreecad_napi.so does.
//
// Usage: fc_smoke <filesDir>
#include <cstdio>
#include <cstdlib>
#include <cstring>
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

static bool is_ok(const char* s) {
    return s && strstr(s, "\"ok\": false") == nullptr && strstr(s, "\"ok\":false") == nullptr;
}

static bool show(const char* tag, char* raw, size_t max_chars) {
    bool ok = is_ok(raw);
    std::string s = raw ? raw : "(null)";
    if (s.size() > max_chars) {
        s = s.substr(0, max_chars) + "...[truncated]";
    }
    printf("== %s ok=%d ==\n%s\n", tag, ok ? 1 : 0, s.c_str());
    fflush(stdout);
    if (raw) {
        fc_free(raw);
    }
    return ok;
}

int main(int argc, char** argv) {
    if (argc < 2) {
        printf("usage: fc_smoke <filesDir>\n");
        return 2;
    }
    printf("abi=%s\n", fc_abi_version());
    bool all_ok = true;
    all_ok &= show("abi_ok", strdup("{\"ok\": true}"), 10);

    char* init = const_cast<char*>(fc_init(argv[1]));
    bool init_ok = is_ok(init);
    all_ok &= show("init", init, 1500);
    if (!init_ok) {
        printf("SMOKE FAILED at init\n");
        return 1;
    }

    all_ok &= show("python", const_cast<char*>(fc_run_python(
        "import FreeCAD, Part\n"
        "b = Part.makeBox(10, 20, 30)\n"
        "c = Part.makeCylinder(4, 30)\n"
        "s = b.cut(c)\n"
        "print('FreeCAD', ' '.join(FreeCAD.Version()[:3]))\n"
        "print('box volume', round(b.Volume, 3), 'faces', len(b.Faces))\n"
        "print('cut volume', round(s.Volume, 3), 'faces', len(s.Faces))\n"
        "print('vector', FreeCAD.Vector(1,2,3).Length)\n"
        "print('tessellate', len(b.tessellate(0.5)[0]), len(b.tessellate(0.5)[1]))\n")), 1200);

    all_ok &= show("model_box", const_cast<char*>(fc_model_primitive(
        "box", "{\"length\":20,\"width\":10,\"height\":5,\"tolerance\":0.5}")), 320);

    all_ok &= show("model_cut", const_cast<char*>(fc_model_primitive(
        "cut",
        "{\"a\":{\"kind\":\"box\",\"params\":{\"length\":20,\"width\":10,\"height\":10}},"
        "\"b\":{\"kind\":\"cylinder\",\"params\":{\"radius\":3,\"height\":20},\"translate\":[10,5,-5]},"
        "\"tolerance\":0.5}")), 320);

    all_ok &= show("model_fillet", const_cast<char*>(fc_model_primitive(
        "box", "{\"length\":12,\"width\":9,\"height\":6,\"fillet\":1.0,\"tolerance\":0.4}")), 320);

    all_ok &= show("export", const_cast<char*>(fc_export_model(
        "box", "{\"length\":20,\"width\":10,\"height\":5,\"tolerance\":0.5}", argv[1])), 600);

    all_ok &= show("info", const_cast<char*>(fc_info()), 900);

    printf("SMOKE %s\n", all_ok ? "PASSED" : "FAILED");
    return all_ok ? 0 : 1;
}
