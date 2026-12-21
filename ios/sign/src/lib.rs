//! C interface for signing Waypoint Go on the iPhone. See waypoint_sign.h.
//!
//! Every function blocks until it is done and returns NULL on success, or an error message
//! that the caller frees with `ws_string_free`.

use std::ffi::{CStr, CString, c_char, c_void};
use std::path::{Path, PathBuf};
use std::ptr::null_mut;

use plume_core::auth::{Account, TwoFactorAction, TwoFactorRequest};
use plume_core::developer::DeveloperSession;
use plume_core::{AnisetteConfiguration, CertificateIdentity};
use plume_store::AccountStore;
use plume_utils::{Package, Signer, SignerMode, SignerOptions};

unsafe extern "C" {
    fn free(pointer: *mut c_void);
}

type CodeCallback = Option<extern "C" fn(context: *mut c_void) -> *mut c_char>;

struct Context(*mut c_void);
unsafe impl Send for Context {}
unsafe impl Sync for Context {}

fn text(pointer: *const c_char) -> Result<String, String> {
    if pointer.is_null() {
        return Err("missing argument".into());
    }
    unsafe { CStr::from_ptr(pointer) }
        .to_str()
        .map(str::to_string)
        .map_err(|_| "invalid text".to_string())
}

fn answer(result: Result<(), String>) -> *mut c_char {
    match result {
        Ok(()) => null_mut(),
        Err(message) => CString::new(message.replace('\0', " ")).unwrap_or_default().into_raw(),
    }
}

fn run<F: Future<Output = Result<(), String>>>(work: F) -> Result<(), String> {
    let _ = rustls::crypto::ring::default_provider().install_default();
    tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
        .map_err(|e| e.to_string())?
        .block_on(work)
}

fn accounts_path(dir: &Path) -> Option<PathBuf> {
    Some(dir.join("accounts.json"))
}

fn anisette(dir: &Path) -> AnisetteConfiguration {
    AnisetteConfiguration::default().set_configuration_path(dir.to_path_buf())
}

/// Signs in with an Apple ID and saves the session in `data_dir`. `code` is called, from
/// another thread, when Apple asks for a two-factor code; it returns a string made with
/// strdup (freed here), or NULL to give up.
#[unsafe(no_mangle)]
pub extern "C" fn ws_login(
    data_dir: *const c_char,
    email: *const c_char,
    password: *const c_char,
    code: CodeCallback,
    context: *mut c_void,
) -> *mut c_char {
    let context = Context(context);
    answer((|| {
        let dir = PathBuf::from(text(data_dir)?);
        let email = text(email)?;
        let password = text(password)?;
        std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
        run(async move {
            let credentials = || -> Result<(String, String), String> { Ok((email.clone(), password.clone())) };
            let two_factor = |request: TwoFactorRequest| -> Result<TwoFactorAction, String> {
                let callback = code.ok_or("Apple asked for a code")?;
                let raw = callback(context.0);
                if raw.is_null() {
                    return Err("Sign-in was cancelled".into());
                }
                let entered = unsafe { CStr::from_ptr(raw) }.to_string_lossy().trim().to_string();
                unsafe { free(raw.cast()) };
                // "sms" asks Apple to text the code to the first trusted phone number instead.
                if entered.eq_ignore_ascii_case("sms") {
                    return match request.trusted_phone_numbers.first() {
                        Some(phone) => Ok(TwoFactorAction::SendSms(phone.id)),
                        None => Err("This Apple ID has no trusted phone number to text".into()),
                    };
                }
                Ok(TwoFactorAction::SubmitCode(entered))
            };
            let account = Account::login(credentials, two_factor, anisette(&dir))
                .await
                .map_err(|e| format!("Apple sign-in failed: {e}"))?;
            let mut store = AccountStore::load(&accounts_path(&dir)).await.map_err(|e| e.to_string())?;
            store
                .accounts_add_from_session(email.clone(), account)
                .await
                .map_err(|e| e.to_string())?;
            Ok(())
        })
    })())
}

