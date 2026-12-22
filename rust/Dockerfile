# syntax=docker/dockerfile:1
# The app for the browser, on Fedora 45. Usually built and started by compose.yaml.

FROM docker.io/library/fedora:45 AS build
RUN --mount=type=cache,target=/var/cache/libdnf5 \
    dnf install -y --setopt=install_weak_deps=False --setopt=keepcache=True \
        cargo rust rust-std-static-wasm32-unknown-unknown gcc lld
WORKDIR /build
COPY . .
ENV CARGO_TARGET_DIR=/cache/target
# The caches keep the compiled libraries for the next build. Cargo goes by dates, and a source file
# can be older than the last build and still be different, so our own code always counts as new.
RUN --mount=type=cache,target=/root/.cargo/registry \
    --mount=type=cache,target=/cache/target \
    find crates xtask -type f -exec touch {} + \
    && cargo xtask ui \
    && cargo build --release --locked --package cli \
    && cp /cache/target/release/ppp /usr/local/bin/


FROM docker.io/library/fedora:45
# Tesseract reads scanned pages. For another language, add its "tesseract-langpack-…".
RUN --mount=type=cache,target=/var/cache/libdnf5 \
    dnf install -y --setopt=install_weak_deps=False --setopt=keepcache=True \
        tesseract tesseract-langpack-eng tesseract-langpack-deu

# A new volume takes over the permissions of the folder it covers. Compose runs the app as the
# owner of the documents, whoever that is, so any user must be able to write here.
RUN install --directory --mode=1777 /data /documents

COPY --from=build /usr/local/bin/ppp /usr/local/bin/

# Inside a container, "localhost" would be out of reach for the port that Docker publishes.
ENV PREVIEWPLUSPLUS_ADDRESS=0.0.0.0 \
    PREVIEWPLUSPLUS_PORT=8080 \
    PREVIEWPLUSPLUS_DOCUMENTS=/documents \
    PREVIEWPLUSPLUS_DATA=/data
EXPOSE 8080
USER 1000:1000
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --start-interval=1s \
    CMD ["curl", "--fail", "--silent", "--output", "/dev/null", "http://localhost:8080/"]
ENTRYPOINT ["ppp"]
CMD ["serve"]
