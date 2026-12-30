#!/bin/zsh
# Makes background.tiff, background-notarized.tiff and DS_Store, the look of the disk image window.
# Finder writes the layout, so this needs a desktop session. Usage: layout.sh "build/Splash Button.app"
set -e
here=${0:A:h}
temporary=$(mktemp -d /tmp/layout.XXXXXX)   # not in the folder of the user: Finder saves this path
volume="/Volumes/Splash Button"
[[ -e $volume ]] && { echo "Eject $volume first"; exit 1 }

swiftc -o $temporary/background $here/background.swift
for kind in "" notarized; do
    $temporary/background 1 $temporary/1.png $kind
    $temporary/background 2 $temporary/2.png $kind
    tiffutil -cathidpicheck $temporary/1.png $temporary/2.png -out $here/background${kind:+-$kind}.tiff
done

hdiutil create -quiet -size 20m -fs HFS+ -volname "Splash Button" $temporary/layout.dmg
hdiutil attach -quiet -noautoopen $temporary/layout.dmg
trap 'hdiutil detach -quiet $volume; rm -rf $temporary' EXIT
mkdir $volume/.background
cp $here/background.tiff $volume/.background/
cp -R $1 $volume/
ln -s /Applications $volume/Applications

osascript <<'END'
tell application "Finder"
	tell disk "Splash Button"
		open
		set current view of container window to icon view
		set toolbar visible of container window to false
		set statusbar visible of container window to false
		set bounds of container window to {200, 120, 840, 568}
		set options to icon view options of container window
		set arrangement of options to not arranged
		set icon size of options to 128
		set text size of options to 13
		set background picture of options to file ".background:background.tiff"
		set position of item "Splash Button.app" of container window to {170, 170}
		set position of item "Applications" of container window to {470, 170}
		close
		open
		delay 2
		close
	end tell
end tell
END
# Finder writes the layout late, at the latest when the volume goes away.
sleep 2
hdiutil detach -quiet $volume
hdiutil attach -quiet -readonly -nobrowse $temporary/layout.dmg
# Finder also saves the ID of the startup disk. This repository is public, so blank all IDs; the window does not need them.
perl -pe 'BEGIN { binmode STDIN; binmode STDOUT } s/[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}/00000000-0000-0000-0000-000000000000/g' \
    < $volume/.DS_Store > $here/DS_Store
for record in Iloc icvp bwsp; do
    grep -aq $record $here/DS_Store || { echo "Finder did not save the layout ($record)"; exit 1 }
done
