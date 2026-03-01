ARG BASE_IMAGE=python:3.11-slim

FROM ${BASE_IMAGE} AS builder

WORKDIR /app

RUN apt-get update && apt-get install -y --no-install-recommends \
    gcc python3-dev \
    && rm -rf /var/lib/apt/lists/*

COPY pyproject.toml README.md ./
COPY src/ src/

RUN pip install --no-cache-dir --prefix=/install .

FROM ${BASE_IMAGE}

WORKDIR /app

# Install FFmpeg + Python (CUDA base images don't include Python)
RUN apt-get update && apt-get install -y --no-install-recommends \
    ffmpeg \
    python3 python3-pip \
    && rm -rf /var/lib/apt/lists/* \
    || true
# Fallback: python:3.11-slim already has Python, apt install may skip

COPY --from=builder /install /usr/local

ENV HEMORY_WORKER_HOST=0.0.0.0
ENV HEMORY_WORKER_PORT=8035
ENV HEMORY_WORKER_VAULT_URL=http://vault:8034

EXPOSE 8035

CMD ["hemory-worker", "serve"]
