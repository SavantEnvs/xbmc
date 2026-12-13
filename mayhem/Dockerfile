# syntax=docker/dockerfile:1.7
#
# Commit-image Dockerfile (SMALL form, PREFERRED) — builds ON TOP of the org C/C++ base
# image (ghcr.io/savantenvs/base). The base already provides debian + clang/llvm +
# libFuzzer/afl++ + the identities + the build-contract ENV, so this only adds the
# per-commit build (built on top of the prebuilt base, rather than building the toolchain in-image).
#
# Build (from the repo root):
#   DOCKER_BUILDKIT=1 docker build -f mayhem/Dockerfile \
#       --build-arg COMMIT=$(git rev-parse HEAD) \
#       [--build-arg SOURCE_DATE_EPOCH=$(date +%s)] \
#       -t mytag .

# The org base, pinned to a fixed DATE-tagged base (YYYYMMDD; shared by all integrations
# minted against it). Use the current dated tag; pin by digest in production: ...base@sha256:<digest>.
FROM ghcr.io/savantenvs/base:20261023

ARG COMMIT
ARG REPO_URL
# SOURCE_DATE_EPOCH stays an ARG (available to build.sh); do NOT bake it as an ENV — an
# empty value breaks clang ("must be a non-negative decimal integer") both here and for
# any in-image rebuild. build.sh unsets it when empty.
ARG SOURCE_DATE_EPOCH

# Sanitizer override: the base exports SANITIZER_FLAGS (ASan+UBSan, halting) as the default.
# To change it for a build (e.g. ASan-only, or add MSan): --build-arg SANITIZER_FLAGS="...".
# Declare it WITHOUT a default (no '='): an undefaulted ARG lets the base ENV flow through to
# build.sh when not passed, and an explicit --build-arg overrides it. (An empty default — `=` —
# would instead shadow the base ENV and silently wipe the sanitizers.)
ARG SANITIZER_FLAGS
# Coverage (optional, off by default): instrument the TEST build to measure how much of the project
# the suite exercises — --build-arg COVERAGE_FLAGS="-fprofile-instr-generate -fcoverage-mapping".
# Empty by default (no effect on the normal oracle build); build.sh appends it to the test build only.
ARG COVERAGE_FLAGS=
# Build parallelism (optional). build.sh falls back to nproc when unset: --build-arg MAYHEM_JOBS=8
ARG MAYHEM_JOBS=

# If mayhem/build.sh needs EXTRA apt packages, install them as root before the build
# (re-pin to SOURCE_DATE_EPOCH first for reproducibility — repro-sources-list.sh ships
# in the base):
#   USER root
#   RUN [ -n "$SOURCE_DATE_EPOCH" ] && repro-sources-list.sh || true ; \
#       apt-get update && apt-get install -yq --no-install-recommends <pkgs> \
#    && rm -rf /var/lib/apt/lists/*
#   USER mayhem

# Anything the upstream build would download, or a library apt lacks or ships at the wrong version, is
# built once from pinned source into a static prefix under /opt/toolchains/deps/<name>-<version>/
# (root-owned, world-readable, no .so); build.sh just points at it, e.g. via PKG_CONFIG_PATH
# (SPEC §6.2 item 19). The source stays in $d/src and the build runs out of tree with -gdwarf-3, so
# backtraces show /opt/toolchains/deps/... paths and the harness binary stays DWARF <= 3. Example:
#   USER root
#   ARG JANSSON_VER=2.14.1
#   ARG JANSSON_SHA256=<sha256 of the tarball>
#   RUN d=/opt/toolchains/deps/jansson-${JANSSON_VER} && mkdir -p "$d/src" /tmp/dep-build \
#    && curl -fsSL -o /tmp/dep.tgz \
#         https://github.com/akheron/jansson/releases/download/v${JANSSON_VER}/jansson-${JANSSON_VER}.tar.gz \
#    && echo "${JANSSON_SHA256}  /tmp/dep.tgz" | sha256sum -c - \
#    && tar -xzf /tmp/dep.tgz --strip-components=1 -C "$d/src" && cd /tmp/dep-build \
#    && "$d/src/configure" --prefix="$d" --disable-shared --enable-static CFLAGS="-O2 -g -gdwarf-3" \
#    && make -j"$(nproc)" install \
#    && cd / && rm -rf /tmp/dep-build /tmp/dep.tgz && chmod -R a+rX "$d"
#   USER mayhem

