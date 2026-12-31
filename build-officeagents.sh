#!/bin/zsh
set -u
cd "/Users/cassio/Documents/Xcode Projects/OfficeAgents" || exit 1
LOG="$PWD/officeagents-build.log"
: > "$LOG"
echo "START $(date '+%Y-%m-%d %H:%M:%S')" >> "$LOG"
xcodebuild -project OfficeAgents.xcodeproj -scheme OfficeAgents -configuration Release SYMROOT="$PWD/build" build >> "$LOG" 2>&1
RC=$?
echo "XCODEBUILD_RC=$RC" >> "$LOG"
if [ $RC -ne 0 ]; then echo "BUILD_FAILED" >> "$LOG"; exit $RC; fi
PRODUCT="$PWD/build/Release/OfficeAgents.app"
if [ ! -d "$PRODUCT" ]; then echo "PRODUCT_MISSING $PRODUCT" >> "$LOG"; find "$PWD/build" -maxdepth 3 -name 'OfficeAgents.app' >> "$LOG"; exit 2; fi
DEST="/Users/cassio/Desktop/OfficeAgents.app"
if [ -d "$DEST" ]; then
  OLD="/Users/cassio/.Trash/OfficeAgents-$(date '+%Y%m%d%H%M%S').app"
  mv "$DEST" "$OLD" >> "$LOG" 2>&1 || { echo "TRASH_OLD_FAILED" >> "$LOG"; exit 3; }
  echo "OLD_TO_TRASH $OLD" >> "$LOG"
fi
cp -R "$PRODUCT" "$DEST" >> "$LOG" 2>&1 || { echo "COPY_FAILED" >> "$LOG"; exit 4; }
echo "PRODUCT_BINARY" >> "$LOG"
stat -f '%z %Sm %N' -t '%Y-%m-%d %H:%M:%S' "$PRODUCT/Contents/MacOS/OfficeAgents" >> "$LOG" 2>&1
echo "DESKTOP_BINARY" >> "$LOG"
stat -f '%z %Sm %N' -t '%Y-%m-%d %H:%M:%S' "$DEST/Contents/MacOS/OfficeAgents" >> "$LOG" 2>&1
echo "DONE $(date '+%Y-%m-%d %H:%M:%S')" >> "$LOG"
