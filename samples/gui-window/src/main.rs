//! GUI sample: a classical WinCE window with standard controls,
//! using the locally generated `wince-kit` FFI bindings (coredll).
//! Requires: wince-kit-integrate --sdk <your kit> --out <kit-out>
//!           --project .   (and the wince-kit dependency line it prints)
//! Writes \Storage Card\RESULT-GUI-WINDOW.TXT; auto-closes in 30 s.
use std::ffi::c_void;
use wince_kit::coredll::*;

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(std::iter::once(0)).collect()
}

fn main() {
    // Runtime-computed Rust values shown in the window.
    let sum: u64 = (1..=100u64).filter(|n| n % 2 == 0).map(|n| n * n).sum();
    let text = format!(
        "Rust std on WinCE\r\nsum of even squares 1..=100 = {sum}\r\n\
         pid = {}  args = {:?}",
        std::process::id(),
        std::env::args().collect::<Vec<_>>()
    );
    let class_name = wide("RustGuiWindow");
    let title = wide("Rust std on WinCE - gui-window sample");
    let body = wide(&text);
    let static_class = wide("STATIC");
    let button_class = wide("BUTTON");
    let close_label = wide("Close");

    // WNDCLASSW layout (WinCE): style, lpfnWndProc, cbClsExtra,
    // cbWndExtra, hInstance, hIcon, hCursor, hbrBackground,
    // lpszMenuName, lpszClassName. 10 words.
    #[repr(C)]
    struct WndClassW {
        style: u32,
        wnd_proc: Option<unsafe extern "C" fn(*mut c_void, u32, usize, isize) -> isize>,
        cls_extra: i32,
        wnd_extra: i32,
        instance: *mut c_void,
        icon: *mut c_void,
        cursor: *mut c_void,
        background: *mut c_void,
        menu_name: *const u16,
        class_name: *const u16,
    }
    unsafe extern "C" fn wnd_proc(
        hwnd: *mut c_void,
        msg: u32,
        wparam: usize,
        lparam: isize,
    ) -> isize {
        const WM_DESTROY: u32 = 0x0002;
        const WM_COMMAND: u32 = 0x0111;
        const WM_TIMER: u32 = 0x0113;
        unsafe {
            if msg == WM_DESTROY {
                PostQuitMessage(0);
                return 0;
            }
            if msg == WM_TIMER || (msg == WM_COMMAND && (wparam & 0xffff) == 1) {
                DestroyWindow(hwnd as u32);
                return 0;
            }
            DefWindowProcW(hwnd as u32, msg, wparam as u32, lparam as u32) as isize
        }
    }

    let result = unsafe {
        // Note: binding types are the kit's inferred types
        // (DWORD/LPVOID/LPWSTR...), so a few casts are needed
        // where the inference is coarser than the real signature.
        let instance = GetModuleHandleW(std::ptr::null_mut());
        let wc = WndClassW {
            style: 0,
            wnd_proc: Some(wnd_proc),
            cls_extra: 0,
            wnd_extra: 0,
            instance: instance as *mut c_void,
            icon: std::ptr::null_mut(),
            cursor: LoadCursorW(0, std::ptr::null_mut()) as *mut c_void,
            background: (5 + 1) as *mut c_void, // COLOR_WINDOW + 1
            menu_name: std::ptr::null(),
            class_name: class_name.as_ptr(),
        };
        let atom = RegisterClassW(&wc as *const _ as *mut c_void);
        // WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_VISIBLE
        let hwnd = CreateWindowExW(
            0,
            class_name.as_ptr() as *mut u16,
            title.as_ptr() as *mut u16,
            0x00CF_0000 | 0x1000_0000,
            30 as *mut c_void,
            16,
            740 as *mut u16,
            428,
            0,
            std::ptr::null_mut(),
            instance as *mut u16,
            0,
        );
        if hwnd.is_null() {
            format!("FAIL CreateWindowExW atom={atom} err={}\npass=0\n", GetLastError() as u32)
        } else {
            // WS_CHILD | WS_VISIBLE
            let _label = CreateWindowExW(
                0,
                static_class.as_ptr() as *mut u16,
                body.as_ptr() as *mut u16,
                0x4000_0000 | 0x1000_0000,
                16 as *mut c_void,
                16,
                708 as *mut u16,
                300,
                hwnd as u32,
                std::ptr::null_mut(),
                instance as *mut u16,
                0,
            );
            let _button = CreateWindowExW(
                0,
                button_class.as_ptr() as *mut u16,
                close_label.as_ptr() as *mut u16,
                0x4000_0000 | 0x1000_0000,
                592 as *mut c_void,
                346,
                132 as *mut u16,
                40,
                hwnd as u32,
                1 as *mut c_void,
                instance as *mut u16,
                0,
            );
            ShowWindow(hwnd, 5); // SW_SHOW
            UpdateWindow(hwnd);
            SetTimer(hwnd, 1, 30_000, std::ptr::null_mut());
            let line = format!(
                "gui-window hwnd={hwnd:p} sum={sum} pid={}\npass=1\n",
                std::process::id()
            );
            let _ = std::fs::write("\\Storage Card\\RESULT-GUI-WINDOW.TXT", &line);
            // MSG layout: hwnd, message, wParam, lParam, time, pt.x, pt.y
            let mut msg = [0u32; 7];
            loop {
                let r = GetMessageW(msg.as_mut_ptr() as *mut c_void, 0, 0, 0) as i32;
                if r == 0 || r == -1 {
                    break;
                }
                TranslateMessage(msg.as_ptr() as *mut c_void);
                DispatchMessageW(msg.as_ptr() as *mut c_void);
            }
            line
        }
    };
    print!("{result}");
    if !result.contains("pass=1") {
        std::process::exit(1);
    }
}
