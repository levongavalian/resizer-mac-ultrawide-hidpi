#!/bin/sh
# Removes Resizer. Run:  sh uninstall.sh
pkill -x Resizer 2>/dev/null && sleep 1
for d in /Applications "$HOME/Applications"; do
    [ -d "$d/Resizer.app" ] && mv "$d/Resizer.app" "$HOME/.Trash/" && echo "Moved $d/Resizer.app to the Trash"
done
defaults delete local.resizer.app >/dev/null 2>&1
echo "Resizer removed. (If you turned on Open at Login, it disappears from Login Items on its own.)"
