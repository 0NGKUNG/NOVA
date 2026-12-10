use super::*;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ShelfDragPayload {
    Files(Vec<PathBuf>),
    Text(String),
}

pub fn resolve_shelf_drag_payload_from(
    items: &[ShelfItem],
    root: &Path,
    ids: &[String],
) -> Result<ShelfDragPayload, String> {
    if ids.is_empty() {
        return Err("No Shelf items selected for drag".to_string());
    }
    let mut selected: Vec<&ShelfItem> = Vec::with_capacity(ids.len());
    for id in ids {
        if let Some(item) = items.iter().find(|it| &it.id == id) {
            if !selected.iter().any(|existing| existing.id == item.id) {
                selected.push(item);
            }
        }
    }
    if selected.is_empty() {
        return Err("Selected Shelf items not found".to_string());
    }

    let mut file_paths: Vec<PathBuf> = Vec::new();
    for item in &selected {
        if let Some(ref disk_path) = item.disk_path {
            let valid = validate_shelf_open_path(root, disk_path)?;
            file_paths.push(valid);
        }
    }
    if !file_paths.is_empty() {
        return Ok(ShelfDragPayload::Files(file_paths));
    }

    let texts: Vec<String> = selected
        .iter()
        .filter_map(|it| it.text_content.clone().or_else(|| Some(it.preview.clone())))
        .filter(|t| !t.trim().is_empty())
        .collect();
    if texts.is_empty() {
        return Err("Selected Shelf items have no draggable content".to_string());
    }
    Ok(ShelfDragPayload::Text(texts.join("\n\n")))
}

pub fn resolve_shelf_drag_payload(ids: &[String]) -> Result<ShelfDragPayload, String> {
    let items = load_shelf_items();
    resolve_shelf_drag_payload_from(&items, &shelf_files_dir(), ids)
}

