//! flutter_rust_bridge layer over [`sabi_cashu`]. All FFI-facing items live
//! in [`api`]; `frb_generated.rs` is produced by `flutter_rust_bridge_codegen
//! generate` (run from the repo root) and committed.
pub mod api;
mod frb_generated;
