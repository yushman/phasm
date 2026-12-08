#!/usr/bin/env bash
set -euo pipefail

# Builds Vendor/GhosttyKit.xcframework from pinned Ghostty source using
# Lakr233/libghostty-spm's host-managed IO patches plus Phasm's OSC 7501 patch.
#
# Usage:
#   ./Scripts/build-ghosttykit.sh [--universal]
#
# Environment overrides:
#   GHOSTTY_SRC             Path to Ghostty checkout (default: Vendor/ghostty)
#   LIBGHOSTTY_SPM_BUILD    Path to Lakr233/libghostty-spm checkout (default: Vendor/libghostty-spm-build)
#   ZIG_OPTIMIZE            Zig optimize mode (default: ReleaseFast)

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GHOSTTY_SRC="${GHOSTTY_SRC:-$ROOT_DIR/Vendor/ghostty}"
SPM_BUILD_DIR="${LIBGHOSTTY_SPM_BUILD:-$ROOT_DIR/Vendor/libghostty-spm-build}"
SPM_BUILD_REF="${LIBGHOSTTY_SPM_REF:-54ceb7386c124b215b90793d21d7157bfac7e797}"
OSC7501_PATCH="$ROOT_DIR/Scripts/patches/ghostty-osc-7501.patch"
OUTPUT_DIR="$ROOT_DIR/Vendor"
XCFRAMEWORK_OUT="$OUTPUT_DIR/GhosttyKit.xcframework"
UNIVERSAL=0

for arg in "$@"; do
  case "$arg" in
    --universal)
      UNIVERSAL=1
      ;;
    -h|--help)
      sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "Unknown argument: $arg" >&2
      exit 1
      ;;
  esac
done

missing=0
if ! command -v zig >/dev/null 2>&1; then
  echo "Missing prerequisite: zig" >&2
  missing=1
fi
if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "Missing prerequisite: xcodebuild (Xcode.app)" >&2
  missing=1
fi
if [ "$missing" -ne 0 ]; then
  exit 1
fi

if [ ! -f "$OSC7501_PATCH" ]; then
  echo "Missing OSC 7501 patch: $OSC7501_PATCH" >&2
  exit 1
fi

if [ ! -d "$SPM_BUILD_DIR" ]; then
  echo "[*] Cloning Lakr233/libghostty-spm at $SPM_BUILD_REF into $SPM_BUILD_DIR..."
  mkdir -p "$SPM_BUILD_DIR"
  git -C "$SPM_BUILD_DIR" init
  git -C "$SPM_BUILD_DIR" remote add origin https://github.com/Lakr233/libghostty-spm.git
  git -C "$SPM_BUILD_DIR" fetch --depth 1 origin "$SPM_BUILD_REF"
  git -C "$SPM_BUILD_DIR" checkout FETCH_HEAD
fi

GHOSTTY_REF="$(tr -d '[:space:]' < "$SPM_BUILD_DIR/Ghostty.ref")"

if [ ! -d "$GHOSTTY_SRC" ]; then
  echo "[*] Cloning ghostty-org/ghostty at $GHOSTTY_REF into $GHOSTTY_SRC..."
  mkdir -p "$GHOSTTY_SRC"
  git -C "$GHOSTTY_SRC" init
  git -C "$GHOSTTY_SRC" remote add origin https://github.com/ghostty-org/ghostty.git
  git -C "$GHOSTTY_SRC" fetch --depth 1 origin "$GHOSTTY_REF"
  git -C "$GHOSTTY_SRC" checkout FETCH_HEAD
fi

# Install Phasm's OSC 7501 patch into libghostty-spm's patch queue.
cp "$OSC7501_PATCH" "$SPM_BUILD_DIR/Patches/ghostty/9001-osc-7501-program-status.patch"

# Zig's built-in HTTP client fails with 400 Bad Request behind some HTTP/HTTPS
# proxies (e.g. tinyproxy). When a proxy env var is set, pre-populate Zig's
# global cache via curl + `zig fetch <local-file>` so `zig build` stays offline.
if [ -n "${HTTPS_PROXY:-}${HTTP_PROXY:-}${https_proxy:-}${http_proxy:-}" ]; then
  GLOBAL_CACHE_DIR="${ZIG_GLOBAL_CACHE_DIR:-$SPM_BUILD_DIR/build/cache/zig-global}"
  mkdir -p "$GLOBAL_CACHE_DIR"
  echo "[*] Pre-fetching Zig dependencies via curl into $GLOBAL_CACHE_DIR..."
  python3 - "$GHOSTTY_SRC" "$GLOBAL_CACHE_DIR" "$SPM_BUILD_DIR/Patches/ghostty" <<'PY'
import os, re, shutil, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

ghostty_src, global_cache, patches_dir = sys.argv[1:4]
pkg_dir = os.path.join(global_cache, "p")
zig_pkg_dir = os.path.join(ghostty_src, "zig-pkg")
os.makedirs(pkg_dir, exist_ok=True)
os.makedirs(zig_pkg_dir, exist_ok=True)

