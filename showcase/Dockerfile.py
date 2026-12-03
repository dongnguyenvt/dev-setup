# Python showcase tests (xlink-bls). Build context: showcase.
# Brings eth-account and the xlink-cli-bls payload tool, so the host needs only Docker.
FROM python:3.12-slim
RUN pip install --no-cache-dir eth-account==0.13.7
COPY --from=img.qan.dev/qvmtest/xlink:latest /usr/local/bin/xlink-cli-bls /usr/local/bin/xlink-cli-bls
COPY xlink-bls /app/xlink-bls
COPY xlink-eoa /app/xlink-eoa
WORKDIR /app
ENV XLINK_CLI_BLS=/usr/local/bin/xlink-cli-bls
