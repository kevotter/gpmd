#!/usr/bin/env bash
set -euo pipefail

# Build mdview Workspace.app, ad-hoc sign it, and package it as a .dmg and/or .zip.
#
# Usage:
#   packaging/macos/package.sh --binary <path> --arch <x86_64|aarch64|universal> \
#     [--version <ver>] [--out-dir <dir>] [--icon <path>] [--format <both|dmg|zip>]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

APP_NAME="mdview Workspace"
EXECUTABLE="mdview-workspace"
BINARY=""
ARCH=""
VERSION=""
OUT_DIR="${REPO_ROOT}/dist"
ICON_SRC="${REPO_ROOT}/assets/mdview-workspace.png"
FORMAT="both"

usage() {
  sed -n '4,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

read_cargo_version() {
  sed -nE 's/^version[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/p' "${REPO_ROOT}/Cargo.toml" | head -n1
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
  esac
  if [[ -z "${2:-}" || "${2:-}" == --* ]]; then
    echo "Error: missing value for $1" >&2
    exit 1
  fi
  case "$1" in
    --binary) BINARY="$2" ;;
    --arch) ARCH="$2" ;;
    --version) VERSION="$2" ;;
    --out-dir) OUT_DIR="$2" ;;
    --icon) ICON_SRC="$2" ;;
    --format) FORMAT="$2" ;;
    *)
      echo "Error: unknown argument: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
  shift 2
done

if [[ -z "${BINARY}" ]]; then
  echo "Error: --binary is required" >&2
  exit 1
fi
if [[ ! -f "${BINARY}" ]]; then
  echo "Error: binary not found: ${BINARY}" >&2
  exit 1
fi
case "${ARCH}" in
  aarch64) MACH_ARCHS=(arm64) ;;
  x86_64) MACH_ARCHS=(x86_64) ;;
  universal) MACH_ARCHS=(arm64 x86_64) ;;
  *)
    echo "Error: --arch must be aarch64, x86_64, or universal" >&2
    exit 1
    ;;
esac
if [[ -z "${VERSION}" ]]; then
  VERSION="$(read_cargo_version)"
fi
if [[ -z "${VERSION}" ]]; then
  echo "Error: could not determine version; pass --version" >&2
  exit 1
fi
if [[ ! -f "${ICON_SRC}" ]]; then
  echo "Error: icon not found: ${ICON_SRC}" >&2
  exit 1
fi
case "${FORMAT}" in
  both) FORMATS=(dmg zip) ;;
  dmg|zip) FORMATS=("${FORMAT}") ;;
  *)
    echo "Error: invalid --format '${FORMAT}' (expected both, dmg, or zip)" >&2
    exit 1
    ;;
esac

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Error: packaging/macos/package.sh must be run on macOS (requires sips, iconutil, codesign, hdiutil, ditto)." >&2
  exit 1
fi

TOOLS=(sips iconutil codesign python3 plutil lipo)
if [[ "${FORMAT}" != zip ]]; then TOOLS+=(hdiutil); fi
if [[ "${FORMAT}" != dmg ]]; then TOOLS+=(ditto unzip); fi
for tool in "${TOOLS[@]}"; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    echo "Error: required tool not found: ${tool}" >&2
    exit 1
  fi
done

# Keep user-supplied paths out of the option lists of BSD tools.
case "${BINARY}" in -*) BINARY="./${BINARY}" ;; esac
case "${ICON_SRC}" in -*) ICON_SRC="./${ICON_SRC}" ;; esac
case "${OUT_DIR}" in -*) OUT_DIR="./${OUT_DIR}" ;; esac

# Stage on the destination filesystem; only publish after all checks pass.
ARTIFACT="${EXECUTABLE}-macos-${ARCH}"
mkdir -p "${OUT_DIR}"
for ext in "${FORMATS[@]}"; do
  dest="${OUT_DIR}/${ARTIFACT}.${ext}"
  if [[ -L "${dest}" || ( -e "${dest}" && ! -f "${dest}" ) ]]; then
    echo "Error: refusing to replace symlink or non-regular file: ${dest}" >&2
    exit 1
  fi
done
WORK_DIR="$(mktemp -d "${OUT_DIR}/.${EXECUTABLE}.XXXXXXXX")"
trap 'rm -rf "${WORK_DIR}"' EXIT
DMG_STAGE="${WORK_DIR}/dmg-stage"
APP_DIR="${DMG_STAGE}/${APP_NAME}.app"
CONTENTS_DIR="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
ICONSET_DIR="${WORK_DIR}/${EXECUTABLE}.iconset"

mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}" "${ICONSET_DIR}"

