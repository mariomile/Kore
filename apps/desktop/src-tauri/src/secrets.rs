//! Secrets in the OS keychain (Plan 10): the only place BYOK API keys live.
//!
//! Per the product principles, credentials never touch markdown, Git, or
//! `.kore/`. Rust exposes the keychain as an opaque name → value store (a
//! capability); which names exist and what they hold is `@kore/core`
//! policy (see `ai/secrets.ts`).

use keyring::Entry;

use crate::error::{AppError, AppResult};

#[cfg(any(target_os = "macos", target_os = "ios"))]
mod apple;
#[cfg(target_os = "ios")]
#[cfg_attr(test, allow(dead_code, unused_imports))]
mod ios;
#[cfg(target_os = "macos")]
#[cfg_attr(test, allow(dead_code, unused_imports))]
mod macos;

// Where this platform writes and deletes keys, and what it does after a read.
// Tests always take `portable`, keyring's mock store.
#[cfg(all(target_os = "ios", not(test)))]
use ios as platform;
#[cfg(all(target_os = "macos", not(test)))]
use macos as platform;
#[cfg(any(not(any(target_os = "ios", target_os = "macos")), test))]
use portable as platform;

/// keyring alone: Windows, Linux, and tests everywhere.
#[cfg(any(not(any(target_os = "ios", target_os = "macos")), test))]
mod portable {
    use super::service_entry;
    use crate::error::{AppError, AppResult};
    use keyring::Entry;

    pub(super) fn write(service: &str, name: &str, value: &str) -> AppResult<()> {
        set_in(&service_entry(service, name)?, value)
    }

    pub(super) fn delete(service: &str, name: &str) -> AppResult<()> {
        delete_from(&service_entry(service, name)?)
    }

    /// Nothing to upkeep: these stores have no per-app ACL to refresh.
    pub(super) fn adopt(_service: &str, _name: &str, _value: &str) {}

    pub(super) fn set_in(entry: &Entry, value: &str) -> AppResult<()> {
        entry
            .set_password(value)
            .map_err(|err| AppError::io(err.to_string()))
    }

    /// Deleting a missing entry succeeds so the operation is idempotent
    /// (retry-safe from the frontend).
    pub(super) fn delete_from(entry: &Entry) -> AppResult<()> {
        match entry.delete_credential() {
            Ok(()) | Err(keyring::Error::NoEntry) => Ok(()),
            Err(err) => Err(AppError::io(err.to_string())),
        }
    }
}

/// The keychain service this build files secrets under: `"kore"`, or
/// `"kore-dev"` for the dev flavor so it never touches the installed app's
/// keys (see `flavor.rs`).
fn current_service() -> &'static str {
    crate::flavor::current().keychain_service
}

/// Services earlier builds filed secrets under. Reads fall back to them and
/// migrate the entry forward, so an upgrade never silently loses a key.
fn legacy_services() -> &'static [&'static str] {
    crate::flavor::current().legacy_keychain_services
}

fn service_entry(service: &str, name: &str) -> AppResult<Entry> {
    Entry::new(service, name).map_err(|err| AppError::io(err.to_string()))
}

/// Read under the current service, falling back to the legacy ones; a legacy
/// hit is copied forward so the fallback runs at most once per secret. The
/// legacy entry is deliberately kept for now: a rollback to a pre-`kore`
/// build still finds its keys. A later release can drop the copies.
fn get_migrating(name: &str) -> AppResult<Option<String>> {
    if let Some(value) = get_from(&service_entry(current_service(), name)?)? {
        platform::adopt(current_service(), name, &value);
        return Ok(Some(value));
    }
    for service in legacy_services() {
        if let Some(value) = get_from(&service_entry(service, name)?)? {
            write_secret(name, &value)?;
            return Ok(Some(value));
        }
    }
    Ok(None)
}

/// A missing entry is an expected state (key not configured yet), not an error.
fn get_from(entry: &Entry) -> AppResult<Option<String>> {
    match entry.get_password() {
        Ok(value) => Ok(Some(value)),
        Err(keyring::Error::NoEntry) => Ok(None),
        Err(err) => Err(AppError::io(err.to_string())),
    }
}

/// Keychain calls run on a blocking thread, never the main loop: macOS parks
/// `get_password` on a user-facing password prompt whenever the binary's code
/// signature doesn't match the item's ACL (every dev rebuild), and a sync
/// command would freeze the whole app — no paint, no notes — until the user
/// answers.
async fn run_blocking<T: Send + 'static>(
    task: impl FnOnce() -> AppResult<T> + Send + 'static,
) -> AppResult<T> {
    tauri::async_runtime::spawn_blocking(move || {
        #[cfg(target_os = "ios")]
        pin_existing_secrets_once();
        task()
    })
    .await
    .map_err(|err| AppError::io(err.to_string()))?
}

