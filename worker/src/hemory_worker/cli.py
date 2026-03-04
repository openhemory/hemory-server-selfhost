"""CLI entry point for hemory-worker."""

from __future__ import annotations

import argparse
import logging
import os
import sys

from hemory_worker import __version__


def main() -> None:
    """Main CLI entry point."""
    parser = argparse.ArgumentParser(
        prog="hemory-worker",
        description="Hemory Worker - Distributed audio processing service",
    )
    parser.add_argument(
        "--version", action="version", version=f"hemory-worker {__version__}"
    )

    subparsers = parser.add_subparsers(dest="command")

    # serve command
    serve_parser = subparsers.add_parser("serve", help="Start the worker service")
    serve_parser.add_argument("--host", type=str, default=None, help="HTTP server host")
    serve_parser.add_argument("--port", type=int, default=None, help="HTTP server port")
    serve_parser.add_argument("--reload", action="store_true", help="Enable auto-reload (dev)")

    args = parser.parse_args()

    if args.command is None:
        parser.print_help()
        sys.exit(1)

    if args.command == "serve":
        _serve(args)


def _serve(args: argparse.Namespace) -> None:
    """Start the worker service."""
    import uvicorn

    from hemory_worker.config import load_config

    # Setup logging
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
    )

    # Pipeline debug logging is noisy and may leak ASR text; enable via env var.
    if os.environ.get("HEMORY_WORKER_DEBUG"):
        for mod in ("hemory_worker.pipeline", "hemory_worker.processor"):
            logging.getLogger(mod).setLevel(logging.DEBUG)

    logger = logging.getLogger("hemory_worker")

    config = load_config()
    host = args.host or config.host
    port = args.port or config.port

    logger.info(f"Hemory Worker v{__version__} starting")
    logger.info(f"Worker ID: {config.worker_id}")
    logger.info(f"Vault URL: {config.vault_url}")
    logger.info(f"Poll interval: {config.poll_interval}s")
    logger.info(f"Max concurrent tasks: {config.max_concurrent_tasks}")

    uvicorn.run(
        "hemory_worker.api:create_app",
        factory=True,
        host=host,
        port=port,
        reload=args.reload,
    )


if __name__ == "__main__":
    main()
