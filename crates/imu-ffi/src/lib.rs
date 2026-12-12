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
    let Ok(bytes) = catch_unwind(|| imu_core::call(slice::from_raw_parts(input, len))) else {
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
