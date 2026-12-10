//! Keeps the native Windows maximize/restore caption button responsive.

#![allow(unsafe_code)]

use std::ffi::c_void;

use windows::Win32::Foundation::{LPARAM, WPARAM};

use windows::Win32::UI::WindowsAndMessaging::{HTMAXBUTTON, IsZoomed, MSG, SC_MAXIMIZE, SC_RESTORE, SendMessageW, WM_NCLBUTTONUP, WM_SYSCOMMAND};

/// Handles a release on the native maximize/restore caption button, if any.
pub fn msg_hook(raw: *const c_void) -> bool {
    // SAFETY: winit passes the MSG it just removed from the UI thread's queue; it lives for this call.
    let Some(msg) = (unsafe { raw.cast::<MSG>().as_ref() }) else {
        return false;
    };
    if msg.message != WM_NCLBUTTONUP || msg.wParam.0 != HTMAXBUTTON as usize {
        return false;
    }

    let command = if unsafe { IsZoomed(msg.hwnd).as_bool() } { SC_RESTORE } else { SC_MAXIMIZE };
    // SAFETY: this is a documented system command for the window on its own UI thread.
    unsafe {
        SendMessageW(msg.hwnd, WM_SYSCOMMAND, Some(WPARAM(command as usize)), Some(LPARAM(0)));
    }
    true
}
