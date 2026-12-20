#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# Repo Nexus (rnex) — Standalone Zero-Dependency Installer
# https://github.com/unoxen/repo-nexus
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/unoxen/repo-nexus/main/scripts/install.sh | sh
#   wget -qO- https://raw.githubusercontent.com/unoxen/repo-nexus/main/scripts/install.sh | sh
# ============================================================================
set -e

if [ -t 1 ]; then
  _G='\033[0;32m' _Y='\033[1;33m' _C='\033[0;36m' _BOLD='\033[1m' _DIM='\033[2m' _NC='\033[0m'
else
  _G='' _Y='' _C='' _BOLD='' _DIM='' _NC=''
fi

REPO_URL="${RNEX_REPO_URL:-https://github.com/unoxen/repo-nexus}"
TAR_URL="${RNEX_TAR_URL:-https://github.com/unoxen/repo-nexus/archive/refs/heads/main.tar.gz}"
INSTALL_DIR="${RNEX_INSTALL_DIR:-$HOME/.local/share/repo-nexus}"
BIN_DIR="${RNEX_BIN_DIR:-$HOME/.local/bin}"

_is_unsafe_install_dir() {
  case "${1:-}" in
    ""|"/"|"."|"$HOME"|"/usr"|"/usr/local"|"/opt"|"/opt/homebrew"|"/etc"|"/var"|"/tmp"|"/private/tmp"|"$HOME/.local"|"$HOME/.local/bin"|-*|*"
"*)
      return 0
      ;;
  esac
  return 1
}

if _is_unsafe_install_dir "$INSTALL_DIR"; then
  printf 'Error: Refusing unsafe INSTALL_DIR "%s"\n' "$INSTALL_DIR" >&2
  exit 1
fi
case "$BIN_DIR" in
  ""|-*|*"
"*)
    printf 'Error: Refusing unsafe BIN_DIR "%s"\n' "$BIN_DIR" >&2
    exit 1
    ;;
esac

printf '\n%b==>%b Installing Repo Nexus (rnex)...\n' "$_C" "$_NC"

while case "$INSTALL_DIR" in */) [ "$INSTALL_DIR" != "/" ] ;; *) false ;; esac; do
  INSTALL_DIR="${INSTALL_DIR%/}"
done
_inst_parent="$(dirname -- "$INSTALL_DIR")"
mkdir -p -- "$_inst_parent" "$BIN_DIR"
_inst_parent="$(cd -P -- "$_inst_parent" 2>/dev/null && pwd -P)"
INSTALL_DIR="${_inst_parent}/$(basename -- "$INSTALL_DIR")"
BIN_DIR="$(cd -P -- "$BIN_DIR" 2>/dev/null && pwd -P)"
if _is_unsafe_install_dir "$INSTALL_DIR"; then
  printf 'Error: Refusing unsafe canonical INSTALL_DIR "%s"\n' "$INSTALL_DIR" >&2
  exit 1
fi

_tmp_dir="$(mktemp -d)"
trap 'rm -rf "${_tmp_dir:?}"' EXIT
trap 'rm -rf "${_tmp_dir:?}"; exit 130' INT
trap 'rm -rf "${_tmp_dir:?}"; exit 143' TERM
_src_dir="$_tmp_dir/src"

_script_root=""
if [ -z "${RNEX_REPO_URL:-}" ] && [ -z "${RNEX_TAR_URL:-}" ] && [ "${RNEX_FORCE_TAR:-0}" != "1" ] && [ -f "$0" ]; then
  _cand_root="$(cd -P -- "$(dirname -- "$0")/.." 2>/dev/null && pwd -P || true)"
  if [ -n "$_cand_root" ] && [ -f "$_cand_root/rnex" ] && [ -f "$_cand_root/lib/core.sh" ]; then
    _script_root="$_cand_root"
  fi
fi

_need_tar=0
if [ -n "${RNEX_INSTALL_SRC_DIR:-}" ] && [ -d "$RNEX_INSTALL_SRC_DIR" ]; then
  _src_dir="$(cd -P -- "$RNEX_INSTALL_SRC_DIR" 2>/dev/null && pwd -P)"
elif [ -d "$REPO_URL" ]; then
  _src_dir="$(cd -P -- "$REPO_URL" 2>/dev/null && pwd -P)"
elif [ -n "$_script_root" ]; then
  _src_dir="$_script_root"
elif [ "${RNEX_FORCE_TAR:-0}" != "1" ] && command -v git >/dev/null 2>&1; then
  printf '    %bFetching runtime assets via git...%b\n' "$_DIM" "$_NC"
  _clean_repo_url="${REPO_URL%/}"
  case "$_clean_repo_url" in
    -*) printf 'Error: Refusing unsafe REPO_URL "%s"\n' "$REPO_URL" >&2; exit 1 ;;
  esac
  _clone_url="${_clean_repo_url%.git}.git"
  if ! git clone -c core.hooksPath=/dev/null --depth 1 --quiet -- "$_clone_url" "$_src_dir" 2>/dev/null; then
    rm -rf "${_src_dir:?}"
    if [ -n "${RNEX_REPO_URL:-}" ] && [ -z "${RNEX_TAR_URL:-}" ]; then
      printf 'Error: Failed to clone custom RNEX_REPO_URL "%s".\n' "$RNEX_REPO_URL" >&2
      exit 1
    fi
    _need_tar=1
  fi
else
  if [ -n "${RNEX_REPO_URL:-}" ] && [ -z "${RNEX_TAR_URL:-}" ]; then
    printf 'Error: Cannot fetch custom RNEX_REPO_URL "%s" without git (set RNEX_TAR_URL explicitly).\n' "$RNEX_REPO_URL" >&2
    exit 1
  fi
  _need_tar=1
