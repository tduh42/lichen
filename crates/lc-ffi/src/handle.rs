//! The object the apps hold.

use super::*;

/// Store setting: the TX power to restore (one i8), while a search's POWER holds it.
pub(crate) const TX_POWER_RESTORE: &str = "tx_power_restore";

/// The lichen core with its storage, shared between threads.
#[derive(uniffi::Object)]
pub struct LichenCore {
    pub(crate) inner: Mutex<Inner>,
}

impl std::fmt::Debug for LichenCore {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("LichenCore")
    }
}

impl LichenCore {
    pub(crate) fn lock(&self) -> MutexGuard<'_, Inner> {
        locked(&self.inner)
    }
}

/// A mutex's guard, also when a thread panicked holding it (CLAUDE.md §3). The panic already
/// reached the app as an error (UniFFI catches it); what the lock guards stays usable: the
/// store is transactional, the core's state is what it reported, the demo's is a script. So
/// the app goes on, rather than failing every later call until it is killed.
pub(crate) fn locked<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(std::sync::PoisonError::into_inner)
}
