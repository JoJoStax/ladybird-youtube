//! Minimal null-checked C-ABI surface for Android JNI or desktop shell integration.
//!
//! Functions operate on caller-owned UTF-8 C strings (`*const c_char`). All pointers
//! are checked for null before dereferencing.

use std::ffi::{CStr, CString};
use std::os::raw::c_char;

use crate::config::AppConfig;
use crate::guard::UrlGuard;

/// Opaque handle representing a loaded web app guard, display name, and isolation identity.
pub struct LbWebAppHandle {
    name: CString,
    app_identity: CString,
    runtime_mode_code: i32,
    guard: UrlGuard,
}

/// Create a handle from an `app.toml` file path. Returns null on error or null path.
///
/// # Safety
/// `config_path` must be either null or a valid, null-terminated C string.
#[no_mangle]
pub unsafe extern "C" fn lb_webapp_from_file(config_path: *const c_char) -> *mut LbWebAppHandle {
    if config_path.is_null() {
        return std::ptr::null_mut();
    }
    let Ok(path_str) = CStr::from_ptr(config_path).to_str() else {
        return std::ptr::null_mut();
    };
    let Ok(config) = AppConfig::from_file(path_str) else {
        return std::ptr::null_mut();
    };
    let Ok(name) = CString::new(config.app.name.as_str()) else {
        return std::ptr::null_mut();
    };
    let identity_str = config.isolation.app_identity(&config.app.id);
    let Ok(app_identity) = CString::new(identity_str) else {
        return std::ptr::null_mut();
    };
    let runtime_mode_code = config.isolation.runtime_mode.ffi_code();
    let guard = UrlGuard::from_config(&config);
    Box::into_raw(Box::new(LbWebAppHandle {
        name,
        app_identity,
        runtime_mode_code,
        guard,
    }))
}

/// Free a handle previously returned by [`lb_webapp_from_file`]. Safe to call with null.
///
/// # Safety
/// `handle` must be either null or a pointer returned by [`lb_webapp_from_file`] that
/// has not already been freed.
#[no_mangle]
pub unsafe extern "C" fn lb_webapp_free(handle: *mut LbWebAppHandle) {
    if !handle.is_null() {
        drop(Box::from_raw(handle));
    }
}

/// Return a pointer to the app's null-terminated display name, or null if `handle` is null.
///
/// # Safety
/// `handle` must be either null or a valid handle returned by [`lb_webapp_from_file`].
/// The returned pointer remains valid until [`lb_webapp_free`] is called.
#[no_mangle]
pub unsafe extern "C" fn lb_webapp_name_ptr(handle: *const LbWebAppHandle) -> *const c_char {
    if handle.is_null() {
        return std::ptr::null();
    }
    (*handle).name.as_ptr()
}

/// Return a pointer to the app's null-terminated reverse-DNS identity, or null if `handle` is null.
///
/// # Safety
/// `handle` must be either null or a valid handle returned by [`lb_webapp_from_file`].
/// The returned pointer remains valid until [`lb_webapp_free`] is called.
#[no_mangle]
pub unsafe extern "C" fn lb_webapp_app_identity_ptr(
    handle: *const LbWebAppHandle,
) -> *const c_char {
    if handle.is_null() {
        return std::ptr::null();
    }
    (*handle).app_identity.as_ptr()
}

/// Return the runtime sharing mode code (`0` = shared_engine_daemon, `1` = shared_host_process,
/// `2` = dedicated_process), or `-1` if `handle` is null.
///
/// # Safety
/// `handle` must be either null or a valid handle returned by [`lb_webapp_from_file`].
#[no_mangle]
pub unsafe extern "C" fn lb_webapp_runtime_mode(handle: *const LbWebAppHandle) -> i32 {
    if handle.is_null() {
        return -1;
    }
    (*handle).runtime_mode_code
}

/// Return `1` if `url` is allowed for the given app handle, `0` otherwise (including on null).
///
/// # Safety
/// `handle` must be either null or a valid handle returned by [`lb_webapp_from_file`].
/// `url` must be either null or a valid, null-terminated C string.
#[no_mangle]
pub unsafe extern "C" fn lb_webapp_is_url_allowed(
    handle: *const LbWebAppHandle,
    url: *const c_char,
) -> i32 {
    if handle.is_null() || url.is_null() {
        return 0;
    }
    let Ok(url_str) = CStr::from_ptr(url).to_str() else {
        return 0;
    };
    if (*handle).guard.is_allowed_url(url_str) {
        1
    } else {
        0
    }
}
