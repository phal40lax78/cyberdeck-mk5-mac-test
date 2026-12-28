//! A file or a folder into the Recycle Bin, for [crate::remove::recycle].

use std::io;
use std::path::Path;

/// `ITransferSource::RecycleItem`, which recycles or fails: neither
/// `SHFileOperationW` nor `IFileOperation::DeleteItem` does, both deleting
/// for good what the bin cannot take. The bin off, a share, an item too large
/// or too deep for it: the file stays, and the error is `Unsupported`.
///
/// The technique is that of the `trash` crate 5.4.2 (src/windows.rs), MIT,
/// Copyright (c) 2019 Artur Barnabas Kovacs
/// (https://github.com/Byron/trash-rs): "Permission is hereby granted, free
/// of charge, to any person obtaining a copy of this software and associated
/// documentation files (the "Software"), to deal in the Software without
/// restriction, including without limitation the rights to use, copy,
/// modify, merge, publish, distribute, sublicense, and/or sell copies of the
/// Software, and to permit persons to whom the Software is furnished to do
/// so, subject to the following conditions: The above copyright notice and
/// this permission notice shall be included in all copies or substantial
/// portions of the Software. THE SOFTWARE IS PROVIDED "AS IS", WITHOUT
/// WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO
/// THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
/// NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE
/// LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF
/// CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH
/// THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE."
pub fn recycle_item(path: &Path) -> io::Result<()> {
    use windows::Win32::System::Com::{COINIT_APARTMENTTHREADED, CoInitializeEx, CoUninitialize};
    use windows::Win32::UI::Shell::{
        COPYENGINE_E_RECYCLE_BIN_NOT_FOUND, COPYENGINE_E_RECYCLE_FORCE_NUKE,
        COPYENGINE_E_RECYCLE_PATH_TOO_LONG, COPYENGINE_E_RECYCLE_SIZE_TOO_BIG,
    };
    // the shell drops a name's last `.` or space, and would take another file
    let odd = path.components().any(|c| {
        matches!(c, std::path::Component::Normal(n)
            if n.to_string_lossy().ends_with(['.', ' ']))
    });
    if odd {
        return Err(io::ErrorKind::Unsupported.into());
    }
    // SAFETY: balanced below; a thread already in the other model keeps it
    let com = unsafe { CoInitializeEx(None, COINIT_APARTMENTTHREADED) };
    let done = recycle_on(path);
    if com.is_ok() {
        // SAFETY: the interfaces of [recycle_on] are dropped
        unsafe { CoUninitialize() };
    }
    if let Err(e) = done {
        let no_bin = [
            COPYENGINE_E_RECYCLE_BIN_NOT_FOUND,
            COPYENGINE_E_RECYCLE_FORCE_NUKE,
            COPYENGINE_E_RECYCLE_PATH_TOO_LONG,
            COPYENGINE_E_RECYCLE_SIZE_TOO_BIG,
        ];
        let kind = if no_bin.contains(&e.code()) {
            io::ErrorKind::Unsupported
        } else {
            io::ErrorKind::Other
        };
        let said = format!("the Recycle Bin said {:#010x}", e.code().0);
        return Err(io::Error::new(kind, said));
    }
    if std::fs::symlink_metadata(path).is_ok() {
        return Err(io::Error::other("still on disk"));
    }
    Ok(())
}

fn recycle_on(path: &Path) -> windows::core::Result<()> {
    use std::os::windows::ffi::OsStrExt;
    use windows::Win32::UI::Shell::{
        BHID_Transfer, FOLDERID_RecycleBinFolder, IShellItem, ITransferSource, KF_FLAG_DEFAULT,
        SHCreateItemFromParsingName, SHGetKnownFolderItem, TSF_NORMAL,
    };
    use windows::core::PCWSTR;
    let wide: Vec<u16> = path
        .as_os_str()
        .encode_wide()
        .map(|c| {
            if c == u16::from(b'/') {
                u16::from(b'\\')
            } else {
                c
            }
        })
        .chain([0])
        .collect();
    // SAFETY: `wide` ends in a NUL and outlives the calls; the interfaces are
    // the shell's own
    unsafe {
        let bin: IShellItem =
            SHGetKnownFolderItem(&FOLDERID_RecycleBinFolder, KF_FLAG_DEFAULT, None)?;
        let item: IShellItem = SHCreateItemFromParsingName(PCWSTR(wide.as_ptr()), None)?;
        let source: ITransferSource = item.GetParent()?.BindToHandler(None, &BHID_Transfer)?;
        source
            .RecycleItem(&item, &bin, TSF_NORMAL.0 as u32)
            .map(drop)
    }
}

/// `FOF_ALLOWUNDO` is the bin; the rest is no window and no question. A file
/// another process holds without sharing its delete stays, as it does for a
/// plain delete.
pub fn trash(path: &Path) -> io::Result<()> {
    use std::os::windows::ffi::OsStrExt;
    use windows::Win32::UI::Shell::{
        FO_DELETE, FOF_ALLOWUNDO, FOF_NO_UI, SHFILEOPSTRUCTW, SHFileOperationW,
    };
    use windows::core::PCWSTR;
    // backslashes alone, and a list of one: its own end, then the list's
    let from: Vec<u16> = path
        .as_os_str()
        .encode_wide()
        .map(|c| {
            if c == u16::from(b'/') {
                u16::from(b'\\')
            } else {
                c
            }
        })
        .chain([0, 0])
        .collect();
    let mut op = SHFILEOPSTRUCTW {
        wFunc: FO_DELETE,
        pFrom: PCWSTR(from.as_ptr()),
        fFlags: (FOF_ALLOWUNDO | FOF_NO_UI).0 as u16,
        ..Default::default()
    };
    // SAFETY: `op` and `from` outlive the call, and `from` ends in two NULs
    let code = unsafe { SHFileOperationW(&mut op) };
    if code != 0 {
        return Err(io::Error::other(format!("the Recycle Bin said {code}")));
    }
    if std::fs::symlink_metadata(path).is_ok() {
        return Err(io::Error::other("still on disk"));
    }
    Ok(())
}
