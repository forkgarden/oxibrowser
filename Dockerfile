# Build stage
FROM rust:1.96-bookworm AS builder

# Native toolchain required by the BoringSSL (btls-sys) and Blitz/vello_cpu
# stacks: a C/C++ compiler, cmake (BoringSSL is a CMake project), libclang
# (btls-sys generates its FFI bindings with bindgen at build time), and the
# fontconfig/freetype/expat development headers.
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    cmake \
    clang \
    libclang-dev \
    pkg-config \
    libfontconfig1-dev \
    libfreetype-dev \
    libexpat1-dev \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /usr/src/oxibrowser

# Cache dependencies — copy only manifests first. Every workspace member must
# be present or Cargo refuses to load the virtual workspace.
COPY Cargo.toml Cargo.lock ./
COPY crates/oxibrowser/Cargo.toml crates/oxibrowser/Cargo.toml
COPY crates/oxibrowser-core/Cargo.toml crates/oxibrowser-core/Cargo.toml
COPY crates/oxibrowser-cdp/Cargo.toml crates/oxibrowser-cdp/Cargo.toml
COPY crates/oxibrowser-credentials/Cargo.toml crates/oxibrowser-credentials/Cargo.toml
COPY crates/oxibrowser-render/Cargo.toml crates/oxibrowser-render/Cargo.toml

# Create dummy source files to cache deps
RUN mkdir -p crates/oxibrowser/src && echo "fn main() {}" > crates/oxibrowser/src/main.rs \
    && mkdir -p crates/oxibrowser-core/src && touch crates/oxibrowser-core/src/lib.rs \
    && mkdir -p crates/oxibrowser-cdp/src && touch crates/oxibrowser-cdp/src/lib.rs \
    && mkdir -p crates/oxibrowser-credentials/src && touch crates/oxibrowser-credentials/src/lib.rs \
    && mkdir -p crates/oxibrowser-render/src && touch crates/oxibrowser-render/src/lib.rs

# --features browser is required: [[bin]] required-features gates the binary
RUN cargo build --locked --release --features browser -p oxibrowser 2>/dev/null || true

# Copy real source and build. `touch` busts the mtimes the dependency-cache
# stage recorded, otherwise Cargo reuses the dummy artifacts.
COPY . .
RUN find crates -name '*.rs' -exec touch {} + \
    && cargo build --locked --release --features browser -p oxibrowser --bin oxibrowser

# Runtime stage
FROM debian:bookworm-slim

# Runtime shared libraries + fonts used by the Blitz / fontconfig stack.
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates \
    libfontconfig1 \
    libfreetype6 \
    libexpat1 \
    fonts-dejavu-core \
    && rm -rf /var/lib/apt/lists/*

COPY --from=builder /usr/src/oxibrowser/target/release/oxibrowser /usr/local/bin/oxibrowser

RUN useradd --create-home --uid 10001 --shell /usr/sbin/nologin oxi

USER oxi

# Default CDP port. `--host 0.0.0.0` makes the listener reachable through the
# container's port mapping; pass `--auth-token` to require authentication.
EXPOSE 9222

ENTRYPOINT ["oxibrowser"]
CMD ["serve", "--host", "0.0.0.0"]