#[cfg(windows)]
pub fn perform_native_shelf_drag(hwnd: isize, payload: ShelfDragPayload) -> Result<bool, String> {
    use std::ffi::OsStr;
    use std::mem::{size_of, ManuallyDrop};
    use std::os::windows::ffi::OsStrExt;
    use windows::core::{implement, Result as WinResult, HRESULT, PCWSTR};
    use windows::Win32::Foundation::{
        BOOL, DATA_S_SAMEFORMATETC, DV_E_FORMATETC, E_NOTIMPL, E_POINTER, GlobalFree, HGLOBAL,
        HWND, POINT, S_OK,
    };
    use windows::Win32::System::Com::{
        IAdviseSink, IDataObject, IDataObject_Impl, IEnumFORMATETC, IEnumSTATDATA, DATADIR_GET,
        DVASPECT_CONTENT, FORMATETC, STGMEDIUM, STGMEDIUM_0, TYMED_HGLOBAL,
    };
    use windows::Win32::System::Memory::{
        GlobalAlloc, GlobalLock, GlobalUnlock, GMEM_MOVEABLE, GMEM_ZEROINIT,
    };
    use windows::Win32::System::Ole::{
        OleInitialize, OleUninitialize, CF_HDROP, CF_UNICODETEXT, DROPEFFECT, DROPEFFECT_COPY,
        DROPEFFECT_LINK, IDropSource,
    };
    use windows::Win32::UI::Input::KeyboardAndMouse::ReleaseCapture;
    use windows::Win32::UI::Shell::Common::ITEMIDLIST;
    use windows::Win32::UI::Shell::{
        ILCreateFromPathW, ILFindLastID, ILFree, SHCreateDataObject, SHCreateStdEnumFmtEtc,
        SHDoDragDrop, DROPFILES,
    };

    struct OleInitGuard(bool);
    impl Drop for OleInitGuard {
        fn drop(&mut self) {
            if self.0 {
                unsafe { OleUninitialize() };
            }
        }
    }

    struct PidlGuard(*mut ITEMIDLIST);
    impl Drop for PidlGuard {
        fn drop(&mut self) {
            if !self.0.is_null() {
                unsafe { ILFree(Some(self.0 as *const _)) };
            }
        }
    }

    #[implement(IDataObject)]
    struct HGlobalDataObject {
        cf_format: u16,
        bytes: Vec<u8>,
    }

    impl HGlobalDataObject {
        fn make_formatetc(&self) -> FORMATETC {
            FORMATETC {
                cfFormat: self.cf_format,
                ptd: std::ptr::null_mut(),
                dwAspect: DVASPECT_CONTENT.0,
                lindex: -1,
                tymed: TYMED_HGLOBAL.0 as u32,
            }
        }

        fn matches_format(&self, fmt: *const FORMATETC) -> bool {
            if fmt.is_null() {
                return false;
            }
            let fmt = unsafe { &*fmt };
            fmt.cfFormat == self.cf_format
                && (fmt.tymed & (TYMED_HGLOBAL.0 as u32)) != 0
                && (fmt.dwAspect == 0 || (fmt.dwAspect & DVASPECT_CONTENT.0) != 0)
        }
    }

    impl IDataObject_Impl for HGlobalDataObject_Impl {
        fn GetData(&self, pformatetcin: *const FORMATETC) -> WinResult<STGMEDIUM> {
            if pformatetcin.is_null() {
                return Err(E_POINTER.into());
            }
            if !self.matches_format(pformatetcin) {
                return Err(DV_E_FORMATETC.into());
            }
            unsafe {
                let hglobal: HGLOBAL =
                    GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, self.bytes.len().max(2))?;
                let ptr = GlobalLock(hglobal) as *mut u8;
                if ptr.is_null() {
                    let _ = GlobalFree(hglobal);
                    return Err(E_POINTER.into());
                }
                std::ptr::copy_nonoverlapping(self.bytes.as_ptr(), ptr, self.bytes.len());
                let _ = GlobalUnlock(hglobal);
                Ok(STGMEDIUM {
                    tymed: TYMED_HGLOBAL.0 as u32,
                    u: STGMEDIUM_0 { hGlobal: hglobal },
                    pUnkForRelease: ManuallyDrop::new(None),
                })
            }
        }

        fn GetDataHere(
            &self,
            _pformatetc: *const FORMATETC,
            _pmedium: *mut STGMEDIUM,
        ) -> WinResult<()> {
            Err(E_NOTIMPL.into())
        }

        fn QueryGetData(&self, pformatetc: *const FORMATETC) -> HRESULT {
            if self.matches_format(pformatetc) {
                S_OK
            } else {
                DV_E_FORMATETC
            }
        }

        fn GetCanonicalFormatEtc(
            &self,
            _pformatectin: *const FORMATETC,
            pformatetcout: *mut FORMATETC,
        ) -> HRESULT {
            if !pformatetcout.is_null() {
                unsafe {
                    (*pformatetcout).ptd = std::ptr::null_mut();
                }
            }
            DATA_S_SAMEFORMATETC
        }

        fn SetData(
            &self,
            _pformatetc: *const FORMATETC,
            _pmedium: *const STGMEDIUM,
            _frelease: BOOL,
        ) -> WinResult<()> {
            Err(E_NOTIMPL.into())
        }

        fn EnumFormatEtc(&self, dwdirection: u32) -> WinResult<IEnumFORMATETC> {
            if dwdirection == DATADIR_GET.0 as u32 {
                let fmt = [self.make_formatetc()];
                unsafe { SHCreateStdEnumFmtEtc(&fmt) }
            } else {
                Err(E_NOTIMPL.into())
            }
        }

        fn DAdvise(
            &self,
            _pformatetc: *const FORMATETC,
            _advf: u32,
            _padvsink: Option<&IAdviseSink>,
        ) -> WinResult<u32> {
            Err(E_NOTIMPL.into())
        }

        fn DUnadvise(&self, _dwconnection: u32) -> WinResult<()> {
            Err(E_NOTIMPL.into())
        }

        fn EnumDAdvise(&self) -> WinResult<IEnumSTATDATA> {
            Err(E_NOTIMPL.into())
        }
    }

    fn build_cf_hdrop_bytes(paths: &[PathBuf]) -> Vec<u8> {
        let mut wide_chars: Vec<u16> = Vec::new();
        for path in paths {
            wide_chars.extend(OsStr::new(path).encode_wide());
            wide_chars.push(0);
        }
        wide_chars.push(0);

        let header_size = size_of::<DROPFILES>();
        let mut bytes = vec![0u8; header_size + wide_chars.len() * 2];
        let dropfiles = DROPFILES {
            pFiles: header_size as u32,
            pt: POINT { x: 0, y: 0 },
            fNC: BOOL(0),
            fWide: BOOL(1),
        };
        unsafe {
            std::ptr::copy_nonoverlapping(
                (&dropfiles as *const DROPFILES) as *const u8,
                bytes.as_mut_ptr(),
                header_size,
            );
            std::ptr::copy_nonoverlapping(
                wide_chars.as_ptr() as *const u8,
                bytes.as_mut_ptr().add(header_size),
                wide_chars.len() * 2,
            );
        }
        bytes
    }

    fn build_shell_files_data_object(paths: &[PathBuf]) -> Option<IDataObject> {
        let parent = paths.first()?.parent()?;
        if !paths.iter().all(|p| p.parent() == Some(parent)) {
            return None;
        }
        let parent_wide: Vec<u16> = OsStr::new(parent)
            .encode_wide()
            .chain(std::iter::once(0))
            .collect();
        let parent_pidl =
            PidlGuard(unsafe { ILCreateFromPathW(PCWSTR(parent_wide.as_ptr())) });
        if parent_pidl.0.is_null() {
            return None;
        }

        let mut full_pidls: Vec<PidlGuard> = Vec::with_capacity(paths.len());
        let mut child_ptrs: Vec<*const ITEMIDLIST> = Vec::with_capacity(paths.len());
        for path in paths {
            let wide: Vec<u16> = OsStr::new(path)
                .encode_wide()
                .chain(std::iter::once(0))
                .collect();
            let guard = PidlGuard(unsafe { ILCreateFromPathW(PCWSTR(wide.as_ptr())) });
            if guard.0.is_null() {
                return None;
            }
            let child = unsafe { ILFindLastID(guard.0 as *const _) };
            if child.is_null() {
                return None;
            }
            child_ptrs.push(child as *const _);
            full_pidls.push(guard);
        }

        unsafe {
            SHCreateDataObject(
                Some(parent_pidl.0 as *const _),
                Some(&child_ptrs),
                None::<&IDataObject>,
            )
            .ok()
        }
    }

    unsafe {
        let _ = ReleaseCapture();
        let ole_ok = OleInitialize(None).is_ok();
        let _ole_guard = OleInitGuard(ole_ok);

        let data_object: IDataObject = match payload {
            ShelfDragPayload::Files(paths) => build_shell_files_data_object(&paths).unwrap_or_else(
                || {
                    HGlobalDataObject {
                        cf_format: CF_HDROP.0,
                        bytes: build_cf_hdrop_bytes(&paths),
                    }
                    .into()
                },
            ),
            ShelfDragPayload::Text(text) => {
                let wide: Vec<u16> = text.encode_utf16().chain(std::iter::once(0)).collect();
                let mut bytes = Vec::with_capacity(wide.len() * 2);
                for unit in wide {
                    bytes.extend_from_slice(&unit.to_le_bytes());
                }
                HGlobalDataObject {
                    cf_format: CF_UNICODETEXT.0,
                    bytes,
                }
                .into()
            }
        };

        let allowed = DROPEFFECT(DROPEFFECT_COPY.0 | DROPEFFECT_LINK.0);
        match SHDoDragDrop(
            HWND(hwnd as *mut core::ffi::c_void),
            &data_object,
            None::<&IDropSource>,
            allowed,
        ) {
            Ok(effect) => Ok(effect.0 != 0),
            Err(e) => Err(format!("Native drag-out failed: {e}")),
        }
    }
}

#[cfg(not(windows))]
pub fn perform_native_shelf_drag(_hwnd: isize, _payload: ShelfDragPayload) -> Result<bool, String> {
    Err("Native drag-out is only supported on Windows".to_string())
}
