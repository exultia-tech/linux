# Building & Verifying Exultia Linux (`exultia` / `xul`) Reproducible Releases

This document explains how to audit, deterministically build, and verify Linux ELF release artifacts of the Exultia Host Daemon (`exultia`) against published SLSA Build Level 2 / In-Toto DSSE attestations.

## 1. Verify Official SLSA L2 DSSE Release Attestations (Zero Build Required)

Every Linux binary distributed through `https://exultia.tech/install.sh`, `https://exultia.tech/releases/SHA256SUMS.txt`, and `https://mirror.exultia.tech` is bound by an RFC 8032 Ed25519 DSSE envelope wrapping an In-Toto v1 statement.

Pinned Root Ed25519 Public Key (`exultia-root-v1`):

```text
697387a02d023e171b2fc82d4d8b2cc2264816278caec71b191edad5fa570853
```

Run the standalone verification script (requires Python 3.8+ and `cryptography`):

```sh
python3 scripts/verify-release-attestation.py --platform linux
```

It fetches `SHA256SUMS.txt`, `exultia.provenance.json`, and `key_delegation.json` and independently verifies:
1. Any delegated key referenced in `dsseEnvelope.signatures[].keyid` is non-expired, unrevoked, authorized for role `attestation`, and root-signed by `697387a0...`.
2. The `DSSEv1` Pre-Authentication Encoding (`PAE`) signature passes Ed25519 verification.
3. The binary's SHA-256 equals `statement.subject[0].digest.sha256` and matches `SHA256SUMS.txt`.

## 2. Deterministic From-Source Linux ELF Build

Exultia's Linux ELF binary compiles `exultia_cli/*.py` via Cython (`emit_code_comments=False`, `embedsignature=False`), strips symbol tables, bundles with PyInstaller (`exultia.spec`), and wraps with deterministic `staticx` archive metadata (`SOURCE_DATE_EPOCH`, normalized UID/GID, sorted shared-object dependencies) for zero-dependency execution across `glibc` (Ubuntu, Debian, Rocky/RHEL) and `musl` (Alpine Linux) hosts.

### Prerequisites (Ubuntu 24.04 `x86_64`)

```sh
sudo apt-get update
sudo apt-get install -y python3 python3-venv python3-dev gcc binutils patchelf squashfs-tools scons musl-tools
python3 -m venv .venv
. .venv/bin/activate
pip install --upgrade pip setuptools wheel cython pyinstaller certifi staticx cryptography
```

### Build & Determinism Check

```sh
SOURCE_DATE_EPOCH=1765655651 bash scripts/build-reproducible-linux.sh --verify-determinism
./dist/exultia --version
./dist/exultia test --behavioral --json
python3 scripts/verify-release-attestation.py --platform linux --local-linux dist/exultia
```

Exact bit-for-bit SHA-256 equality with a published official release binary requires matching the exact OS base image, GCC, Cython, PyInstaller, `staticx`, and `certifi` versions declared for that release tag.

## 3. Automated GitHub Actions Proof Hub

All automated GitHub Actions verification runs—including live Root-delegated SLSA L2 DSSE release attestation checks, reproducible from-source builds of `exultia-tech/linux` and `exultia-tech/windows`, and 4-distro 9-gate black-box OS tests—are centralized in [`https://github.com/exultia-tech/demo/actions`](https://github.com/exultia-tech/demo/actions).
