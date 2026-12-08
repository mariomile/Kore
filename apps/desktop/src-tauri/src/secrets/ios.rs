//! iOS Keychain writes that never leave this iPhone.
//!
//! The `keyring` crate's iOS backend writes generic passwords with no
//! accessibility attribute, so the OS default (`WhenUnlocked`) applies and
//! the item travels inside encrypted device backups and onto a restored
//! device. Kore's keys are pinned to `WhenUnlockedThisDeviceOnly` instead:
//! readable only while this iPhone is unlocked, never in a backup, never on
//! another device. Reads still go through `keyring`, and deletes through the
//! shared query: both match on class + service + account, whatever the
//! accessibility.

use std::ptr;

use core_foundation::base::{CFType, TCFType};
use core_foundation::data::CFData;
use core_foundation::dictionary::CFDictionary;
use core_foundation::string::{CFString, CFStringRef};
use security_framework_sys::access_control::kSecAttrAccessibleWhenUnlockedThisDeviceOnly;
use security_framework_sys::base::errSecItemNotFound;
use security_framework_sys::item::kSecValueData;
use security_framework_sys::keychain_item::{SecItemAdd, SecItemUpdate};

pub(super) use super::apple::delete;
use super::apple::{check, constant, item_query};
use crate::error::AppResult;

// security-framework-sys declares the accessibility values but not the
// attribute key itself.
#[link(name = "Security", kind = "framework")]
extern "C" {
    static kSecAttrAccessible: CFStringRef;
}

fn this_device_only() -> (CFString, CFType) {
    (
        constant(unsafe { kSecAttrAccessible }),
        constant(unsafe { kSecAttrAccessibleWhenUnlockedThisDeviceOnly }).into_CFType(),
    )
}

/// Store `value` under `service`/`account`, pinned to this device. An
/// existing item is updated in place (value and accessibility together), so
/// a key saved by an older build is re-protected the next time it is written.
pub(super) fn write(service: &str, account: &str, value: &str) -> AppResult<()> {
    let value_data = (
        constant(unsafe { kSecValueData }),
        CFData::from_buffer(value.as_bytes()).into_CFType(),
    );
    let query = CFDictionary::from_CFType_pairs(&item_query(service, Some(account)));
    let changes = CFDictionary::from_CFType_pairs(&[value_data.clone(), this_device_only()]);
    // SAFETY: both dictionaries outlive the call.
    let status =
        unsafe { SecItemUpdate(query.as_concrete_TypeRef(), changes.as_concrete_TypeRef()) };
    if status != errSecItemNotFound {
        return check(status);
    }
    let mut attributes = item_query(service, Some(account));
    attributes.push(value_data);
    attributes.push(this_device_only());
    let attributes = CFDictionary::from_CFType_pairs(&attributes);
    // SAFETY: the dictionary outlives the call; no result is requested.
    check(unsafe { SecItemAdd(attributes.as_concrete_TypeRef(), ptr::null_mut()) })
}

/// Re-protect every item already filed under `service` (keys saved before
/// this build, with the backup-eligible default). Nothing to update is fine.
pub(super) fn pin_service_to_device(service: &str) -> AppResult<()> {
    let query = CFDictionary::from_CFType_pairs(&item_query(service, None));
    let changes = CFDictionary::from_CFType_pairs(&[this_device_only()]);
    // SAFETY: both dictionaries outlive the call.
    let status =
        unsafe { SecItemUpdate(query.as_concrete_TypeRef(), changes.as_concrete_TypeRef()) };
    if status == errSecItemNotFound {
        return Ok(());
    }
    check(status)
}

/// No per-app ACL on iOS: nothing to refresh after a read.
pub(super) fn adopt(_service: &str, _account: &str, _value: &str) {}
