"""Network identities and local settings. No third-party account, DNS or CA required."""

import collections
import hashlib
import hmac
import ipaddress
import json
import os
import re
import secrets
import socket
import ssl
import tempfile
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

import aiohttp
import psutil
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.x509.oid import NameOID
from library import Problem
from machine import recommended_context
from yarl import URL


def atomic(path: Path, data: bytes):
    fd, tmp = tempfile.mkstemp(prefix=".write-", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)


def interfaces():
    found = []
    for iface, ips in psutil.net_if_addrs().items():
        for item in ips:
            if item.family not in (socket.AF_INET, socket.AF_INET6):
                continue
            ip = ipaddress.ip_address(item.address.split("%")[0])
            if ip.is_loopback or ip.is_link_local or ip.is_multicast or ip.is_unspecified:
                continue
            found.append({"ip": str(ip), "name": iface})
    return found


def hostport(host, port):
    return (f"[{host}]" if ":" in host else host) + ":" + str(port)


def portnum(n):
    if type(n) is not int or not 1024 <= n <= 65535:
        raise Problem("端口需在 1024 到 65535 之间。")
    return n


def digest(secret):
    return hashlib.sha256(secret.encode()).hexdigest()


class Vault:
    def __init__(self, root):
        self.root = Path(root)
        self.root.mkdir(parents=True, exist_ok=True, mode=0o700)
        self.state = self.root / "settings.json"
        self.data = dict(
            models=[],
            keys=[],
            context=recommended_context(psutil.virtual_memory().total),
            automatic=True,
            shareHardware=False,
            ttl=15,
            rpm=30,
            stats=[],
            folder=str(self.root / "Models"),
        )
        if self.state.exists():
            loaded = json.loads(self.state.read_text())
            self.data.update(loaded)
            # 1.0 never tracked automatic/manual. Preserve any stored window verbatim.
            if "automatic" not in loaded and "context" in loaded:
                self.data["automatic"] = False
            if self.data.get("automatic"):
                self.data["context"] = recommended_context(psutil.virtual_memory().total)
        self.local = "app-" + secrets.token_urlsafe(36)
        self.attempts = {}
        self.last_used = {}
        self.identity = self.root / "identity.pem"

    def save(self):
        atomic(self.state, json.dumps(self.data, ensure_ascii=False, indent=2).encode())

    def newkey(self, label):
        if not isinstance(label, str) or not 0 < len(label.strip()) <= 40:
            raise Problem("请给设备取一个 1 到 40 字的名称。")
        if len(self.data["keys"]) >= 24:
            raise Problem("最多保留 24 把密钥，请先撤销不再使用的密钥。")
        raw = "sk-orb-" + secrets.token_urlsafe(32)
        rec = dict(
            id=secrets.token_hex(6),
            label=label.strip(),
            hint=raw[-5:],
            hash=digest(raw),
            created=int(time.time()),
        )
        self.data["keys"].append(rec)
        try:
            self.save()
        except Exception:
            self.data["keys"].pop()
            raise
        return raw, rec["id"]

    def revoke(self, kid):
        rows = self.data["keys"]
        self.data["keys"] = [x for x in rows if x["id"] != kid]
        if len(self.data["keys"]) == len(rows):
            raise Problem("该密钥已失效。")
        try:
            self.save()
        except Exception:
            self.data["keys"] = rows
            raise
        self.attempts.pop(kid, None)
        self.last_used.pop(kid, None)

    def keys(self):
        return [
            dict(
                id=k["id"],
                hint=k["hint"],
                created=k["created"],
                label=k["label"],
                last=self.last_used.get(k["id"], 0),
            )
            for k in self.data["keys"]
        ]

    def authorized(self, raw, private=False):
        hashed = digest(raw)
        if private and hmac.compare_digest(hashed, digest(self.local)):
            return "local"
        for row in self.data["keys"]:
            if hmac.compare_digest(hashed, row["hash"]):
                self.last_used[row["id"]] = int(time.time())
                return row["id"]
        raise Problem("密钥缺失、已撤销或与主机不匹配。", 401, "invalid_api_key")

    def rate_limit(self, kid):
        if kid == "local":
            return
        now = time.monotonic()
        usage = self.attempts.setdefault(kid, collections.deque())
        while usage and now - usage[0] > 60:
            usage.popleft()
        if len(usage) >= self.data["rpm"]:
            raise Problem("这把密钥的请求过于频繁，请稍后再试。", 429, "rate_limit")
        usage.append(now)

    def certificate(self):
        if not self.identity.exists():
            key = ec.generate_private_key(ec.SECP256R1())
            name = x509.Name(
                [x509.NameAttribute(NameOID.COMMON_NAME, "Orbital MLX private endpoint")]
            )
            today = datetime.now(timezone.utc)
            cert = (
                x509.CertificateBuilder()
                .subject_name(name)
                .issuer_name(name)
                .serial_number(x509.random_serial_number())
                .public_key(key.public_key())
                .not_valid_before(today - timedelta(minutes=10))
                .not_valid_after(today + timedelta(days=730))
                .add_extension(x509.BasicConstraints(ca=False, path_length=None), critical=True)
                .add_extension(
                    x509.ExtendedKeyUsage([x509.oid.ExtendedKeyUsageOID.SERVER_AUTH]),
                    critical=False,
                )
                .add_extension(
                    x509.SubjectAlternativeName(
                        [
                            x509.DNSName("localhost"),
                            x509.IPAddress(ipaddress.ip_address("127.0.0.1")),
                        ]
                    ),
                    critical=False,
                )
                .sign(key, hashes.SHA256())
            )
            atomic(
                self.identity,
                key.private_bytes(
                    serialization.Encoding.PEM,
                    serialization.PrivateFormat.PKCS8,
                    serialization.NoEncryption(),
                )
                + cert.public_bytes(serialization.Encoding.PEM),
            )
        cert = x509.load_pem_x509_certificate(self.identity.read_bytes())
        if cert.not_valid_after_utc < datetime.now(timezone.utc):
            raise Problem("设备证书已过期。停止直连后重新生成，并在客户端重新配对。")
        return cert.fingerprint(hashes.SHA256()).hex()

    def context_for_server(self):
        pin = self.certificate()
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.minimum_version = ssl.TLSVersion.TLSv1_2
        ctx.load_cert_chain(self.identity)
        return pin, ctx


