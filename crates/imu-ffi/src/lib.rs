mod f24;
mod f24a0;

use std::{panic::catch_unwind, ptr, slice};

#[repr(C)]
pub struct ImuBuffer {
    data: *mut u8,
    len: usize,
}

#[no_mangle]
pub extern "C" fn imu_abi_version() -> u32 {
    1
}

/// # Safety
/// The caller supplies readable input and writable output for the whole call.
#[no_mangle]
pub unsafe extern "C" fn imu_call_v1(input: *const u8, len: usize, out: *mut ImuBuffer) -> i32 {
    call(input, len, out, imu_core::call)
}

/// # Safety
/// The caller supplies readable PDF input and writable output for the whole call.
#[no_mangle]
pub unsafe extern "C" fn imu_pdf_text_v1(input: *const u8, len: usize, out: *mut ImuBuffer) -> i32 {
    call(input, len, out, |input| {
        let result = (|| {
            let doc = lopdf::Document::load_mem(input).ok()?;
            let pages: Vec<_> = doc.get_pages().into_keys().collect();
            if pages.is_empty() || pages.len() > 200 {
                return None;
            }
            doc.extract_text_with_limit(&pages, 8 * 1024 * 1024).ok()
        })();
        serde_json::to_vec(&serde_json::json!({"text": result})).unwrap()
    })
}

/// # Safety
/// Supply readable template and field data and a writable output buffer.
#[no_mangle]
pub unsafe extern "C" fn imu_f24_v1(input: *const u8, len: usize, out: *mut ImuBuffer) -> i32 {
    call(input, len, out, |bytes| {
        f24::render(bytes).unwrap_or_default()
    })
}

/// # Safety
/// Supply a readable F24A0 request and a writable output buffer.
#[no_mangle]
pub unsafe extern "C" fn imu_f24a0_v1(input: *const u8, len: usize, out: *mut ImuBuffer) -> i32 {
    call(input, len, out, |bytes| {
        f24a0::render(bytes).unwrap_or_default()
    })
}

unsafe fn call(
    input: *const u8,
    len: usize,
    out: *mut ImuBuffer,
    run: impl FnOnce(&[u8]) -> Vec<u8> + std::panic::UnwindSafe,
) -> i32 {
    if out.is_null() {
        return 1;
    }
    out.write(ImuBuffer {
        data: ptr::null_mut(),
        len: 0,
    });
    if input.is_null() || len == 0 || len > 128 * 1024 * 1024 {
        return 1;
    }
    let Ok(bytes) = catch_unwind(|| run(slice::from_raw_parts(input, len))) else {
        return 2;
    };
    let mut buffer = bytes.into_boxed_slice();
    let data = buffer.as_mut_ptr();
    let len = buffer.len();
    std::mem::forget(buffer);
    out.write(ImuBuffer { data, len });
    0
}

/// # Safety
/// Pass a live buffer returned by this library exactly once.
#[no_mangle]
pub unsafe extern "C" fn imu_free_v1(buffer: ImuBuffer) {
    if !buffer.data.is_null() {
        drop(Box::from_raw(ptr::slice_from_raw_parts_mut(
            buffer.data,
            buffer.len,
        )));
    }
}