fi

if [ "$_need_tar" -eq 1 ]; then
  printf '    %bDownloading latest archive via curl/wget...%b\n' "$_DIM" "$_NC"
  case "$TAR_URL" in
    -*) printf 'Error: Refusing unsafe TAR_URL "%s"\n' "$TAR_URL" >&2; exit 1 ;;
  esac
  _tmp_tar="$_tmp_dir/repo.tar.gz"
  if [ -f "$TAR_URL" ]; then
    cp -- "$TAR_URL" "$_tmp_tar"
  elif command -v curl >/dev/null 2>&1; then
    curl -fsSL --connect-timeout 15 --max-time 120 -o "$_tmp_tar" -- "$TAR_URL"
  elif command -v wget >/dev/null 2>&1; then
    wget -T 30 -O "$_tmp_tar" -- "$TAR_URL"
  else
    printf 'Error: curl, wget, or git is required to install Repo Nexus.\n' >&2
    exit 1
  fi
  mkdir -p "$_src_dir"
  tar -xzf "$_tmp_tar" -C "$_src_dir" --strip-components=1
fi

if [ ! -f "$_src_dir/rnex" ] || [ ! -f "$_src_dir/lib/core.sh" ]; then
  printf 'Error: Source directory "%s" is missing rnex or lib/core.sh.\n' "$_src_dir" >&2
  exit 1
fi

case "$_src_dir" in
  "$INSTALL_DIR"/*)
    printf 'Error: Refusing INSTALL_DIR "%s" that is an ancestor of source "%s".\n' "$INSTALL_DIR" "$_src_dir" >&2
    exit 1
    ;;
esac

if [ "$_src_dir" != "$INSTALL_DIR" ]; then
  if [ -L "$INSTALL_DIR" ]; then
    printf 'Error: Refusing symlinked INSTALL_DIR "%s"\n' "$INSTALL_DIR" >&2
    exit 1
  fi
  if [ -d "$INSTALL_DIR" ]; then
    _dir_has_entries=0
    for _ie in "$INSTALL_DIR"/* "$INSTALL_DIR"/.[!.]* "$INSTALL_DIR"/..?*; do
      if [ -e "$_ie" ] || [ -L "$_ie" ]; then
        _dir_has_entries=1
        break
      fi
    done
    if [ "$_dir_has_entries" -eq 1 ] && [ ! -f "$INSTALL_DIR/rnex" ]; then
      printf 'Error: Refusing to install into non-empty non-rnex directory "%s"\n' "$INSTALL_DIR" >&2
      exit 1
    fi
  fi

  _stage_dir="$(mktemp -d "${_inst_parent}/.rnex-install.XXXXXX")"
  trap 'rm -rf "${_tmp_dir:?}" "${_stage_dir:-}"' EXIT
  trap 'rm -rf "${_tmp_dir:?}" "${_stage_dir:-}"; exit 130' INT
  trap 'rm -rf "${_tmp_dir:?}" "${_stage_dir:-}"; exit 143' TERM
  cp "$_src_dir/rnex" "$_stage_dir/rnex"
  [ -f "$_src_dir/package.json" ] && cp "$_src_dir/package.json" "$_stage_dir/package.json"
  for _asset in lib templates plugins skills; do
    if [ -d "$_src_dir/$_asset" ]; then
      cp -R "$_src_dir/$_asset" "$_stage_dir/$_asset"
    fi
  done
  rm -rf "${_stage_dir:?}/plugins"/*/tests 2>/dev/null || true
  chmod +x "$_stage_dir/rnex"
  if [ ! -f "$_stage_dir/rnex" ] || [ ! -f "$_stage_dir/lib/core.sh" ]; then
    printf 'Error: Staged directory missing required runtime files.\n' >&2
    exit 1
  fi

  _bak_dir=""
  if [ -d "$INSTALL_DIR" ]; then
    _bak_dir="${_inst_parent}/.rnex-backup.$$"
    rm -rf "${_bak_dir:?}" 2>/dev/null || true
    mv "$INSTALL_DIR" "$_bak_dir"
  fi
  if ! mv "$_stage_dir" "$INSTALL_DIR"; then
    [ -n "$_bak_dir" ] && [ -d "$_bak_dir" ] && mv "$_bak_dir" "$INSTALL_DIR" 2>/dev/null || true
    printf 'Error: Atomic replacement of "%s" failed.\n' "$INSTALL_DIR" >&2
    exit 1
  fi
  [ -n "$_bak_dir" ] && [ -d "$_bak_dir" ] && rm -rf "${_bak_dir:?}" 2>/dev/null || true
fi
rm -rf "${_tmp_dir:?}"

chmod +x "$INSTALL_DIR/rnex"
if [ "$BIN_DIR" != "$INSTALL_DIR" ]; then
  ln -sf "$INSTALL_DIR/rnex" "$BIN_DIR/rnex"
fi
ln -sf "$INSTALL_DIR/rnex" "$BIN_DIR/repo-nexus"

printf '%b[✓]%b Successfully installed %brnex%b and %brepo-nexus%b into %b%s%b\n\n' \
  "$_G" "$_NC" "$_BOLD" "$_NC" "$_BOLD" "$_NC" "$_BOLD" "$BIN_DIR" "$_NC"

case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *)
    printf '%bNote:%b %s is not in your current PATH.\n' "$_Y" "$_NC" "$BIN_DIR"
    printf 'Add it to your shell profile (~/.zshrc or ~/.bashrc):\n'
    printf "  export PATH=\"%s:\$PATH\"\n\n" "$BIN_DIR"
    ;;
esac
