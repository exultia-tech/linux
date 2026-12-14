#!/usr/bin/env bash
# Deterministic, reproducible from-source Linux ELF builder for Exultia Daemon (Elastic-2.0).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERIFY_DETERMINISM=0
for arg in "$@"; do
  case "$arg" in
    --verify-determinism) VERIFY_DETERMINISM=1 ;;
  esac
done

export PYTHONHASHSEED=0
export LC_ALL=C.UTF-8
export LANG=C.UTF-8
export TZ=UTC
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-1765655651}"

if [ -z "${PYTHON_BIN:-}" ]; then
  if python3 -c "import Cython, PyInstaller" >/dev/null 2>&1; then
    PYTHON_BIN="python3"
  elif [ -x "/opt/exultia-build-venv/bin/python3" ]; then
    PYTHON_BIN="/opt/exultia-build-venv/bin/python3"
    export PATH="/opt/exultia-build-venv/bin:$PATH"
  else
    PYTHON_BIN="python3"
  fi
fi

build_once() {
  local out_dir="$1"
  local work_dir="/tmp/exultia-repro-fixed-build"
  rm -rf "$work_dir"
  mkdir -p "$work_dir"
  trap 'rm -rf "$work_dir"' RETURN

  local stage="$work_dir/src"
  mkdir -p "$stage/exultia_cli" "$out_dir"
  cp "$REPO_ROOT/run.py" "$stage/run.py"
  cp "$REPO_ROOT/exultia.spec" "$stage/exultia.spec"
  cp "$REPO_ROOT/exultia_cli/"*.py "$stage/exultia_cli/"

  cat > "$stage/setup_c.py" <<'PYEOF'
import glob
import os
from setuptools import setup, Extension
from Cython.Build import cythonize
from Cython.Compiler import Options

Options.docstrings = False
jobs = max(1, int(os.environ.get("EXULTIA_BUILD_JOBS", os.cpu_count() or 4)))

modules = sorted(
    f for f in glob.glob("exultia_cli/*.py")
    if not f.endswith("__init__.py") and not f.endswith("__main__.py")
)

extensions = [
    Extension(
        f.replace("/", ".").replace("\\", ".")[:-3],
        [f],
        extra_compile_args=["-O2", "-g0", "-frandom-seed=exultia", "-DCYTHON_WITHOUT_ASSERTIONS"],
    )
    for f in modules
]

setup(
    name="exultia_cli_native",
    ext_modules=cythonize(
        extensions,
        nthreads=jobs,
        compiler_directives={
            "language_level": "3",
            "emit_code_comments": False,
            "embedsignature": False,
        },
    ),
)
PYEOF

  local jobs="${EXULTIA_BUILD_JOBS:-$(nproc 2>/dev/null || echo 4)}"
  (
    cd "$stage"
    EXULTIA_BUILD_JOBS="$jobs" "$PYTHON_BIN" setup_c.py build_ext --inplace -j "$jobs" >/dev/null
    for mod in $(find exultia_cli -maxdepth 1 -name '*.py' ! -name '__init__.py' | sort); do
      base="${mod%.py}"
      rm -f "${base}.py" "${base}.c"
    done
    strip --strip-unneeded exultia_cli/*.so 2>/dev/null || strip -s exultia_cli/*.so 2>/dev/null || true
    "$PYTHON_BIN" -m PyInstaller --clean --noconfirm --distpath "$work_dir/dist" --workpath "$work_dir/pyi" exultia.spec >/dev/null
  )

  if "$PYTHON_BIN" -c "import staticx" >/dev/null 2>&1; then
    "$PYTHON_BIN" - "$work_dir/dist/exultia" "$out_dir/exultia" <<'SXEOF'
import os
import sys
import tarfile
import staticx.api
import staticx.elf
import staticx.hooks.pyinstaller

epoch = int(os.environ.get("SOURCE_DATE_EPOCH", "1765655651"))
_orig_addfile = tarfile.TarFile.addfile
_orig_deps = staticx.elf.get_shobj_deps


def _det_addfile(self, tarinfo, fileobj=None):
    tarinfo.mtime = epoch
    tarinfo.uid = 0
    tarinfo.gid = 0
    tarinfo.uname = ""
    tarinfo.gname = ""
    return _orig_addfile(self, tarinfo, fileobj)


def _sorted_deps(*args, **kwargs):
    return sorted(_orig_deps(*args, **kwargs))


tarfile.TarFile.addfile = _det_addfile
staticx.elf.get_shobj_deps = _sorted_deps
staticx.api.get_shobj_deps = _sorted_deps
staticx.hooks.pyinstaller.get_shobj_deps = _sorted_deps

staticx.api.generate(sys.argv[1], sys.argv[2], strip=False, compress=True)
SXEOF
  elif command -v staticx >/dev/null 2>&1; then
    staticx "$work_dir/dist/exultia" "$out_dir/exultia" >/dev/null
  else
    cp "$work_dir/dist/exultia" "$out_dir/exultia"
  fi
  chmod 0755 "$out_dir/exultia"
  sha256sum "$out_dir/exultia"
}

echo "[repro-linux] Building with SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH} PYTHONHASHSEED=${PYTHONHASHSEED}..."
SUM1="$(build_once "$REPO_ROOT/dist" | awk '{print $1}')"
echo "[repro-linux] Build 1 SHA-256: $SUM1  (dist/exultia)"

if [ "$VERIFY_DETERMINISM" -eq 1 ]; then
  TMP_CMP="$(mktemp -d /tmp/exultia-det-XXXXXX)"
  SUM2="$(build_once "$TMP_CMP" | awk '{print $1}')"
  rm -rf "$TMP_CMP"
  echo "[repro-linux] Build 2 SHA-256: $SUM2"
  if [ "$SUM1" != "$SUM2" ]; then
    echo "FAIL: Non-deterministic build output ($SUM1 != $SUM2)" >&2
    exit 1
  fi
  echo "[PASS] Deterministic double-build SHA-256 identical: $SUM1"
fi