# Use the same name for the staged Mach-O and CFBundleExecutable.
cp "${BINARY}" "${MACOS_DIR}/${EXECUTABLE}"
chmod 755 "${MACOS_DIR}/${EXECUTABLE}"
lipo "${MACOS_DIR}/${EXECUTABLE}" -verify_arch "${MACH_ARCHS[@]}"

# Copy documentation assets into bundle Resources
cp "${REPO_ROOT}/LICENSE" "${RESOURCES_DIR}/LICENSE"
cp "${REPO_ROOT}/README.md" "${RESOURCES_DIR}/README.md"

# Generate .icns icon set from PNG source
generate_icon() {
  local size="$1"
  local filename="$2"
  sips -z "${size}" "${size}" "${ICON_SRC}" --out "${ICONSET_DIR}/${filename}" >/dev/null
}

generate_icon 16   "icon_16x16.png"
generate_icon 32   "icon_16x16@2x.png"
generate_icon 32   "icon_32x32.png"
generate_icon 64   "icon_32x32@2x.png"
generate_icon 128  "icon_128x128.png"
generate_icon 256  "icon_128x128@2x.png"
generate_icon 256  "icon_256x256.png"
generate_icon 512  "icon_256x256@2x.png"
generate_icon 512  "icon_512x512.png"
generate_icon 1024 "icon_512x512@2x.png"

iconutil -c icns "${ICONSET_DIR}" -o "${RESOURCES_DIR}/${EXECUTABLE}.icns"

# Keep the complete Cargo version separately: Apple's short version must be X.Y.Z.
python3 - "${SCRIPT_DIR}/Info.plist.template" "${CONTENTS_DIR}/Info.plist" "${VERSION#v}" <<'PY'
import plistlib
import re
import sys

template, output, version = sys.argv[1:]
match = re.fullmatch(
    r"(0|[1-9][0-9]?)\.(0|[1-9][0-9]?)\.(0|[1-9][0-9]?)"
    r"(?:-(alpha|beta|rc)\.([1-9]|[12][0-9]))?"
    r"(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?", version
)
if not match:
    sys.exit("Error: expected X.Y.Z (0-99) with optional -alpha.N, -beta.N or -rc.N (1-29) and +metadata")
major, minor, patch, stage, serial = match.groups()
# CFBundleVersion: positive train, patch, build (at most 4, 2, 2 digits).
# Reserve ordered ranges for alpha (1-29), beta (31-59), rc (61-89) and final (99).
train = int(major) * 100 + int(minor)
if not train:
    sys.exit("Error: macOS build numbers require a version of at least 0.1.0")
build = {"alpha": 0, "beta": 30, "rc": 60, None: 99}[stage] + int(serial or 0)
with open(template, "rb") as src:
    info = plistlib.load(src)
info["CFBundleShortVersionString"] = f"{major}.{minor}.{patch}"
info["CFBundleVersion"] = f"{train}.{patch}.{build}"
info["MDViewWorkspaceVersion"] = version
with open(output, "wb") as dst:
    plistlib.dump(info, dst, sort_keys=False)
PY
plutil -lint "${CONTENTS_DIR}/Info.plist" >/dev/null

# This bundle has a single executable and no nested code to sign.
codesign --force --sign - "${APP_DIR}"
codesign --verify --deep --strict "${APP_DIR}"

if [[ "${FORMAT}" == "both" || "${FORMAT}" == "dmg" ]]; then
  DMG_OUT="${WORK_DIR}/${ARTIFACT}.dmg"
  ln -s /Applications "${DMG_STAGE}/Applications"

  # Retry briefly in case macOS Finder/Spotlight holds the image busy on CI runners.
  attempt=1
  until hdiutil create \
    -volname "${APP_NAME}" \
    -srcfolder "${DMG_STAGE}" \
    -ov \
    -format UDZO \
    "${DMG_OUT}"; do
    if [[ "${attempt}" -ge 3 ]]; then
      echo "Error: hdiutil create failed after ${attempt} attempts" >&2
      exit 1
    fi
    attempt=$((attempt + 1))
    echo "Retrying hdiutil create (attempt ${attempt}/3)..." >&2
    sleep 2
  done
  hdiutil verify "${DMG_OUT}"
fi

if [[ "${FORMAT}" == "both" || "${FORMAT}" == "zip" ]]; then
  ZIP_OUT="${WORK_DIR}/${ARTIFACT}.zip"
  ditto -c -k --keepParent "${APP_DIR}" "${ZIP_OUT}"
  unzip -tq "${ZIP_OUT}"
fi

for ext in "${FORMATS[@]}"; do
  dest="${OUT_DIR}/${ARTIFACT}.${ext}"
  mv -f "${WORK_DIR}/${ARTIFACT}.${ext}" "${dest}"
  echo "Created ${dest}"
done
