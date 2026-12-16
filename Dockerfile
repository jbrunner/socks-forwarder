# Rootless Dockerfile for SOCKS5 Forwarder using distroless
# Stage 1: Build the application
FROM golang:1.27-alpine@sha256:5f45016684b61f62471a0fb44e9f5db16a4583df2cd2897c8e601123415c124d AS builder

# Create a non-root user for building. No extra packages are installed: the
# golang image already ships ca-certificates, modules come from the Go proxy
# (no git needed), and the runtime image brings its own tzdata.
RUN adduser -D -s /bin/sh -u 1001 builder

USER 1001

# Set working directory
WORKDIR /app

# Copy go mod files first for better caching
COPY --chown=1001:1001 go.mod go.sum ./

# Download dependencies
RUN go mod download

# Copy source code
COPY --chown=1001:1001 . .

# Use Docker's automatic platform detection
ARG TARGETPLATFORM
ARG BUILDPLATFORM
ARG TARGETOS
ARG TARGETARCH

# Build metadata. The version itself lives in cmd/socks-forwarder/version.go and
# is maintained by release-please, so only the volatile fields are injected here.
ARG BUILD_DATE=unknown
ARG GIT_COMMIT=unknown

# Build the application with static linking and verify it works
RUN CGO_ENABLED=0 GOOS=${TARGETOS} GOARCH=${TARGETARCH} go build \
    -ldflags="-w -s -extldflags '-static' -X main.buildDate=${BUILD_DATE} -X main.gitCommit=${GIT_COMMIT}" \
    -a -installsuffix cgo \
    -o socks-forwarder \
    ./cmd/socks-forwarder && \
    ./socks-forwarder -help

# Stage 2: Create the runtime image using distroless
FROM gcr.io/distroless/static:nonroot@sha256:8ce6dd87e9823c5b48dcfb2c8604714ccb351ce59607327bcc4957448da279b5

# Copy CA certificates. The Alpine bundle of the golang image is newer than the
# one in distroless (Debian stable), so it replaces the distroless bundle.
# Timezone data is not copied: distroless already ships tzdata.
COPY --from=builder /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/

# Copy the binary
COPY --from=builder /app/socks-forwarder /usr/local/bin/socks-forwarder

# Copy default configuration
COPY --from=builder /app/config.yaml /etc/socks-forwarder/config.yaml

# The distroless nonroot image already has a non-root user (uid 65532)
# No need to create or switch users

# Expose the default SOCKS5, http proxy and metrics port
EXPOSE 1080
EXPOSE 8080
EXPOSE 9113

# Set default configuration path
ENV CONFIG_FILE=/etc/socks-forwarder/config.yaml

# Add labels for better container management
LABEL maintainer="SOCKS5 Forwarder Team"
LABEL description="SOCKS5 proxy forwarder with rule-based routing"
LABEL version="1.0"
LABEL security.non-root="true"

# Health check using the binary itself
HEALTHCHECK --interval=30s --timeout=10s --start-period=5s --retries=3 \
    CMD ["/usr/local/bin/socks-forwarder", "-help"]

# Default command
ENTRYPOINT ["/usr/local/bin/socks-forwarder"]
CMD ["-config", "/etc/socks-forwarder/config.yaml"]
