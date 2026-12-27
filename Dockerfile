# Only rustup is used from this image, rust-toolchain.toml picks the version of Rust.
FROM rust:1.100.1-slim-trixie@sha256:ad7ede69a91f2774ba938f9beeb7971568f056854f269b7be7b27cfb4d72062e AS build
WORKDIR /src
COPY rust-toolchain.toml ./
RUN rustup toolchain install
COPY . .
RUN SQLX_OFFLINE=true cargo build --release --locked --package bayun-server && mkdir /data

FROM gcr.io/distroless/cc-debian13:nonroot@sha256:147226966a55b5d45e282d5c504872f2b0abcc2ef2a3a7eba44f8e175f872bdd
COPY --from=build /src/target/release/bayun /usr/local/bin/
# A new volume takes over the owner of this folder, so the server can write to it.
COPY --from=build --chown=nonroot:nonroot /data /data
ENV BAYUN_DATA_DIR=/data BAYUN_LISTEN=0.0.0.0:7296
EXPOSE 7296
ENTRYPOINT ["bayun"]
