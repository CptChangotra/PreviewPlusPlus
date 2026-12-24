#!/usr/bin/env bash
# Compiles Preview++ as it is in this folder and opens it, to try it out.
#
#   ./run.sh                      open the app
#   ./run.sh notes.md Lectures/   open something in it
#   ./run.sh --release            compile the app as it is published, which takes much longer
#   ./run.sh --fresh              forget the workspaces and settings of earlier tries
#
# It works in a terminal on Fedora and in one inside a Distrobox container. The window opens on the
# desktop either way. Compiling happens in a container of its own, so all it needs is Docker.
#
# The first time takes about fifteen minutes. After that, the app opens at once unless something has changed.
# A change to the interface takes about a minute, or about twelve with `--release`.
#
# The app keeps its test data in `target/run/data`. An installed Preview++ and its data stay as they are.

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

fail() {
    echo "run.sh: $*" >&2
    exit 1
}

usage() {
    sed --quiet '2,/^$/ s/^# \{0,1\}//p' "$here/run.sh"
}

# What the command line asks for.

profile=debug
fresh=no
options=()
paths=()
for argument in "$@"; do
    case "$argument" in
        --release) profile=release options+=("$argument") ;;
        --quick) ;; # What this was called before it became the usual way.
        --fresh) fresh=yes options+=("$argument") ;;
        -h | --help) usage && exit ;;
        -*) fail "there is no option $argument. ./run.sh --help lists them all." ;;
        *://*) paths+=("$argument") ;;
        *) paths+=("$(realpath --canonicalize-existing -- "$argument")") ;;
    esac
done

# Docker and the libraries for windows are on the computer itself, not in a Distrobox container.
if [[ -e /run/.containerenv ]] && command -v distrobox-host-exec > /dev/null; then
    exec distrobox-host-exec bash "$here/run.sh" "${options[@]}" "${paths[@]}"
fi

cd "$here"
app="target/fedora/$profile/previewplusplus"
compiled="target/run/compiled-$profile"
mkdir --parents target/run

# Whether a file was changed, added or removed since the app was compiled.
is_outdated() {
    [[ -x "$app" && -e "$compiled" ]] || return 0
    [[ -n "$(find Cargo.toml Cargo.lock crates xtask -path crates/ui/dist -prune -o \
        -newer "$compiled" ! -path crates/ui -print -quit)" ]]
}

compile() {
    docker info > /dev/null 2>&1 || fail "Docker does not answer. Is it running? sudo systemctl start docker"
    local recipe=packaging/fedora/Dockerfile
    local image terminal=() mode=() ui=(--debug)
    image="previewplusplus-build:$(sha256sum "$recipe" | cut --characters=1-12)"
    if ! docker image inspect "$image" > /dev/null 2>&1; then
        echo "Preparing a container with a compiler. This is needed once."
        docker build --target tools --tag "$image" --file "$recipe" packaging/fedora
    fi
    if [[ "$profile" == release ]]; then
        mode=(--release) ui=()
    fi
    if [[ -t 0 && -t 1 ]]; then
        terminal=(--interactive --tty)
    fi
    # Docker would make missing folders itself, and they would belong to root.
    mkdir --parents "$HOME/.cargo/registry"
    touch target/run/started
    # The folder has the same name in there, because the usual kind of app looks for its interface in it.
    docker run --rm --init "${terminal[@]}" --user "$(id --user):$(id --group)" --security-opt label=disable \
        --volume "$here:$here" --volume "$HOME/.cargo/registry:/cargo/registry" --workdir "$here" \
        --env HOME=/tmp --env CARGO_HOME=/cargo --env CARGO_TARGET_DIR="$here/target/fedora" \
        "$image" sh -c 'cargo xtask ui $1 && cargo build --locked $2 --package cli --package desktop' \
        compile "${ui[*]}" "${mode[*]}"
    # Whatever changes while it compiles is compiled again next time.
    mv target/run/started "$compiled"
}

if is_outdated; then
    echo "Compiling what has changed. This can take some minutes."
    compile
fi
if ldd "$app" | grep --quiet "not found"; then
    fail "a library is missing. This installs it: sudo dnf install webkit2gtk4.1"
fi
if [[ "$fresh" == yes ]]; then
    rm --recursive --force target/run/data
fi

echo "Preview++ is open. Close its windows or press Ctrl+C to end it."
exec "$app" --data "$here/target/run/data" "${paths[@]}"