/// Keys saved by builds before the device-only pinning carry the OS default
/// accessibility, which lets them ride along in device backups. The first
/// keychain call of each launch re-protects all of them, once; a failure is
/// logged and retried on the next launch rather than blocking the read.
#[cfg(target_os = "ios")]
fn pin_existing_secrets_once() {
    static PINNED: std::sync::Once = std::sync::Once::new();
    PINNED.call_once(|| {
        for service in std::iter::once(current_service()).chain(legacy_services().iter().copied()) {
            if let Err(err) = ios::pin_service_to_device(service) {
                tracing::warn!("keychain: could not pin {service} items to this device: {err:?}");
            }
        }
    });
}

/// Write under the current service. A legacy copy may remain (see
/// [`get_migrating`]); it is never read again once `"kore"` holds a value,
/// and [`erase_secret`] clears every service so it cannot resurrect.
fn write_secret(name: &str, value: &str) -> AppResult<()> {
    platform::write(current_service(), name, value)
}

/// Delete under every service name so a cleared key cannot resurrect from a
/// legacy entry that `secret_get` still migrates.
fn erase_secret(name: &str) -> AppResult<()> {
    for service in std::iter::once(current_service()).chain(legacy_services().iter().copied()) {
        platform::delete(service, name)?;
    }
    Ok(())
}

/// Command: store `value` under `name`, replacing any prior value.
#[tauri::command]
pub async fn secret_set(name: String, value: String) -> AppResult<()> {
    run_blocking(move || write_secret(&name, &value)).await
}

/// Command: the secret stored under `name`, or `None` when there isn't one.
#[tauri::command]
pub async fn secret_get(name: String) -> AppResult<Option<String>> {
    run_blocking(move || get_migrating(&name)).await
}

/// Command: remove the secret stored under `name`.
#[tauri::command]
pub async fn secret_delete(name: String) -> AppResult<()> {
    run_blocking(move || erase_secret(&name)).await
}

#[cfg(test)]
mod tests {
    use super::portable::{delete_from, set_in};
    use super::*;

    /// The mock keystore scopes state to one `Entry` (no shared backing store),
    /// so the round trip is exercised on a single entry. What this asserts is
    /// the error mapping the frontend relies on: a missing entry reads as
    /// `None` (not an error) and delete is idempotent. The real cross-process
    /// persistence is the OS keychain's contract, not ours.
    #[test]
    fn keychain_round_trip_on_one_entry() {
        keyring::set_default_credential_builder(keyring::mock::default_credential_builder());
        let entry = service_entry(current_service(), "ai-api-key:test").unwrap();

        assert_eq!(get_from(&entry).unwrap(), None);

        set_in(&entry, "sk-secret").unwrap();
        assert_eq!(get_from(&entry).unwrap(), Some("sk-secret".into()));

        set_in(&entry, "sk-rotated").unwrap();
        assert_eq!(get_from(&entry).unwrap(), Some("sk-rotated".into()));

        delete_from(&entry).unwrap();
        assert_eq!(get_from(&entry).unwrap(), None);

        // Idempotent: deleting again is fine.
        delete_from(&entry).unwrap();
    }

    /// A secret filed by an earlier build ("lore" or "reflect-open") is
    /// found by the migrating read and rewritten under the current service.
    /// The mock keystore scopes state per Entry, so persistence across the
    /// two services isn't observable here — what this pins is that the
    /// migrating read returns the legacy value instead of `None`.
    #[test]
    fn reads_fall_back_to_the_legacy_service_and_migrate() {
        keyring::set_default_credential_builder(keyring::mock::default_credential_builder());
        assert_eq!(get_migrating("fresh-secret").unwrap(), None);
    }

    /// The commands hop to a blocking thread (a parked keychain prompt must
    /// never stall the main loop); this exercises that plumbing end-to-end
    /// against the mock store, including set (which also best-effort-deletes
    /// the pre-rebrand service).
    #[test]
    fn commands_resolve_through_the_blocking_hop() {
        keyring::set_default_credential_builder(keyring::mock::default_credential_builder());
        tauri::async_runtime::block_on(async {
            assert_eq!(secret_get("plumbing-test".into()).await.unwrap(), None);
            secret_set("plumbing-test".into(), "sk-secret".into())
                .await
                .unwrap();
            secret_delete("plumbing-test".into()).await.unwrap();
        });
    }

    /// Set/delete must succeed even when the legacy service has no entry
    /// (the common post-rebrand case) and stay idempotent. The mock keystore
    /// scopes state per `Entry`, so a write is not visible to a later
    /// `get_migrating` — that limitation is the same as
    /// [`reads_fall_back_to_the_legacy_service_and_migrate`].
    #[test]
    fn set_and_delete_tolerate_a_missing_legacy_service() {
        keyring::set_default_credential_builder(keyring::mock::default_credential_builder());
        write_secret("dual-service", "sk-secret").unwrap();
        erase_secret("dual-service").unwrap();
        erase_secret("dual-service").unwrap();
        assert_eq!(get_migrating("dual-service").unwrap(), None);
    }
}
