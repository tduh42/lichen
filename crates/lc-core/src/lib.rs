//! lichen application core (`docs/spec/protocol.md`): drives a stock MeshCore companion,
//! manages contacts, paths, handshakes, sessions, the send queue and the airtime budget, and
//! reports events to the app. IO-free; the apps (through `lc-ffi`) and `lc-cli` are runners.
//!
//! [`fakenet`] simulates a small MeshCore network (companions and repeaters, half duplex,
//! losses, collisions, duplicate filters) to test the whole stack without radios.

// Outside tests, nothing panics on what it is given (CLAUDE.md §3): no unwrap, no expect, no
// panic; an invariant is carried by the types (a match, `let … else`).
#![cfg_attr(
    not(test),
    deny(
        clippy::unwrap_used,
        clippy::expect_used,
        clippy::panic,
        clippy::todo,
        clippy::unimplemented,
        clippy::dbg_macro
    )
)]

pub mod backup;
pub mod budget;
pub mod cipher;
pub mod connecting;
pub mod content;
pub mod core;
pub mod fakenet;
pub mod group;
pub mod identity;
pub mod import;
pub mod links;
pub mod location;
pub mod mention;
pub mod mesh;
pub mod plain;
pub mod radio;
pub mod readings;
pub mod search;
mod secret;
pub mod server;
pub mod signal;
pub mod solver;
pub mod store;

pub use crate::core::{
    BlockPeriod, Config, Contact, ContactRead, Core, Error, Event, FailReason, MsgId, Outbound,
    OwnedPath, PubKey, Stage, contact_kind,
};
pub use connecting::RadioReading;
pub use content::{Announce, Content};
pub use group::{Group, GroupId, Member};
pub use lc_proto::Millis;
pub use location::{Fix, Precision, Share, SosStatus};
pub use mesh::{Hop, MeshAdd, Node, Route, RouteLeg, RouteStop, Trace, TraceStatus};
pub use plain::{Channel, ChannelId, LinkError, MeshLink, PlainChat, PlainMessage};
pub use readings::{Readings, ReadingsState};
pub use search::{Measurement, SearchInfo, TargetFix};
pub use server::{ConsoleLine, Login, Neighbour, Role, Server};
pub use signal::{Reading, SignalRating};
pub use solver::{Estimate, Heat, PathLoss};
pub use store::Chat;