pair_re = re.compile(
    r'\.url\s*=\s*"(https://[^"]+)"[^{}]*?\.hash\s*=\s*"([^"]+)"',
    re.DOTALL,
)
url_re = re.compile(r'https://deps\.files\.ghostty\.org/[^\s"\')]+|https://github\.com/[^\s"\')]+\.(?:tar\.gz|tar\.xz|zip)')

def collect_from_tree(root):
    found = {}
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [d for d in dirnames if d not in (".git", "zig-out", ".zig-cache")]
        for fn in filenames:
            if fn == "build.zig.zon":
                path = os.path.join(dirpath, fn)
                lines = [l for l in open(path, "r", errors="ignore") if not l.lstrip().startswith("//")]
                text = "".join(lines)
                for url, h in pair_re.findall(text):
                    found[url] = h
    return found

def collect_patch_urls(pdir):
    found = {}
    if os.path.isdir(pdir):
        for fn in os.listdir(pdir):
            if fn.endswith(".md"):
                continue
            path = os.path.join(pdir, fn)
            if os.path.isfile(path):
                text = open(path, "r", errors="ignore").read()
                for url, h in pair_re.findall(text):
                    found[url] = h
    return found

tmpdir = tempfile.mkdtemp(prefix="phasm-zig-fetch-")
seen_urls = set()
try:
    pending = collect_from_tree(ghostty_src)
    for u, h in collect_patch_urls(patches_dir).items():
        pending.setdefault(u, h)

    while pending:
        to_fetch = []
        for url, h in list(pending.items()):
            seen_urls.add(url)
            if h and os.path.isdir(os.path.join(zig_pkg_dir, h)):
                continue
            to_fetch.append((url, h))
        pending = {}
        if not to_fetch:
            break

        def download(item):
            url, h = item
            name = os.path.basename(url.split("?")[0])
            dest = os.path.join(tmpdir, f"{abs(hash(url))}-{name}")
            subprocess.run(["curl", "-fsSL", url, "-o", dest], check=True)
            return url, dest

        with ThreadPoolExecutor(max_workers=6) as ex:
            downloaded = list(ex.map(download, to_fetch))

        env = os.environ.copy()
        env["ZIG_GLOBAL_CACHE_DIR"] = global_cache
        for url, dest in downloaded:
            res = subprocess.run(
                ["zig", "fetch", dest],
                env=env,
                capture_output=True,
                text=True,
                check=True,
            )
            fetched_hash = res.stdout.strip().splitlines()[-1].strip()
            os.remove(dest)
            tarball = os.path.join(pkg_dir, f"{fetched_hash}.tar.gz")
            fetched_path = os.path.join(zig_pkg_dir, fetched_hash)
            if os.path.isfile(tarball) and not os.path.isdir(fetched_path):
                subprocess.run(["tar", "-xzf", tarball, "-C", zig_pkg_dir], check=True)
                entries = os.listdir(fetched_path)
                if len(entries) == 1:
                    inner = os.path.join(fetched_path, entries[0])
                    if os.path.isdir(inner):
                        for name in os.listdir(inner):
                            shutil.move(os.path.join(inner, name), os.path.join(fetched_path, name))
                        os.rmdir(inner)
            if os.path.isdir(fetched_path):
                for sub_url, sub_h in collect_from_tree(fetched_path).items():
                    if sub_url not in seen_urls:
                        pending[sub_url] = sub_h
finally:
    shutil.rmtree(tmpdir, ignore_errors=True)
PY
fi

ARTIFACTS_DIR="$SPM_BUILD_DIR/build/phasm-artifacts"
rm -rf "$ARTIFACTS_DIR"
mkdir -p "$ARTIFACTS_DIR"

echo "[*] Building GhosttyKit.xcframework"
echo "    zig:     $(zig version)"
echo "    ghostty: $GHOSTTY_SRC ($GHOSTTY_REF)"
echo "    output:  $XCFRAMEWORK_OUT"

if [ "$UNIVERSAL" -eq 1 ]; then
  (
    cd "$SPM_BUILD_DIR"
    ./Script/build-platform.sh "$GHOSTTY_SRC" macos "$ARTIFACTS_DIR"
    ./Script/merge-xcframework.sh "$ARTIFACTS_DIR" "$XCFRAMEWORK_OUT"
  )
else
  HOST_ARCH="$(uname -m)"
  case "$HOST_ARCH" in
    arm64) ZIG_TARGET="aarch64-macos" ;;
    x86_64) ZIG_TARGET="x86_64-macos" ;;
    *)
      echo "Unsupported host architecture: $HOST_ARCH" >&2
      exit 1
      ;;
  esac
  (
    cd "$SPM_BUILD_DIR"
    ./Script/build-ghostty.sh "$GHOSTTY_SRC" "$ZIG_TARGET" "$ARTIFACTS_DIR/macosx"
  )
  rm -rf "$XCFRAMEWORK_OUT"
  xcodebuild -create-xcframework \
    -library "$ARTIFACTS_DIR/macosx/lib/libghostty.a" \
    -headers "$ARTIFACTS_DIR/macosx/include" \
    -output "$XCFRAMEWORK_OUT"
fi

echo "[*] Created $XCFRAMEWORK_OUT"
