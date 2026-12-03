# Test runner for the QVM contract suites (Go). Build context: showcase/qvm-smartcontract.
# The test binary is compiled here; at run time the image brings qvmctl, the
# Docker CLI and solc (from the qvmctl image), so the host needs only Docker.
FROM golang:1.26.11-alpine3.23 AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY *.go ./
RUN CGO_ENABLED=0 go test -c -o /out/qvmsc.test .

FROM img.qan.dev/qvm/qvmctl:latest
COPY --from=build /out/qvmsc.test /usr/local/bin/qvmsc.test
COPY contracts /ws/contracts
COPY samples /ws/samples
RUN ln -s /app/qvmctl /usr/local/bin/qvmctl
WORKDIR /ws
ENTRYPOINT ["/usr/local/bin/qvmsc.test"]
