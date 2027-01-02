#!/bin/sh
# claudux installer — install without npm.
#
# Quick start:
#   curl -fsSL https://raw.githubusercontent.com/firstbitelabsllc/claudux/main/install.sh | sh
#
# Or pin a branch/tag/commit (fails loudly if the ref doesn't exist):
#   curl -fsSL https://raw.githubusercontent.com/firstbitelabsllc/claudux/main/install.sh | CLAUDUX_REF=<branch|tag|sha> sh
#
# What it does: fetches claudux into ~/.local/share/claudux (git clone, or a
# tarball download if git is absent) and symlinks bin/claudux onto your PATH.
# Re-running it updates an existing install in place. No npm, no registry.
set -eu

REPO="firstbitelabsllc/claudux"
REF="${CLAUDUX_REF:-main}"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/claudux"
BIN_DIR="$HOME/.local/bin"
GIT_URL="https://github.com/$REPO.git"
# codeload's /archive/<ref> resolves branches, tags, and commit SHAs alike.
TARBALL_URL="https://github.com/$REPO/archive/$REF.tar.gz"

info() { printf '%s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

# --- validate CLAUDUX_REF before passing it to git or URLs ---
validate_ref() {
  if [ "$#" -gt 0 ]; then
    ref_val="$1"
  else
    ref_val="$REF"
  fi
  [ -n "$ref_val" ] || die "CLAUDUX_REF must not be empty."
  case "$ref_val" in
    -*|/*|*/|*//*|*..*|*@\{*|*.|*.lock|*[![:alnum:]._/-]*)
      die "Invalid CLAUDUX_REF='$ref_val': must be a safe git branch, tag, or commit SHA."
      ;;
  esac
}

# --- prerequisite: Node.js 18+ (claudux uses node for deterministic hashing) ---
check_node() {
  have node || die "Node.js 18+ is required but 'node' was not found. Install Node 18 or newer, then re-run this installer."
  node_major=$(node -v 2>/dev/null | sed 's/^v//' | cut -d. -f1)
  case "$node_major" in
    '' | *[!0-9]*) die "Could not parse a Node.js version from '$(node -v 2>/dev/null)'." ;;
  esac
  if [ "$node_major" -lt 18 ]; then
    die "Node.js 18+ is required. Found $(node -v). Please upgrade Node and re-run."
  fi
  info "Node.js $(node -v) detected."
}

# --- fetch (or update) the source tree ---
install_source() {
  validate_ref "$REF"
  [ ! -L "$DATA_DIR" ] || die "Refusing to install into symlink: $DATA_DIR"
  parent_dir=$(dirname "$DATA_DIR")
  mkdir -p "$parent_dir"
  if have git; then
    if [ -d "$DATA_DIR/.git" ]; then
      info "Updating claudux in $DATA_DIR ..."
      if git -C "$DATA_DIR" fetch --quiet --depth 1 origin -- "$REF" 2>/dev/null \
        || git -C "$DATA_DIR" fetch --quiet origin -- "$REF"; then
        git -C "$DATA_DIR" reset --hard --quiet FETCH_HEAD
      else
        die "Could not fetch CLAUDUX_REF='$REF' from $REPO. The ref may not exist, or the network or credentials failed (check: git ls-remote --heads --tags $GIT_URL). Leaving existing install untouched."
      fi
    else
      info "Cloning $REPO ($REF) into $DATA_DIR ..."
      rm -rf "$DATA_DIR"
      if [ "$REF" = "main" ]; then
        git clone --quiet --depth 1 --branch "$REF" "$GIT_URL" "$DATA_DIR"
      else
        # A pinned ref must install that ref or fail - never silently fall back to main.
        git clone --quiet --depth 1 --branch "$REF" "$GIT_URL" "$DATA_DIR" 2>/dev/null || {
          rm -rf "$DATA_DIR"
          git clone --quiet "$GIT_URL" "$DATA_DIR"
          if git -C "$DATA_DIR" fetch --quiet origin -- "$REF" 2>/dev/null \
            && git -C "$DATA_DIR" checkout --quiet FETCH_HEAD; then
            :
          else
            rm -rf "$DATA_DIR"
            die "CLAUDUX_REF='$REF' does not exist in $REPO (check: git ls-remote --heads --tags $GIT_URL). Refusing to silently install main."
          fi
        }
      fi
    fi
  elif have curl; then
    have tar || die "Found curl but not tar; cannot extract the download. Install git or tar and re-run."
    info "Downloading $REPO ($REF) tarball (git not found) ..."
    tmp=$(mktemp -d)
    stage_dir=$(mktemp -d "$parent_dir/.claudux-stage.XXXXXX")
    trap 'rm -rf "$tmp" "$stage_dir"' EXIT INT TERM
    curl -fsSL "$TARBALL_URL" -o "$tmp/claudux.tar.gz" || die "Download failed: $TARBALL_URL"
    tar -xzf "$tmp/claudux.tar.gz" -C "$tmp" || die "Failed to extract the claudux tarball."
    extracted=$(find "$tmp" -maxdepth 1 -type d -name 'claudux-*' | head -n 1)
    [ -n "$extracted" ] || die "Could not locate the extracted claudux directory."
    [ -f "$extracted/bin/claudux" ] || die "Install incomplete: extracted archive is missing bin/claudux."
    cp -R "$extracted"/. "$stage_dir"/ || die "Failed to stage extracted claudux files."
    chmod +rwx,o-w "$stage_dir"
    backup_dir=""
    if [ -e "$DATA_DIR" ]; then
      backup_dir="$parent_dir/.claudux-backup.$$"
      rm -rf "$backup_dir"
      mv "$DATA_DIR" "$backup_dir" || die "Failed to back up existing install at $DATA_DIR."
    fi
    if mv "$stage_dir" "$DATA_DIR"; then
      [ -n "$backup_dir" ] && rm -rf "$backup_dir"
    else
      if [ -n "$backup_dir" ] && [ -e "$backup_dir" ]; then
        mv "$backup_dir" "$DATA_DIR" 2>/dev/null || true
      fi
      die "Failed to move staged install into $DATA_DIR."
    fi
    rm -rf "$tmp"
    trap - EXIT INT TERM
  else
    die "Need either git or curl to fetch claudux. Install one and re-run."
  fi
  [ -f "$DATA_DIR/bin/claudux" ] || die "Install incomplete: $DATA_DIR/bin/claudux is missing."
}

