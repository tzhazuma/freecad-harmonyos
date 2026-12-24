// C ABI bridge that embeds the cross-compiled CPython 3.11.9 (static libpython3.11.a linked
// inside libFreeCADBase.so) and drives the real FreeCAD 26.3 App/Part (OCCT 7.9.3) modules.
#include <Python.h>
#include <dlfcn.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include "python_helpers.h"

namespace {

std::string g_status = "{\"ok\":false,\"error\":\"not initialized\"}";
std::string g_base;
std::string g_libdir;
bool g_ready = false;

std::string json_q(const std::string& s) {
    std::string o = "\"";
    for (unsigned char c : s) {
        switch (c) {
            case '"': o += "\\\""; break;
            case '\\': o += "\\\\"; break;
            case '\n': o += "\\n"; break;
            case '\r': o += "\\r"; break;
            case '\t': o += "\\t"; break;
            default:
                if (c < 0x20) {
                    char b[8];
                    snprintf(b, sizeof(b), "\\u%04x", c);
                    o += b;
                } else {
                    o += static_cast<char>(c);
                }
        }
    }
    o += "\"";
    return o;
}

bool mkdir_p(const std::string& path) {
    std::string cur;
    for (size_t i = 0; i < path.size(); ++i) {
        cur += path[i];
        if (path[i] == '/' && cur.size() > 1) {
            mkdir(cur.c_str(), 0755);
        }
    }
    if (!cur.empty() && cur.back() != '/') {
        mkdir(cur.c_str(), 0755);
    }
    struct stat st;
    return stat(path.c_str(), &st) == 0 && S_ISDIR(st.st_mode);
}

std::string dirname_of(const std::string& p) {
    auto pos = p.find_last_of('/');
    return pos == std::string::npos ? std::string(".") : p.substr(0, pos);
}

bool extract_tar(const std::string& tar_path, const std::string& dest, std::string& err) {
    FILE* f = fopen(tar_path.c_str(), "rb");
    if (!f) {
        err = "cannot open " + tar_path;
        return false;
    }
    char hdr[512];
    while (fread(hdr, 1, 512, f) == 512) {
        bool zero = true;
        for (int i = 0; i < 512; ++i) {
            if (hdr[i] != 0) {
                zero = false;
                break;
            }
        }
        if (zero) {
            break;
        }
        std::string name(hdr, strnlen(hdr, 100));
        std::string prefix(hdr + 345, strnlen(hdr + 345, 155));
        if (!prefix.empty()) {
            name = prefix + "/" + name;
        }
        char szbuf[13];
        memcpy(szbuf, hdr + 124, 12);
        szbuf[12] = 0;
        size_t size = static_cast<size_t>(strtoull(szbuf, nullptr, 8));
        char type = hdr[156];
        if (name.rfind("./", 0) == 0) {
            name = name.substr(2);
        }
        while (!name.empty() && name.back() == '/') {
            name.pop_back();
        }
        bool safe = !name.empty() && name.find("..") == std::string::npos && name[0] != '/';
        if (safe) {
            std::string full = dest + "/" + name;
            if (type == '5') {
                mkdir_p(full);
            } else if (type == '0' || type == 0) {
                mkdir_p(dirname_of(full));
                FILE* out = fopen(full.c_str(), "wb");
                if (!out) {
                    fclose(f);
                    err = "cannot write " + full;
                    return false;
                }
                size_t left = size;
                char buf[65536];
                while (left > 0) {
                    size_t want = left < sizeof(buf) ? left : sizeof(buf);
                    size_t n = fread(buf, 1, want, f);
                    if (n == 0) {
                        break;
                    }
                    fwrite(buf, 1, n, out);
                    left -= n;
                }
                fclose(out);
            }
        } else if (!name.empty()) {
            fseek(f, static_cast<long>(size), SEEK_CUR);
        }
        size_t pad = (512 - (size % 512)) % 512;
        if (pad) {
            fseek(f, static_cast<long>(pad), SEEK_CUR);
        }
    }
    fclose(f);
    return true;
}

std::string py_str(PyObject* o) {
    if (!o) {
        return std::string();
    }
    PyObject* s = PyObject_Str(o);
    if (!s) {
        PyErr_Clear();
        return std::string();
    }
    const char* c = PyUnicode_AsUTF8(s);
    std::string r = c ? c : "";
    Py_DECREF(s);
    return r;
}

void consume_pyerr(std::string& err) {
    if (!PyErr_Occurred()) {
        return;
    }
    PyObject *ptype = nullptr, *pvalue = nullptr, *ptb = nullptr;
    PyErr_Fetch(&ptype, &pvalue, &ptb);
    PyErr_NormalizeException(&ptype, &pvalue, &ptb);
    std::string msg;
    if (pvalue) {
        msg = py_str(pvalue);
        PyObject* tname = ptype ? PyObject_GetAttrString(ptype, "__name__") : nullptr;
        if (tname) {
            msg = py_str(tname) + ": " + msg;
            Py_DECREF(tname);
        }
    }
    if (ptb) {
        PyObject* tbmod = PyImport_ImportModule("traceback");
        if (tbmod) {
            PyObject* none = Py_None;
            PyObject* lines = PyObject_CallMethod(
                tbmod, "format_exception", "OOO", ptype ? ptype : none, pvalue ? pvalue : none, ptb);
            if (lines) {
                PyObject* empty = PyUnicode_FromString("");
                PyObject* joined = empty ? PyUnicode_Join(empty, lines) : nullptr;
                if (joined) {
                    msg += "\n" + py_str(joined);
                    Py_DECREF(joined);
                }
                Py_XDECREF(empty);
                Py_DECREF(lines);
            }
            Py_DECREF(tbmod);
        }
        PyErr_Clear();
    }
    if (!err.empty() && err.back() != '\n') {
        err += "\n";
    }
    err += msg;
    Py_XDECREF(ptype);
    Py_XDECREF(pvalue);
    Py_XDECREF(ptb);
}

struct RunResult {
    bool ok;
    std::string out;
    std::string err;
};

RunResult run_capture(const char* code, PyObject* globals) {
    RunResult r{false, std::string(), std::string()};
    PyObject* sysmod = PyImport_ImportModule("sys");
    PyObject* iomod = PyImport_ImportModule("io");
    if (!sysmod || !iomod) {
        consume_pyerr(r.err);
        Py_XDECREF(sysmod);
        Py_XDECREF(iomod);
        return r;
    }
    PyObject* sio_cls = PyObject_GetAttrString(iomod, "StringIO");
    PyObject* so = sio_cls ? PyObject_CallNoArgs(sio_cls) : nullptr;
    PyObject* se = sio_cls ? PyObject_CallNoArgs(sio_cls) : nullptr;
    PyObject* old_out = PyObject_GetAttrString(sysmod, "stdout");
    PyObject* old_err = PyObject_GetAttrString(sysmod, "stderr");
    if (so) {
        PyObject_SetAttrString(sysmod, "stdout", so);
    }
    if (se) {
        PyObject_SetAttrString(sysmod, "stderr", se);
    }
    PyObject* res = PyRun_String(code, Py_file_input, globals, globals);
    if (so) {
        PyObject_SetAttrString(sysmod, "stdout", old_out ? old_out : Py_None);
    }
    if (se) {
        PyObject_SetAttrString(sysmod, "stderr", old_err ? old_err : Py_None);
    }
    r.ok = (res != nullptr);
    if (!res) {
        consume_pyerr(r.err);
    }
    Py_XDECREF(res);
    if (so) {
        PyObject* v = PyObject_CallMethod(so, "getvalue", nullptr);
        r.out = py_str(v);
        Py_XDECREF(v);
    }
    if (se) {
        PyObject* v = PyObject_CallMethod(se, "getvalue", nullptr);
        r.err += py_str(v);
        Py_XDECREF(v);
    }
    Py_XDECREF(old_out);
    Py_XDECREF(old_err);
    Py_XDECREF(so);
    Py_XDECREF(se);
    Py_XDECREF(sio_cls);
    Py_XDECREF(iomod);
    Py_XDECREF(sysmod);
    return r;
}

PyObject* get_helper_module() {
    PyObject* modules = PyImport_GetModuleDict();
    return modules ? PyDict_GetItemString(modules, "fcbridge") : nullptr;
}

}  // namespace

