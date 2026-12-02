//! UniFFI bindings of the lichen core (`lc-core`) for the iOS and Android apps.
//!
//! The app is the runner: it passes companion frames and the time in, writes the frames
//! `poll_companion` returns to the companion (BLE or USB), calls `tick` at `next_wakeup`, and
//! reads events. Keys and ids cross the boundary as byte arrays.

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

use std::collections::{HashMap, VecDeque};
use std::path::PathBuf;
use std::sync::{Arc, Mutex, MutexGuard};

use lc_core::content::{MessageRef, REACTION_MAX, message_ref};
use lc_core::location::{self as loc, EXTRAPOLATE_MAX_S};
use lc_core::store::{self, Chat, Status, Store, StoredPosition};
use lc_core::{
    ChannelId, Config, Content, Core, Event, FailReason as CoreFail, Fix, GroupId, Outbound,
    PlainChat, Precision, PubKey, Stage,
};
use lc_proto::location::{ALT_UNKNOWN, HEADING_UNKNOWN, SPEED_UNKNOWN};
use lc_proto::search::BearingClass;

mod bridge;
mod demo;

pub use bridge::{BridgeError, LichenBridge, Offered, OnionStatus, onion_address};
pub use demo::DemoNetwork;

uniffi::setup_scaffolding!();

mod amendments;
mod api_backup;
mod api_block;
mod api_contacts;
mod api_groups;
mod api_history;
mod api_identity;
mod api_import;
mod api_location;
mod api_mesh;
mod api_plain;
mod api_radio;
mod api_radios;
mod api_replies;
mod api_requests;
mod api_runtime;
mod api_search;
mod api_send;
mod api_server;
mod chat;
mod error;
mod event;
mod handle;
mod inner;
mod link;
mod message;
mod on_event;
mod outbox;
mod position;
mod records;
mod report;
mod timers;
mod tools;
#[cfg(test)]
mod unit;
#[cfg(test)]
mod unit_mesh;

pub use api_backup::{BackupSummary, RestoredBackup};
pub use api_block::BlockedContact;
pub use api_import::ImportReport;
pub use api_mesh::{
    ChannelCode, MeshCoreAdd, MeshCoreContact, MeshCoreLink, NodeInfo, NodeKind, NodeReading,
    NodeRoute, PathHop, ReadingKind, ReadingValue, ReadingsState, RouteLeg, RouteStop,
    SignalLimits, SignalRating, SignalReading, TraceInfo, TraceLeg, TraceState,
    meshcore_contact_code, read_meshcore_contact_code, read_meshcore_link,
};
pub use api_plain::hashtag_channel_name;
pub use api_radio::{
    RadioOutcome, RadioReading, RadioSetting, RadioSettings, RadioVar, SettingOutcome, Telemetry,
};
pub use api_radios::{LinkKind, SavedRadio};
pub use api_requests::{IdentityRequest, RequestLine};
pub use api_server::{ConsoleEntry, NeighbourInfo, ServerInfo, ServerLogin, ServerStats};
pub use chat::*;
pub use error::*;
pub use event::*;
pub use handle::*;
pub(crate) use inner::*;
pub use link::{TcpAddress, link_retry_delay_ms, tcp_address};
pub use message::*;
pub use position::*;
pub use records::*;
pub use report::{ReportApp, ReportLine};
pub use tools::*;
