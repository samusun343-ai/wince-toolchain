/* C GUI sample: w32api headers + w32api import libraries only
 * (no generated SDK).  Opens a window, exercises commctrl /
 * winsock2 / tchar / events, writes the result to
 * \Storage Card\RESULT-C-GUI.TXT (pass=1 on success) and exits.
 * No modal dialogs, so it also runs unattended under QEMU. */
#include <windows.h>
#include <commctrl.h>
#include <winsock2.h>
#include <tchar.h>
#include <stdio.h>
#include <string.h>

static char logbuf[1024];
static int fails;

static void check(const char *name, int ok)
{
    char line[128];
    snprintf(line, sizeof(line), "%s=%s\n", name, ok ? "ok" : "FAIL");
    strcat(logbuf, line);
    if (!ok)
        fails++;
}

static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    if (msg == WM_DESTROY) {
        PostQuitMessage(7);
        return 0;
    }
    return DefWindowProc(hwnd, msg, wp, lp);
}

int WINAPI WinMain(HINSTANCE hi, HINSTANCE hp, LPWSTR cmd, int show)
{
    WNDCLASS wc;
    HWND hwnd;
    MSG msg;
    INITCOMMONCONTROLSEX icc;
    WSADATA wsa;
    SOCKET s;
    _TCHAR buf[32];
    FILE *f;
    int loop = 0;
    (void)hp;
    (void)cmd;

    memset(&wc, 0, sizeof(wc));
    wc.lpfnWndProc = WndProc;
    wc.hInstance = hi;
    wc.lpszClassName = TEXT("WinceToolchainCGui");
    check("register_class", RegisterClass(&wc) != 0);
    hwnd = CreateWindowEx(0, TEXT("WinceToolchainCGui"), TEXT("c-gui"),
                          WS_OVERLAPPEDWINDOW, CW_USEDEFAULT, CW_USEDEFAULT,
                          320, 240, NULL, NULL, hi, NULL);
    check("create_window", hwnd != NULL);
    if (hwnd) {
        ShowWindow(hwnd, show);
        UpdateWindow(hwnd);
    }
    icc.dwSize = sizeof(icc);
    icc.dwICC = ICC_LISTVIEW_CLASSES;
    check("init_common_controls_ex", InitCommonControlsEx(&icc) != 0);
    check("wsa_startup", WSAStartup(MAKEWORD(2, 2), &wsa) == 0);
    s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    check("socket", s != INVALID_SOCKET);
    if (s != INVALID_SOCKET)
        closesocket(s);
    WSACleanup();
    _tcscpy(buf, _T("c-gui"));
    check("tchar", _tcslen(buf) == 5);
    {
        HANDLE ev = CreateEvent(NULL, TRUE, FALSE, NULL);
        check("event_setevent", ev != NULL && SetEvent(ev));
        if (ev)
            CloseHandle(ev);
    }
    if (hwnd) {
        DestroyWindow(hwnd);
        while (GetMessage(&msg, NULL, 0, 0) > 0 && ++loop < 100) {
            TranslateMessage(&msg);
            DispatchMessage(&msg);
        }
        check("message_loop_quit", msg.message == WM_QUIT && msg.wParam == 7);
    }
    {
        char head[64];
        snprintf(head, sizeof(head), "pass=%d\n", fails == 0);
        f = fopen("\\Storage Card\\RESULT-C-GUI.TXT", "w");
        if (f) {
            fputs(head, f);
            fputs(logbuf, f);
            fclose(f);
        }
    }
    return fails;
}