extern "C" {

const char* fc_abi_version() {
    return strdup("freecad-harmonyos-26.3/1");
}

const char* fc_init(const char* files_dir) {
    if (g_ready) {
        return strdup(g_status.c_str());
    }
    std::string fd = files_dir ? files_dir : "";
    if (fd.empty()) {
        return strdup("{\"ok\":false,\"error\":\"empty filesDir\"}");
    }
    g_base = fd + "/fc";
    {
        Dl_info info;
        if (dladdr(reinterpret_cast<void*>(&fc_abi_version), &info) && info.dli_fname) {
            g_libdir = dirname_of(std::string(info.dli_fname));
        } else {
            g_libdir = ".";
        }
    }
    mkdir_p(g_base);
    mkdir_p(g_base + "/Mod");
    mkdir_p(g_base + "/lib");
    mkdir_p(g_base + "/tmp");
    mkdir_p(g_base + "/.config");
    mkdir_p(g_base + "/.local/share");
    mkdir_p(g_base + "/.cache");

    setenv("HOME", g_base.c_str(), 1);
    setenv("XDG_CONFIG_HOME", (g_base + "/.config").c_str(), 1);
    setenv("XDG_DATA_HOME", (g_base + "/.local/share").c_str(), 1);
    setenv("XDG_CACHE_HOME", (g_base + "/.cache").c_str(), 1);
    setenv("TMPDIR", (g_base + "/tmp").c_str(), 1);
    setenv("FREECAD_HOME_PATH", g_base.c_str(), 1);
    setenv("LANG", "C", 1);
    setenv("LC_ALL", "C", 1);
    if (chdir(g_base.c_str()) != 0) {
        // non-fatal
    }

    std::string tar = fd + "/fcpython.tar";
    struct stat st;
    if (stat(tar.c_str(), &st) == 0) {
        std::string err;
        if (!extract_tar(tar, g_base, err)) {
            g_status = "{\"ok\":false,\"error\":" + json_q("tar: " + err) + "}";
            return strdup(g_status.c_str());
        }
    }

    PyConfig config;
    PyConfig_InitPythonConfig(&config);
    config.parse_argv = 0;
    config.write_bytecode = 0;
    config.user_site_directory = 0;
    config.site_import = 0;
    config.use_environment = 0;
    config.install_signal_handlers = 0;
    std::vector<std::string> sp = {
        g_base + "/python311.zip",
        g_libdir,
        g_base + "/Ext",
        g_base + "/Mod/Part",
        g_base + "/Mod/Material",
        g_base,
    };
    for (auto& p : sp) {
        wchar_t* wp = Py_DecodeLocale(p.c_str(), nullptr);
        if (wp) {
            PyWideStringList_Append(&config.module_search_paths, wp);
            PyMem_RawFree(wp);
        }
    }
    config.module_search_paths_set = 1;
    PyStatus status = Py_InitializeFromConfig(&config);
    PyConfig_Clear(&config);
    if (PyStatus_Exception(status)) {
        g_status = "{\"ok\":false,\"error\":" +
                   json_q(std::string("Py_InitializeFromConfig failed: ") + (status.err_msg ? status.err_msg : "?")) + "}";
        return strdup(g_status.c_str());
    }

    PyObject* sysmod = PyImport_ImportModule("sys");
    PyObject* builtins = PyImport_AddModule("builtins");
    PyObject* bdict = builtins ? PyModule_GetDict(builtins) : nullptr;
    PyObject* mod = PyModule_New("fcbridge");
    PyObject* dict = PyModule_GetDict(mod);
    PyDict_SetItemString(dict, "__name__", PyUnicode_FromString("fcbridge"));
    if (bdict) {
        PyDict_SetItemString(dict, "__builtins__", bdict);
    }
    PyObject* sysmodules = sysmod ? PyObject_GetAttrString(sysmod, "modules") : nullptr;
    if (sysmodules) {
        PyDict_SetItemString(sysmodules, "fcbridge", mod);
    }
    RunResult hr = run_capture(FC_PY_HELPERS, dict);
    if (!hr.ok) {
        g_status = "{\"ok\":false,\"error\":" + json_q("helpers: " + hr.err) + "}";
        return strdup(g_status.c_str());
    }

    PyObject* boot = PyModule_New("fcboot");
    PyObject* bd = PyModule_GetDict(boot);
    PyDict_SetItemString(bd, "__name__", PyUnicode_FromString("fcboot"));
    if (bdict) {
        PyDict_SetItemString(bd, "__builtins__", bdict);
    }
    RunResult imp = run_capture("import FreeCAD\nimport Part\n", bd);
    if (!imp.ok) {
        g_status = "{\"ok\":false,\"error\":" + json_q("import FreeCAD/Part failed: " + imp.err) +
                   ",\"output\":" + json_q(imp.out) + "}";
        return strdup(g_status.c_str());
    }
    PyObject* info = PyObject_CallMethod(mod, "info", nullptr);
    std::string info_str = py_str(info);
    Py_XDECREF(info);
    if (!info_str.empty() && info_str.front() == '{') {
        g_status = info_str.substr(0, info_str.size() - 1) + ",\"import_log\":" + json_q(imp.out) +
                   ",\"libdir\":" + json_q(g_libdir) + "}";
    } else {
        g_status = "{\"ok\":true}";
    }
    g_ready = true;
    Py_XDECREF(sysmodules);
    Py_XDECREF(mod);
    Py_XDECREF(sysmod);
    Py_DECREF(boot);
    PyEval_SaveThread();
    return strdup(g_status.c_str());
}

const char* fc_run_python(const char* code) {
    if (!g_ready) {
        return strdup("{\"ok\":false,\"error\":\"bridge not initialized\"}");
    }
    PyGILState_STATE gil = PyGILState_Ensure();
    PyObject* globals = PyDict_New();
    PyDict_SetItemString(globals, "__name__", PyUnicode_FromString("__main__"));
    RunResult r = run_capture(code ? code : "", globals);
    Py_DECREF(globals);
    PyGILState_Release(gil);
    std::string out = "{\"ok\":" + std::string(r.ok ? "true" : "false") + ",\"output\":" + json_q(r.out) +
                      ",\"error\":" + json_q(r.err) + "}";
    return strdup(out.c_str());
}

const char* fc_model_primitive(const char* kind, const char* params_json) {
    if (!g_ready) {
        return strdup("{\"ok\":false,\"error\":\"bridge not initialized\"}");
    }
    PyGILState_STATE gil = PyGILState_Ensure();
    PyObject* mod = get_helper_module();
    std::string res = "{\"ok\":false,\"error\":\"fcbridge module missing\"}";
    if (mod) {
        PyObject* out = PyObject_CallMethod(mod, "model", "ss", kind ? kind : "", params_json ? params_json : "");
        if (out) {
            res = py_str(out);
            Py_DECREF(out);
        } else {
            std::string e;
            consume_pyerr(e);
            res = "{\"ok\":false,\"error\":" + json_q(e) + "}";
        }
    }
    PyGILState_Release(gil);
    return strdup(res.c_str());
}

const char* fc_export_model(const char* kind, const char* params_json, const char* out_dir) {
    if (!g_ready) {
        return strdup("{\"ok\":false,\"error\":\"bridge not initialized\"}");
    }
    PyGILState_STATE gil = PyGILState_Ensure();
    PyObject* mod = get_helper_module();
    std::string res = "{\"ok\":false,\"error\":\"fcbridge module missing\"}";
    if (mod) {
        PyObject* out = PyObject_CallMethod(
            mod, "export_shape", "sss", kind ? kind : "", params_json ? params_json : "", out_dir ? out_dir : "");
        if (out) {
            res = py_str(out);
            Py_DECREF(out);
        } else {
            std::string e;
            consume_pyerr(e);
            res = "{\"ok\":false,\"error\":" + json_q(e) + "}";
        }
    }
    PyGILState_Release(gil);
    return strdup(res.c_str());
}

const char* fc_info() {
    if (!g_ready) {
        return strdup("{\"ok\":false,\"error\":\"bridge not initialized\"}");
    }
    PyGILState_STATE gil = PyGILState_Ensure();
    PyObject* mod = get_helper_module();
    std::string res = "{\"ok\":false,\"error\":\"fcbridge module missing\"}";
    if (mod) {
        PyObject* out = PyObject_CallMethod(mod, "info", nullptr);
        if (out) {
            res = py_str(out);
            Py_DECREF(out);
        } else {
            std::string e;
            consume_pyerr(e);
            res = "{\"ok\":false,\"error\":" + json_q(e) + "}";
        }
    }
    PyGILState_Release(gil);
    return strdup(res.c_str());
}

void fc_free(char* p) {
    if (p) {
        free(p);
    }
}

}  // extern "C"
