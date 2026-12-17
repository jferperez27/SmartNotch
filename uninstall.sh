#!/bin/zsh
# Removes SmartNotch. Your settings and shelf are kept unless you pass --purge.
PURGE=0; [[ "$1" == "--purge" ]] && PURGE=1
pkill -x SmartNotch 2>/dev/null && echo "Quit SmartNotch."
for dir in /Applications "$HOME/Applications"; do
  [[ -d "$dir/SmartNotch.app" ]] && rm -rf "$dir/SmartNotch.app" && echo "Removed $dir/SmartNotch.app"
done
rm -f "$HOME/.local/bin/smartnotch" && echo "Removed the 'smartnotch' command."
# Only remove `run` if it's ours.
if grep -q "SmartNotch dispatcher" "$HOME/.local/bin/run" 2>/dev/null; then
  rm -f "$HOME/.local/bin/run" && echo "Removed the 'run smartnotch' alias."
fi
if (( PURGE )); then
  rm -rf "$HOME/Library/Application Support/SmartNotch" && echo "Removed settings and shelf."
else
  echo "Settings and shelf kept in ~/Library/Application Support/SmartNotch (use --purge to delete)."
fi
echo "If you enabled Launch at Login, also remove SmartNotch in System Settings → General → Login Items."
