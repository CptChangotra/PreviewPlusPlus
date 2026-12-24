# syntax=docker/dockerfile:1
# Builds the Fedora 45 package without installing a compiler on your computer:
#
#   docker build --file packaging/fedora/Dockerfile --output packages .
#   sudo dnf install ./packages/previewplusplus-*.rpm

# What is needed to compile. `run.sh` uses this part on its own.
FROM docker.io/library/fedora:45 AS tools
RUN --mount=type=cache,target=/var/cache/libdnf5 \
    dnf install -y --setopt=install_weak_deps=False --setopt=keepcache=True \
        cargo rust rust-std-static-wasm32-unknown-unknown gcc lld \
        desktop-file-utils rpm-build webkit2gtk4.1-devel

FROM tools AS build
WORKDIR /root/rpmbuild
COPY . BUILD/source
ENV CARGO_TARGET_DIR=/cache/target
# Dated now, because Cargo would take older files for those it has already compiled.
RUN --mount=type=cache,target=/root/.cargo/registry \
    --mount=type=cache,target=/cache/target \
    mkdir -p SOURCES \
    && version="$(rpmspec --query --queryformat '%{version}' BUILD/source/packaging/fedora/previewplusplus.spec)" \
    && tar --create --gzip --mtime=now --file "SOURCES/previewplusplus-$version.tar.gz" --directory BUILD/source \
        --transform "s,^\.,previewplusplus-$version," . \
    && rpmbuild -bb BUILD/source/packaging/fedora/previewplusplus.spec

FROM scratch
COPY --from=build /root/rpmbuild/RPMS/x86_64/ /
