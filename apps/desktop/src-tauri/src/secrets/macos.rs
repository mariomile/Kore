//! macOS keychain items owned by the signed app, so updates never re-prompt.
//!
//! The login keychain guards each item with an ACL fixed when the item is
//! created: it trusts the app that created it. `keyring` rewrites an existing
//! item in place, so the ACL never changes after that first write. Keys first
//! saved by the old ad-hoc signed builds therefore stay bound to a code hash
//! no current build has, and macOS asks for the login password whenever Kore
//! reads them ("Always Allow" doesn't hold across the identity change).
//!
//! The fix is to re-file every key once from the Developer ID signed app:
//! delete the item and add it again, so the new ACL trusts Kore's designated
//! requirement (bundle id + Team ID), which every future update shares. Items
//! filed this way carry [`OWNED_MARKER`] as their comment; anything without it
//! is re-filed right after its next successful read. Reading attributes never
//! prompts, only reading the secret does.

use std::ptr;

use core_foundation::base::{CFType, CFTypeRef, TCFType};
use core_foundation::boolean::CFBoolean;
use core_foundation::data::CFData;
use core_foundation::dictionary::{CFDictionary, CFDictionaryRef};
use core_foundation::string::CFString;
use security_framework_sys::base::errSecItemNotFound;
use security_framework_sys::item::{
    kSecAttrComment, kSecAttrLabel, kSecReturnAttributes, kSecValueData,
};
use security_framework_sys::keychain_item::{SecItemAdd, SecItemCopyMatching};

pub(super) use super::apple::delete;
use super::apple::{check, constant, item_query};
use crate::error::AppResult;

/// Comment on every item this module filed. Bump the version to make every
/// install re-file its keys once more.
const OWNED_MARKER: &str = "kore:owned-v1";

/// Store `value` under `service`/`account` as a fresh item owned by this app:
/// any existing item (and its stale ACL) is deleted first.
pub(super) fn write(service: &str, account: &str, value: &str) -> AppResult<()> {
    delete(service, account)?;
    let mut attributes = item_query(service, Some(account));
    // SAFETY (all `constant` calls): reading `extern static` framework keys.
    attributes.extend([
        (
            constant(unsafe { kSecValueData }),
            CFData::from_buffer(value.as_bytes()).into_CFType(),
        ),
        // The name Keychain Access shows, as keyring's items had.
        (
            constant(unsafe { kSecAttrLabel }),
            CFString::new(service).into_CFType(),
        ),
        (
            constant(unsafe { kSecAttrComment }),
            CFString::new(OWNED_MARKER).into_CFType(),
        ),
    ]);
    let attributes = CFDictionary::from_CFType_pairs(&attributes);
    // SAFETY: the dictionary outlives the call; no result is requested.
    check(unsafe { SecItemAdd(attributes.as_concrete_TypeRef(), ptr::null_mut()) })
}

/// Re-file `value` (just read from `service`/`account`) unless this app
/// already owns the item. Best effort: a failure leaves the old item in place
/// and is retried after the next read.
pub(super) fn adopt(service: &str, account: &str, value: &str) {
    match is_owned(service, account) {
        Ok(true) => {}
        Ok(false) => {
            if let Err(err) = write(service, account, value) {
                tracing::warn!("keychain: could not re-file {service}/{account}: {err:?}");
            }
        }
        Err(err) => tracing::warn!("keychain: could not inspect {service}/{account}: {err:?}"),
    }
}

/// Whether the item carries [`OWNED_MARKER`]. Reads attributes only, so it
/// never triggers a keychain prompt. A missing item counts as owned: there is
/// nothing to re-file.
fn is_owned(service: &str, account: &str) -> AppResult<bool> {
    let mut query = item_query(service, Some(account));
    // SAFETY: reading an `extern static` framework key.
    query.push((
        constant(unsafe { kSecReturnAttributes }),
        CFBoolean::true_value().into_CFType(),
    ));
    let query = CFDictionary::from_CFType_pairs(&query);
    let mut result: CFTypeRef = ptr::null();
    // SAFETY: the query outlives the call; `result` is an out-pointer that
    // receives an owned reference on success.
    let status = unsafe { SecItemCopyMatching(query.as_concrete_TypeRef(), &mut result) };
    if status == errSecItemNotFound {
        return Ok(true);
    }
    check(status)?;
    // SAFETY: on success with kSecReturnAttributes (and the default match
    // limit of one) the result is a CFDictionary of attributes we own.
    let attributes: CFDictionary<CFString, CFType> =
        unsafe { CFDictionary::wrap_under_create_rule(result as CFDictionaryRef) };
    // SAFETY: reading an `extern static` framework key.
    let comment = attributes
        .find(constant(unsafe { kSecAttrComment }))
        .and_then(|value| value.downcast::<CFString>())
        .map(|comment| comment.to_string());
    Ok(is_marker(comment.as_deref()))
}

fn is_marker(comment: Option<&str>) -> bool {
    comment == Some(OWNED_MARKER)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_the_current_marker_counts_as_owned() {
        assert!(is_marker(Some(OWNED_MARKER)));
        assert!(!is_marker(None));
        assert!(!is_marker(Some("")));
        assert!(!is_marker(Some("kore:owned-v0")));
    }
}
