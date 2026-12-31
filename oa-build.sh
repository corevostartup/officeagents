#!/bin/zsh
set -u
PROJ="$HOME/Documents/Xcode Projects/OfficeAgents"
LOG="$PROJ/oa-build.log"
: > "$LOG"
exec > >(tee -a "$LOG") 2>&1
echo "START $(date '+%Y-%m-%d %H:%M:%S')"
OLD_SIZE=$(stat -f %z "$HOME/Desktop/OfficeAgents.app/Contents/MacOS/OfficeAgents" 2>/dev/null || echo none)
echo "OLD_SIZE $OLD_SIZE"
xcodebuild -project "$PROJ/OfficeAgents.xcodeproj" -scheme OfficeAgents -configuration Release -derivedDataPath "$PROJ/build" build 2>&1 | tail -n 30
BUILD_STATUS=${pipestatus[1]}
echo "BUILD_STATUS $BUILD_STATUS"
if [[ "$BUILD_STATUS" != "0" ]]; then echo "RESULT FAILED"; exit 1; fi
PRODUCT="$PROJ/build/Build/Products/Release/OfficeAgents.app"
if [[ ! -d "$PRODUCT" ]]; then echo "RESULT NO_PRODUCT"; find "$PROJ/build/Build/Products" -maxdepth 2 -name '*.app' 2>/dev/null; exit 1; fi
TS=$(date '+%Y%m%d-%H%M%S')
if [[ -d "$HOME/Desktop/OfficeAgents.app" ]]; then mv "$HOME/Desktop/OfficeAgents.app" "$HOME/.Trash/OfficeAgents-old-$TS.app"; echo "OLD_TRASHED OfficeAgents-old-$TS.app"; fi
cp -R "$PRODUCT" "$HOME/Desktop/OfficeAgents.app"
PROD_SIZE=$(stat -f %z "$PRODUCT/Contents/MacOS/OfficeAgents")
NEW_SIZE=$(stat -f %z "$HOME/Desktop/OfficeAgents.app/Contents/MacOS/OfficeAgents")
NEW_MTIME=$(stat -f '%Sm' -t '%Y-%m-%d %H:%M:%S' "$HOME/Desktop/OfficeAgents.app/Contents/MacOS/OfficeAgents")
echo "PROD_SIZE $PROD_SIZE"
echo "NEW_SIZE $NEW_SIZE"
echo "NEW_MTIME $NEW_MTIME"
if [[ "$PROD_SIZE" == "$NEW_SIZE" ]]; then echo "RESULT OK"; else echo "RESULT SIZE_MISMATCH"; fi
echo "END $(date '+%Y-%m-%d %H:%M:%S')"
