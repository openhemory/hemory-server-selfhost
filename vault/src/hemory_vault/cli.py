"""Hemory Vault CLI entry point.

Usage:
    hemory-vault serve          Start the vault ingest API server
    hemory-vault rebuild-index  Rebuild index.db from filesystem
"""

from __future__ import annotations

import argparse
import sys


def cmd_serve(args: argparse.Namespace) -> None:
    """Start the vault ingest API server."""
    import uvicorn

    from hemory_vault.config import load_config

    config = load_config()
    print(f"Starting Hemory Vault server on {config.host}:{config.port}")
    print(f"Data path: {config.vault_data_path}")
    print(f"Storage backend: {config.storage_backend}")

    uvicorn.run(
        "hemory_vault.ingest.api:create_app",
        factory=True,
        host=args.host or config.host,
        port=args.port or config.port,
        reload=args.reload,
    )


def cmd_rebuild_index(args: argparse.Namespace) -> None:
    """Rebuild index.db from filesystem."""
    from hemory_vault.config import load_config
    from hemory_vault.shared.storage.index import rebuild_index

    config = load_config()

    if not args.user and not args.all:
        print("Error: specify --user <user_id> or --all", file=sys.stderr)
        sys.exit(1)

    rebuild_index(
        vault_data_path=config.vault_data_path,
        user_id=args.user,
        all_users=args.all,
        incremental=args.incremental,
    )


def build_parser() -> argparse.ArgumentParser:
    """Build the CLI argument parser."""
    parser = argparse.ArgumentParser(
        prog="hemory-vault",
        description="Hemory Vault - User core data management service",
    )
    subparsers = parser.add_subparsers(dest="command", help="Available commands")

    # --- serve ---
    serve_parser = subparsers.add_parser("serve", help="Start the vault ingest API server")
    serve_parser.add_argument("--host", type=str, default=None, help="Listen host")
    serve_parser.add_argument("--port", type=int, default=None, help="Listen port")
    serve_parser.add_argument("--reload", action="store_true", help="Enable auto-reload")
    serve_parser.set_defaults(func=cmd_serve)

    # --- rebuild-index ---
    rebuild_parser = subparsers.add_parser("rebuild-index", help="Rebuild index.db from filesystem")
    rebuild_parser.add_argument("--user", type=str, default=None, help="Rebuild for specific user_id")
    rebuild_parser.add_argument("--all", action="store_true", help="Rebuild for all users")
    rebuild_parser.add_argument("--incremental", action="store_true", help="Only index new sessions")
    rebuild_parser.set_defaults(func=cmd_rebuild_index)

    return parser


def main() -> None:
    """CLI entry point."""
    parser = build_parser()
    args = parser.parse_args()

    if not args.command:
        parser.print_help()
        sys.exit(1)

    args.func(args)


if __name__ == "__main__":
    main()