/// The Apple ID signed in in `data_dir`, or NULL. Free with `ws_string_free`.
#[unsafe(no_mangle)]
pub extern "C" fn ws_account(data_dir: *const c_char) -> *mut c_char {
    let Ok(dir) = text(data_dir) else { return null_mut() };
    let mut found = None;
    let _ = run(async {
        let store = AccountStore::load(&accounts_path(Path::new(&dir))).await.map_err(|e| e.to_string())?;
        found = store.selected_account().map(|a| a.email().clone());
        Ok(())
    });
    found.and_then(|email| CString::new(email).ok()).map_or(null_mut(), CString::into_raw)
}

/// Forgets the Apple ID signed in in `data_dir`.
#[unsafe(no_mangle)]
pub extern "C" fn ws_logout(data_dir: *const c_char) -> *mut c_char {
    answer((|| {
        let dir = PathBuf::from(text(data_dir)?);
        run(async move {
            let mut store = AccountStore::load(&accounts_path(&dir)).await.map_err(|e| e.to_string())?;
            if let Some(email) = store.selected_account().map(|a| a.email().clone()) {
                store.accounts_remove(&email).await.map_err(|e| e.to_string())?;
            }
            Ok(())
        })
    })())
}

/// Signs the app in `ipa` with the saved Apple ID, the way Waypoint on the Mac does
/// (registering this iPhone and the app ID if needed), and writes the result to `output`.
#[unsafe(no_mangle)]
pub extern "C" fn ws_sign(
    data_dir: *const c_char,
    ipa: *const c_char,
    output: *const c_char,
    udid: *const c_char,
    device_name: *const c_char,
) -> *mut c_char {
    answer((|| {
        let dir = PathBuf::from(text(data_dir)?);
        let ipa = PathBuf::from(text(ipa)?);
        let output = PathBuf::from(text(output)?);
        let udid = text(udid)?;
        let device_name = text(device_name)?;
        run(async move {
            let store = AccountStore::load(&accounts_path(&dir)).await.map_err(|e| e.to_string())?;
            let account = store
                .selected_account()
                .ok_or("Sign in with your Apple ID first")?
                .clone();
            let session = DeveloperSession::new(
                account.adsid().clone(),
                account.xcode_gs_token().clone(),
                anisette(&dir),
            )
            .await
            .map_err(|e| format!("Your Apple ID session expired, sign in again ({e})"))?;
            let teams = session.qh_list_teams().await.map_err(|e| e.to_string())?.teams;
            let team = teams.first().ok_or("This Apple ID has no developer team")?.team_id.clone();

            let identity = CertificateIdentity::new_with_session(&session, dir.clone(), None, &team, false, None)
                .await
                .map_err(|e| format!("Getting a signing certificate failed: {e}"))?;
            let options = SignerOptions { mode: SignerMode::Pem, ..Default::default() };
            let mut signer = Signer::new(Some(identity), options);

            let package = Package::new(ipa).map_err(|e| e.to_string())?;
            let bundle = package.get_package_bundle().map_err(|e| e.to_string())?;
            signer.modify_bundle(&bundle, &Some(team.clone())).await.map_err(|e| e.to_string())?;
            session
                .qh_ensure_device(&team, &device_name, &udid)
                .await
                .map_err(|e| format!("Registering this iPhone failed: {e}"))?;
            signer
                .register_bundle(&bundle, &session, &team, false)
                .await
                .map_err(|e| format!("Registering the app failed: {e}"))?;
            signer.sign_bundle(&bundle).await.map_err(|e| format!("Signing failed: {e}"))?;
            let signed = package
                .get_archive_based_on_path(bundle.bundle_dir())
                .map_err(|e| e.to_string())?;
            std::fs::copy(&signed, &output).map_err(|e| e.to_string())?;
            package.remove_package_stage();
            Ok(())
        })
    })())
}

#[unsafe(no_mangle)]
pub extern "C" fn ws_string_free(text: *mut c_char) {
    if !text.is_null() {
        drop(unsafe { CString::from_raw(text) });
    }
}
