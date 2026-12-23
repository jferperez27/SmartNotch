#!/bin/zsh
# Installs the latest SmartNotch release from https://github.com/jferperez27/SmartNotch
#
#   curl -fsSL https://jferperez27.github.io/SmartNotch/install.sh | zsh
#
# It downloads the release, checks it against the published SHA-256, puts SmartNotch.app in
# Applications and opens it. It never asks for your password. Your settings are kept.

fail() { print -u2 -r -- "SmartNotch wasn't installed: $1"; exit 1; }

main() {
  setopt local_options no_unset pipe_fail
  local releases="https://github.com/jferperez27/SmartNotch/releases"
  [[ "$(uname)" == Darwin ]] || fail "it only runs on a Mac."
  local system="$(sw_vers -productVersion)"
  (( ${system%%.*} >= 14 )) || fail "it needs macOS 14 Sonoma or newer, and this Mac has $system."

  local latest version zip
  latest="$(curl -fsSL -o /dev/null -w '%{url_effective}' "$releases/latest")" || fail "GitHub couldn't be reached."
  version="${latest##*/v}"
  [[ "$version" =~ '^[0-9]+(\.[0-9]+)+$' ]] || fail "the latest version couldn't be found."
  zip="SmartNotch-$version.zip"

  work="$(mktemp -d -t smartnotch)" || fail "a temporary folder couldn't be made."
  trap 'rm -rf "${work:?}"' EXIT
  print -r -- "Downloading SmartNotch $version..."
  curl -fL --progress-bar -o "$work/$zip" "$releases/download/v$version/$zip" || fail "the download stopped."
  curl -fsSL -o "$work/$zip.sha256" "$releases/download/v$version/$zip.sha256" || fail "the checksum couldn't be downloaded."
  local wanted="${$(<"$work/$zip.sha256")%% *}" got="${$(shasum -a 256 "$work/$zip")%% *}"
  [[ -n "$wanted" && "$wanted" == "$got" ]] || fail "the download doesn't match its checksum."
  ditto -x -k "$work/$zip" "$work/new" || fail "the download couldn't be unzipped."
  codesign --verify --deep --strict "$work/new/SmartNotch.app" 2>/dev/null || fail "the app is damaged."

  local folder="${SMARTNOTCH_FOLDER:-/Applications}"
  [[ -w "$folder" ]] || folder="$HOME/Applications"
  mkdir -p "$folder" || fail "$folder couldn't be created."
  local app="$folder/SmartNotch.app"
  # Copy next to the old version first, so a failed copy leaves that one alone.
  rm -rf "$folder/.SmartNotch-new.app"
  ditto "$work/new/SmartNotch.app" "$folder/.SmartNotch-new.app" || fail "it couldn't be copied to $folder."
  if [[ -z "${SMARTNOTCH_NO_OPEN:-}" ]]; then pkill -x SmartNotch && sleep 1; fi
  if [[ -e "$app" ]]; then mv "$app" "$work/old.app" || fail "the old version couldn't be replaced."; fi
  if ! mv "$folder/.SmartNotch-new.app" "$app"; then
    [[ -e "$work/old.app" ]] && mv "$work/old.app" "$app"
    fail "it couldn't be moved into $folder."
  fi
  [[ -n "${SMARTNOTCH_NO_OPEN:-}" ]] || open "$app"
  print -r -- "SmartNotch $version is in $folder. Look up at your notch."
}

main "$@"
