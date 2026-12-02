//! Media over LoRa (protocol.md §13, ADR-0012): voice in Codec2, images as AVIF thumbnails.
//!
//! Pure functions, no IO: PCM samples and RGBA pixels in, bytes out (and back for voice; the
//! systems decode AVIF themselves).

// Outside tests, nothing panics on what it is given (CLAUDE.md §3): no unwrap, no panic; an
// `expect` only for an invariant, its message saying which.
#![cfg_attr(
    not(test),
    deny(
        clippy::unwrap_used,
        clippy::panic,
        clippy::todo,
        clippy::unimplemented,
        clippy::dbg_macro
    )
)]

mod codec2_c;
pub mod image;
pub mod voice;
