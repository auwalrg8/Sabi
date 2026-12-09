#!/bin/sh
# Rust targets cargokit needs to build rust/sabi_cashu_ffi for iOS:
# device (arm64), Apple Silicon simulator, Intel simulator.
# Run once on the Mac before `cd ios && pod install` / `flutter build ios`.
set -e
if ! command -v rustup >/dev/null 2>&1; then
  echo "rustup not found. Install it from https://rustup.rs (cargokit needs rustup, not a distro rustc)." >&2
  exit 1
fi
rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios
rustup target list --installed | grep -E 'apple-ios' || true
