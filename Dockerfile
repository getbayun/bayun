# Only rustup is used from this image, rust-toolchain.toml picks the version of Rust.
FROM rust:1.100.1-slim-trixie@sha256:ad7ede69a91f2774ba938f9beeb7971568f056854f269b7be7b27cfb4d72062e AS build
WORKDIR /src
COPY rust-toolchain.toml ./
RUN rustup toolchain install
COPY . .
RUN SQLX_OFFLINE=true cargo build --release --locked --package bayun-server && mkdir /data /cache

# The version of Flutter is in pubspec.yaml, and the script knows its checksum.
FROM debian:trixie-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979 AS web
# hadolint ignore=DL3008
RUN apt-get update && apt-get install --yes --no-install-recommends ca-certificates curl git unzip xz-utils && rm -rf /var/lib/apt/lists/*
WORKDIR /src
COPY .github/install-flutter.sh .github/fetch-fonts.sh .github/
COPY pubspec.yaml ./
RUN RUNNER_TEMP=/opt GITHUB_PATH=/dev/null .github/install-flutter.sh
ENV PATH="/opt/flutter/bin:$PATH"
RUN .github/fetch-fonts.sh /fonts
COPY . .
RUN flutter pub get --enforce-lockfile
WORKDIR /src/apps/client
# The browser gets the smaller copies. Images and fonts are already compressed.
RUN flutter build web --release --no-web-resources-cdn && find build/web -type f -size +1k \( -name '*.js' -o -name '*.json' -o -name '*.svg' -o -name '*.wasm' \) -exec gzip --best --keep {} +

FROM gcr.io/distroless/cc-debian13:nonroot@sha256:147226966a55b5d45e282d5c504872f2b0abcc2ef2a3a7eba44f8e175f872bdd
COPY --from=build /src/target/release/bayun /usr/local/bin/
COPY --from=web /src/apps/client/build/web /web
COPY --from=web /fonts /web/fonts
# A new volume takes over the owner of these folders, so the server can write to them.
COPY --from=build --chown=nonroot:nonroot /data /data
COPY --from=build --chown=nonroot:nonroot /cache /cache
# Memory of large images goes back to the system. Without it the server grows by hundreds of megabytes.
ENV GLIBC_TUNABLES=glibc.malloc.mmap_threshold=131072
ENV BAYUN_DATA_DIR=/data BAYUN_CACHE_DIR=/cache BAYUN_WEB_DIR=/web BAYUN_LISTEN=0.0.0.0:7296
EXPOSE 7296
ENTRYPOINT ["bayun"]
