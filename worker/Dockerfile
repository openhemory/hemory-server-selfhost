FROM python:3.11-slim AS builder

WORKDIR /app

RUN apt-get update && apt-get install -y --no-install-recommends \
    gcc \
    && rm -rf /var/lib/apt/lists/*

COPY pyproject.toml README.md ./
COPY src/ src/

RUN pip install --no-cache-dir --prefix=/install .

FROM python:3.11-slim

WORKDIR /app

RUN apt-get update && apt-get install -y --no-install-recommends \
    ffmpeg \
    && rm -rf /var/lib/apt/lists/*

COPY --from=builder /install /usr/local

ENV HEMORY_WORKER_HOST=0.0.0.0
ENV HEMORY_WORKER_PORT=8035
ENV HEMORY_WORKER_VAULT_URL=http://vault:8034

EXPOSE 8035

CMD ["hemory-worker", "serve"]
