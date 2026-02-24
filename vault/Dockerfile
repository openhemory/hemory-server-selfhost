FROM python:3.11-slim AS builder

WORKDIR /app

RUN apt-get update && apt-get install -y --no-install-recommends \
    gcc \
    && rm -rf /var/lib/apt/lists/*

COPY pyproject.toml .
COPY src/ src/

RUN pip install --no-cache-dir --prefix=/install .

FROM python:3.11-slim

WORKDIR /app

COPY --from=builder /install /usr/local

RUN mkdir -p /data/vault

ENV HEMORY_VAULT_HOST=0.0.0.0
ENV HEMORY_VAULT_PORT=8034
ENV HEMORY_VAULT_VAULT_DATA_PATH=/data/vault

EXPOSE 8034

CMD ["hemory-vault", "serve"]
