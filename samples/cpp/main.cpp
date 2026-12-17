// C++ sample: w32api headers + libc++ (exceptions / RTTI / STL),
// no generated SDK.  Opens a window, writes the result to
// \Storage Card\RESULT-CPP.TXT (pass=1 on success) and exits.
#include <windows.h>
#include <cstdio>
#include <map>
#include <memory>
#include <string>
#include <vector>

namespace {
struct Shape {
    virtual ~Shape() = default;
    virtual int area() const = 0;
};
struct Rect : Shape {
    int w, h;
    Rect(int w_, int h_) : w(w_), h(h_) {}
    int area() const override { return w * h; }
};

LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    if (msg == WM_DESTROY) {
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProc(hwnd, msg, wp, lp);
}
} // namespace

int WINAPI WinMain(HINSTANCE hi, HINSTANCE, LPWSTR, int show)
{
    std::wstring title = L"cpp";
    std::vector<int> v{1, 2, 3, 4};
    std::map<std::string, int> m{{"a", 1}, {"b", 2}};
    std::unique_ptr<Shape> shape = std::make_unique<Rect>(6, 7);
    int caught = 0;
    try {
        throw 42;
    } catch (int e) {
        caught = e;
    }
    bool rtti = dynamic_cast<Rect *>(shape.get()) != nullptr;

    WNDCLASS wc{};
    wc.lpfnWndProc = WndProc;
    wc.hInstance = hi;
    wc.lpszClassName = TEXT("WinceToolchainCpp");
    bool registered = RegisterClass(&wc) != 0;
    HWND hwnd = CreateWindowEx(0, TEXT("WinceToolchainCpp"), title.c_str(),
                               WS_OVERLAPPEDWINDOW, CW_USEDEFAULT,
                               CW_USEDEFAULT, 320, 240, nullptr, nullptr,
                               hi, nullptr);
    if (hwnd) {
        ShowWindow(hwnd, show);
        UpdateWindow(hwnd);
        DestroyWindow(hwnd);
        MSG msg;
        int loop = 0;
        while (GetMessage(&msg, nullptr, 0, 0) > 0 && ++loop < 100) {
            TranslateMessage(&msg);
            DispatchMessage(&msg);
        }
    }

    bool ok = registered && hwnd != nullptr && v.size() == 4 &&
              m["b"] == 2 && shape->area() == 42 && caught == 42 && rtti;
    if (FILE *f = std::fopen("\\Storage Card\\RESULT-CPP.TXT", "w")) {
        std::fprintf(f,
                     "pass=%d\nregister_class=%s\ncreate_window=%s\n"
                     "vector=%zu\nmap_b=%d\narea=%d\ncaught=%d\nrtti=%s\n",
                     ok ? 1 : 0, registered ? "ok" : "FAIL",
                     hwnd ? "ok" : "FAIL", v.size(), m["b"], shape->area(),
                     caught, rtti ? "ok" : "FAIL");
        std::fclose(f);
    }
    return ok ? 0 : 1;
}
