//! SecItem plumbing shared by the iOS and macOS keychain modules.

use core_foundation::base::{CFType, TCFType};
use core_foundation::dictionary::CFDictionary;
use core_foundation::string::{CFString, CFStringRef};
use security_framework_sys::base::{errSecItemNotFound, errSecSuccess};
use security_framework_sys::item::{
    kSecAttrAccount, kSecAttrService, kSecClass, kSecClassGenericPassword,
};
use security_framework_sys::keychain_item::SecItemDelete;

use crate::error::{AppError, AppResult};

pub(super) fn constant(value: CFStringRef) -> CFString {
    // SAFETY: Security framework constants are immortal CFStrings.
    unsafe { CFString::wrap_under_get_rule(value) }
}

/// The generic-password query for `service`, narrowed to one `account` when
/// given (the pair is the item's unique key).
pub(super) fn item_query(service: &str, account: Option<&str>) -> Vec<(CFString, CFType)> {
    // SAFETY (all `constant` calls): reading `extern static` framework keys.
    let mut query = vec![
        (
            constant(unsafe { kSecClass }),
            constant(unsafe { kSecClassGenericPassword }).into_CFType(),
        ),
        (
            constant(unsafe { kSecAttrService }),
            CFString::new(service).into_CFType(),
        ),
    ];
    if let Some(account) = account {
        query.push((
            constant(unsafe { kSecAttrAccount }),
            CFString::new(account).into_CFType(),
        ));
    }
    query
}

pub(super) fn check(status: i32) -> AppResult<()> {
    if status == errSecSuccess {
        Ok(())
    } else {
        Err(AppError::io(format!("keychain error {status}")))
    }
}

/// Delete the item if it exists, without reading its secret (so without a
/// prompt); a missing item is fine.
pub(super) fn delete(service: &str, account: &str) -> AppResult<()> {
    let query = CFDictionary::from_CFType_pairs(&item_query(service, Some(account)));
    // SAFETY: the query outlives the call.
    let status = unsafe { SecItemDelete(query.as_concrete_TypeRef()) };
    if status == errSecItemNotFound {
        return Ok(());
    }
    check(status)
}