class PinnedCertificate(aiohttp.Fingerprint):
    def check(self, transport):
        tls = transport.get_extra_info("ssl_object")
        if not tls:
            raise Problem("连接未加密。", 502, "tls_required")
        super().check(transport)
        cert = x509.load_der_x509_certificate(tls.getpeercert(binary_form=True))
        if not cert.not_valid_before_utc <= datetime.now(timezone.utc) <= cert.not_valid_after_utc:
            raise Problem("服务器证书不在有效期内，请核对系统时间与证书。", 502, "tls_expired")


def pair_address(address, pin):
    try:
        endpoint = URL(address.strip())
        if (
            endpoint.scheme != "https"
            or not endpoint.host
            or endpoint.user is not None
            or endpoint.password is not None
            or endpoint.query_string
            or endpoint.fragment
            or endpoint.path.rstrip("/") not in ("", "/v1")
            or not endpoint.port
        ):
            raise ValueError()
        fingerprint = re.sub(r"[\s:]", "", pin)
        if not re.fullmatch("[a-fA-F0-9]{64}", fingerprint):
            raise Problem("请从主机复制完整的 SHA-256 证书指纹。")
        return str(endpoint.with_path("/v1")), PinnedCertificate(bytes.fromhex(fingerprint))
    except (ValueError, TypeError, AttributeError) as exc:
        raise Problem("请填写 主机的 HTTPS 地址，例如 https://192.168.1.8:18443/v1。") from exc


def remote_error(exc):
    if isinstance(exc, Problem):
        return exc
    if isinstance(exc, aiohttp.ServerFingerprintMismatch):
        return Problem("证书指纹与主机不符，连接已阻止。请当面核对指纹。", 502, "pin_mismatch")
    if isinstance(exc, TimeoutError):
        return Problem("连接超时，请检查主机是否唤醒、直连地址和网络可达性。", 504, "timeout")
    return Problem("暂时无法连到服务，请检查监听地址、端口和两端网络。", 502, "connection_failed")
