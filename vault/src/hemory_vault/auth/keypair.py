"""RSA-2048 密钥对管理 — 生成、加载、JWKS 导出。"""

import logging
import uuid
from pathlib import Path

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.hazmat.primitives.asymmetric.rsa import RSAPrivateKey, RSAPublicKey


logger = logging.getLogger(__name__)

_PRIVATE_PEM = "private.pem"
_PUBLIC_PEM = "public.pem"
_KID_FILE = "kid.txt"


def ensure_keypair(keys_dir: Path) -> tuple[RSAPrivateKey, RSAPublicKey, str]:
    """确保密钥对存在；不存在则生成 RSA-2048。返回 (private_key, public_key, kid)。"""
    keys_dir.mkdir(parents=True, exist_ok=True)

    priv_path = keys_dir / _PRIVATE_PEM
    pub_path = keys_dir / _PUBLIC_PEM
    kid_path = keys_dir / _KID_FILE

    if priv_path.exists() and pub_path.exists() and kid_path.exists():
        # 加载已有密钥
        private_key = serialization.load_pem_private_key(
            priv_path.read_bytes(), password=None,
        )
        public_key = serialization.load_pem_public_key(pub_path.read_bytes())
        kid = kid_path.read_text().strip()
        logger.info("已加载 RSA 密钥对 (kid=%s)", kid)
        return private_key, public_key, kid  # type: ignore[return-value]

    # 生成新密钥对
    private_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    public_key = private_key.public_key()
    kid = f"vault-{uuid.uuid4().hex[:8]}"

    priv_pem = private_key.private_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PrivateFormat.PKCS8,
        encryption_algorithm=serialization.NoEncryption(),
    )
    pub_pem = public_key.public_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PublicFormat.SubjectPublicKeyInfo,
    )

    priv_path.write_bytes(priv_pem)
    priv_path.chmod(0o600)
    pub_path.write_bytes(pub_pem)
    pub_path.chmod(0o600)
    kid_path.write_text(kid)
    kid_path.chmod(0o600)

    logger.info("已生成 RSA-2048 密钥对 (kid=%s)", kid)
    return private_key, public_key, kid


def get_jwks_dict(public_key: RSAPublicKey, kid: str) -> dict:
    """返回标准 JWKS 格式 dict。"""
    import base64

    pub_numbers = public_key.public_numbers()

    def _int_to_base64url(n: int) -> str:
        byte_len = (n.bit_length() + 7) // 8
        raw = n.to_bytes(byte_len, byteorder="big")
        return base64.urlsafe_b64encode(raw).rstrip(b"=").decode("ascii")

    return {
        "keys": [
            {
                "kty": "RSA",
                "use": "sig",
                "alg": "RS256",
                "kid": kid,
                "n": _int_to_base64url(pub_numbers.n),
                "e": _int_to_base64url(pub_numbers.e),
            }
        ]
    }