# --- symlink the entry point onto PATH ---
link_bin() {
  mkdir -p "$BIN_DIR"
  chmod +x "$DATA_DIR/bin/claudux"
  ln -sf "$DATA_DIR/bin/claudux" "$BIN_DIR/claudux"
  info "Linked $BIN_DIR/claudux -> $DATA_DIR/bin/claudux"
}

# --- verify the installed binary matches the installed package ---
verify() {
  [ -f "$DATA_DIR/package.json" ] || die "Install incomplete: $DATA_DIR/package.json is missing."

  if package_version=$(node -e '
const fs = require("node:fs");
const numeric = "(?:0|[1-9][0-9]*)";
const prerelease = "(?:0|[1-9][0-9]*|[0-9A-Za-z-]*[A-Za-z-][0-9A-Za-z-]*)";
const semver = new RegExp(
  "^" + numeric + "\\." + numeric + "\\." + numeric +
  "(?:-" + prerelease + "(?:\\." + prerelease + ")*)?" +
  "(?:\\+[0-9A-Za-z-]+(?:\\.[0-9A-Za-z-]+)*)?$"
);

let manifest;
try {
  manifest = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
} catch {
  process.exit(1);
}

if (typeof manifest.version !== "string" || !semver.test(manifest.version)) {
  process.exit(1);
}

process.stdout.write(manifest.version);
' "$DATA_DIR/package.json" 2>/dev/null); then
    :
  else
    die "Install verification failed: package.json does not contain a valid semantic version."
  fi

  capture_marker=$(printf '\037')
  if captured_output=$("$DATA_DIR/bin/claudux" --version 2>&1 && printf '\037'); then
    :
  else
    die "Install verification failed: '$DATA_DIR/bin/claudux --version' exited nonzero."
  fi

  case "$captured_output" in
    *"$capture_marker") installed_output=${captured_output%"$capture_marker"} ;;
    *) die "Install verification failed while reading '$DATA_DIR/bin/claudux --version'." ;;
  esac

  expected_output="claudux $package_version"
  newline=$(printf '\n_')
  newline=${newline%_}
  case "$installed_output" in
    "$expected_output"|"$expected_output$newline") ;;
    *) die "Install verification failed: '$DATA_DIR/bin/claudux --version' must output exactly '$expected_output'." ;;
  esac

  info "Installed: $expected_output"
}

# --- tell the user how to reach it if PATH is missing the bin dir ---
path_hint() {
  case ":${PATH:-}:" in
    *":$BIN_DIR:"*) return 0 ;;
  esac
  case "$(basename "${SHELL:-/bin/sh}")" in
    zsh)  rc="$HOME/.zshrc" ;;
    bash) rc="$HOME/.bashrc" ;;
    *)    rc="$HOME/.profile" ;;
  esac
  warn "$BIN_DIR is not on your PATH."
  info "Add this to $rc, then restart your shell:"
  # Intentional literal: the user pastes $HOME/$PATH verbatim into their rc file.
  # shellcheck disable=SC2016
  info '    export PATH="$HOME/.local/bin:$PATH"'
}

main() {
  validate_ref "$REF"
  info "Installing claudux (ref: $REF) — no npm required."
  check_node
  install_source
  link_bin
  verify
  path_hint
  info ""
  info "Next steps:"
  info "  cd into any repo, then run:  claudux update"
  info "  It scans your code and generates a VitePress docs site with Claude or Codex."
}

main "$@"
