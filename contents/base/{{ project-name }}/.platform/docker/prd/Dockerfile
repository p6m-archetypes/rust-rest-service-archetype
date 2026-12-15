# syntax=docker/dockerfile:1
# prd/Dockerfile — the image CI publishes and the platform deploys
#
# One Dockerfile for any Cargo service, whatever its crate layout. It builds ONE binary target by
# name from the repo root, so moving, renaming or splitting crates doesn't touch this file, and it
# decides for itself where everything lands:
#   - CARGO_HOME and CARGO_TARGET_DIR are set below, so nothing depends on the base image's
#     /usr/local/cargo or on a target-dir in the repo's .cargo/config.toml.
#   - The build step checks the binary was built and copies it to /out/service. If it wasn't, the
#     step fails naming APP_BIN and listing the binaries the build did produce.
#   - The runtime stage copies /out/service and nothing else from the builder.
# Lines a team may need to change are marked `CHANGE:`. local/ and prd/ differ only in line 2.

# ── Builder: compile the binary and stage it at /out/service ─────────────────────────────────────
# CHANGE: the Rust toolchain. Keep its Debian release (bookworm) the same as the runtime stage's:
# a binary built against a newer glibc than the runtime has fails at start, not at build.
FROM rust:1-bookworm AS builder
# CHANGE: the binary target to ship, i.e. a `[[bin]] name` (or the package name, for a package
# whose binary is src/main.rs). It can live in any workspace member.
ARG APP_BIN={{ project-name }}
ENV CARGO_HOME=/cargo \
    CARGO_TARGET_DIR=/build/target
# CHANGE: system packages the build needs, e.g. protobuf-compiler for prost/tonic build scripts,
# or pkg-config and libssl-dev for openssl-sys.
# RUN apt-get update && apt-get install -y --no-install-recommends protobuf-compiler \
#     && rm -rf /var/lib/apt/lists/*
WORKDIR /src
COPY . .
# BuildKit cache mounts keep the cargo registry and build artifacts across image builds, so only
# changed crates recompile. Cache mounts aren't part of the image, so the binary is checked and
# copied to /out in the same step.
RUN --mount=type=cache,target=/cargo/registry,sharing=locked \
    --mount=type=cache,target=/cargo/git,sharing=locked \
    --mount=type=cache,target=/build/target,sharing=locked \
    cargo build --release --workspace --bin "$APP_BIN" \
    && bin="" \
    && for c in "$CARGO_TARGET_DIR/release/$APP_BIN" "$CARGO_TARGET_DIR"/*/release/"$APP_BIN"; do \
         if [ -f "$c" ] && [ -x "$c" ]; then bin="$c"; break; fi; \
       done \
    && if [ -z "$bin" ]; then \
         echo "p6m: release binaries the build produced: $(find "$CARGO_TARGET_DIR" -maxdepth 3 -type f -perm -u+x -path '*/release/*' ! -path '*/deps/*' ! -path '*/examples/*' | tr '\n' ' ')" >&2; \
         echo "p6m: APP_BIN '$APP_BIN' was not built into $CARGO_TARGET_DIR." >&2; \
         exit 1; \
       fi \
    && mkdir -p /out \
    && cp "$bin" /out/service

# ── Runtime: the binary on a slim base, run as a non-root user ───────────────────────────────────
# CHANGE: keep on the builder's Debian release.
FROM debian:bookworm-slim
# CHANGE: shared libraries the binary loads at runtime, e.g. libssl3 for openssl-sys.
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates \
    && rm -rf /var/lib/apt/lists/*
RUN useradd --system --no-create-home --shell /sbin/nologin appuser
WORKDIR /app
COPY --from=builder /out/service /app/service
USER appuser
# CHANGE: the ports the service listens on (traffic, then /health and /metrics).
EXPOSE {{ service_port }}
EXPOSE {{ management_port }}
ENTRYPOINT ["/app/service"]
