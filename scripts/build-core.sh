#!/bin/sh
# Builds the Rust core as build/lib/libgear.a (and macgear-cli).
#   scripts/build-core.sh              this Mac's architecture
#   PROFILE=quick scripts/build-core.sh  the same, in seconds, and a little slower to run
#   UNIVERSAL=1 scripts/build-core.sh  Apple silicon and Intel
set -e
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=26.0
mkdir -p build/lib build/bin
if [ -n "$UNIVERSAL" ]; then
    for t in aarch64-apple-darwin x86_64-apple-darwin; do cargo build --release --target $t -p gear-ffi -p macgear-cli; done
    lipo -create target/aarch64-apple-darwin/release/libgear.a target/x86_64-apple-darwin/release/libgear.a -output build/lib/libgear.new
    lipo -create target/aarch64-apple-darwin/release/macgear-cli target/x86_64-apple-darwin/release/macgear-cli -output build/bin/macgear-cli
else
    PROFILE=${PROFILE:-release}
    cargo build --profile "$PROFILE" -p gear-ffi -p macgear-cli
    cp "target/$PROFILE/libgear.a" build/lib/libgear.new
    cp "target/$PROFILE/macgear-cli" build/bin/
fi
# SwiftPM doesn't notice when a library it links changes, so make it link again.
if cmp -s build/lib/libgear.new build/lib/libgear.a; then
    rm build/lib/libgear.new
else
    mv build/lib/libgear.new build/lib/libgear.a
    rm -f .build/out/Products/*/MacGear .build/out/Products/*/macgear-mcp
    rm -rf .build/out/Products/*/*.xctest
fi