# Kodi's build dependencies (docs/README.Ubuntu.md's list, with trixie package names), for the
# whole-core build in build.sh; nlohmann/json, libavutil and GoogleTest also serve the standalone
# parser targets and the oracle. Pinned by SOURCE_DATE_EPOCH when set.
USER root
RUN [ -n "$SOURCE_DATE_EPOCH" ] && repro-sources-list.sh || true ; \
    apt-get update && apt-get install -yq --no-install-recommends \
        autoconf automake autopoint autotools-dev curl default-jre-headless gawk gettext gperf \
        libasound2-dev libass-dev libavahi-client-dev libbluray-dev libbz2-dev libcdio-dev \
        libcdio++-dev libcrossguid-dev libcurl4-openssl-dev libdbus-1-dev libdrm-dev \
        libegl1-mesa-dev libenca-dev libexiv2-dev libflac-dev libfmt-dev libfontconfig-dev \
        libfreetype-dev libfribidi-dev libfstrcmp-dev libgcrypt20-dev libgif-dev libgl1-mesa-dev \
        libgles2-mesa-dev libglu1-mesa-dev libgnutls28-dev libgtest-dev libiso9660-dev libjpeg-dev \
        liblcms2-dev libltdl-dev liblzo2-dev libmicrohttpd-dev libnfs-dev libogg-dev libpcre2-dev \
        libpng-dev libspdlog-dev libsqlite3-dev libssl-dev libtag-dev libtiff-dev libtinyxml-dev \
        libtinyxml2-dev libtool libudev-dev libunistring-dev libva-dev libvorbis-dev libxmu-dev \
        libxrandr-dev libxt-dev nasm ninja-build meson nlohmann-json3-dev python3-dev python3-pil \
        swig unzip uuid-dev zip zlib1g-dev libflatbuffers-dev flatbuffers-compiler libavcodec-dev \
        libavformat-dev libavfilter-dev libswscale-dev libswresample-dev libpostproc-dev \
        libavutil-dev libdvdread-dev libdvdnav-dev libudfread-dev libharfbuzz-dev libgbm-dev \
        libinput-dev libxkbcommon-dev libdisplay-info-dev libdav1d-dev libmariadb-dev libxml2-dev \
        libutfcpp-dev libzstd-dev libbrotli-dev rapidjson-dev libxslt1-dev \
 && rm -rf /var/lib/apt/lists/*

# Kodi builds libdvdread/libdvdnav itself (it needs newer ones than trixie ships) from the tarballs
# named in tools/depends/target/*/*-VERSION; fetch them once here, pinned by those SHA512s, so the
# build runs offline (build.sh passes -DLIBDVDREAD_URL/-DLIBDVDNAV_URL). Debian's libcrossguid-dev
# ships no pkg-config file, which Kodi's FindCrossGUID needs, so one is written for it.
RUN set -e; \
    fetch() { d=/opt/toolchains/deps/$1-$2/src; mkdir -p "$d"; \
      curl -fsSL -o "$d/$3" "https://mirrors.kodi.tv/build-deps/sources/$3"; \
      echo "$4  $d/$3" | sha512sum -c -; }; \
    fetch libdvdread 7.1.1 libdvdread-7.1.1.tar.xz 4516788708698dbce07181627a228a67daccaaee27d706aa5478dafb02a4e520fbb89c8f8a028f8a135d162eb96ffb36169134c3da75c709be7a2bcb7477d34b; \
    fetch libdvdnav 7.0.0 libdvdnav-7.0.0.tar.bz2 8d12d476e352def9716ecbd7ba184a70dd9bae87dcde669b8647a0ef9ac1991f617c9918c043e159eb353302c4cc50fb71bc591ceaeba1d3b9d47af77fa72c71; \
    pc=/opt/toolchains/deps/crossguid-pkgconfig/lib/pkgconfig; mkdir -p "$pc"; \
    printf 'prefix=/usr\nlibdir=/usr/lib/x86_64-linux-gnu\nincludedir=/usr/include\nName: crossguid\nDescription: crossguid (Debian libcrossguid-dev)\nVersion: 0.0\nLibs: -L${libdir} -lcrossguid\nCflags: -I${includedir}\n' > "$pc/crossguid.pc"; \
    chmod -R a+rX /opt/toolchains/deps
USER mayhem

# Source enters from the build CONTEXT (the CI checkout): the FULL repo (incl. .git
# history) is copied to /mayhem as `mayhem`; build.sh builds in place.
USER mayhem
WORKDIR /mayhem
COPY --chown=2000:2000 . /mayhem

# Anything a Dockerfile step materializes into the tree (downloaded fixtures, generated headers,
# vendored deps) MUST be committed or (re)created by build.sh: rlenv's patch grader runs
# `git clean -ffdX` before every graded build, so a gitignored, untracked file is gone by then and
# every honest patch scores zero (SPEC §6.2 item 16; verify-repo.sh checks it).
#
# OPTIONAL compile-cache pre-fill (SPEC §6.2 item 18). Bases minted with /opt/mayhem/ccache/prefill
# run the build under rlenv's pinned ccache, so the patch grader's first (otherwise cold) rebuild is
# warm — this is what keeps large C/C++ targets inside the build time limit. Older bases fall back to
# the plain build; a missing or stale pre-fill only costs a cold cache. Never enable ccache in
# build.sh or via ENV/PATH, and keep the compiler resolving by name (CC=clang) or nothing is cached.
RUN if [ -x /opt/mayhem/ccache/prefill ]; then /opt/mayhem/ccache/prefill bash mayhem/build.sh; \
    else bash mayhem/build.sh; fi

# Run the project's functional tests at build time IF the repo ships them (mayhem/test.sh is
# optional — omit it only when the repo has no tests meaningful for RL). A failing suite fails the
# image build, so the commit image is guaranteed to build AND pass its own tests.
RUN if [ -f mayhem/test.sh ]; then bash mayhem/test.sh; else echo "no mayhem/test.sh — repo ships no functional tests"; fi

LABEL org.opencontainers.image.source="${REPO_URL}" \
      org.opencontainers.image.revision="${COMMIT}" \
      rlenv.tier="commit" \
      rlenv.source_date_epoch="${SOURCE_DATE_EPOCH}" \
      rlenv.user="mayhem"

USER mayhem
WORKDIR /mayhem
