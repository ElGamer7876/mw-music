FROM rust:1-bookworm AS build
WORKDIR /src
COPY backend/ .
RUN cargo build --release --locked
FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates && rm -rf /var/lib/apt/lists/*
COPY --from=build /src/target/release/mw-music /usr/local/bin/mw-music
RUN mkdir -p /var/lib/mw-music && touch /var/lib/mw-music/.keep && chown -R 65534:65534 /var/lib/mw-music
ENV MW_STATE_DIR=/var/lib/mw-music
USER 65534:65534
EXPOSE 8080
ENTRYPOINT ["/usr/local/bin/mw-music"]
