#!/bin/bash
# Builds and installs Jobell as the one copy the system knows about.
#
# Why this exists: an Xcode build registers its DerivedData bundle with LaunchServices, and a
# copy in /Applications registers too. Both carry the identifier com.sbharahap.Jobell, so the
# system holds two registrations for one app and is free to resolve the widget extension and its
# intents to either. That showed up as a second "Jobell" in Launchpad, and as a widget that could
# be running from a build the last install never touched.
#
# So: build, drop the build copy's registration, install, register the installed one, and print
# what is left so a second entry cannot creep back unnoticed.
set -euo pipefail
cd "$(dirname "$0")/.."

LSR=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer

# Regenerate first. project.yml is the source of truth for entitlements and target settings,
# and building without this silently uses whatever the last generate produced - which once left
# the app signed with a sandbox that project.yml had already turned off.
xcodegen generate >/dev/null

# -allowProvisioningUpdates: the iCloud entitlement needs a profile naming the CloudKit
# container, and this lets the build fetch or renew it instead of failing to sign.
xcodebuild -project Jobell.xcodeproj -scheme Jobell -configuration Debug -allowProvisioningUpdates build \
  | grep -E 'error:|warning: .*(deprecated|unused)|BUILD' || true

BUILT=$(xcodebuild -project Jobell.xcodeproj -scheme Jobell -configuration Debug \
  -showBuildSettings 2>/dev/null | awk -F' = ' '/ BUILT_PRODUCTS_DIR/{print $2}' | head -1)

pkill -x Jobell 2>/dev/null || true
sleep 1

"$LSR" -u "$BUILT/Jobell.app" 2>/dev/null || true
rm -rf /Applications/Jobell.app
cp -R "$BUILT/Jobell.app" /Applications/Jobell.app
"$LSR" -f /Applications/Jobell.app

# The widget host caches the extension; without this a fresh build keeps showing the old one.
killall chronod 2>/dev/null || true

echo
echo "registered bundles:"
"$LSR" -dump 2>/dev/null | grep -o '/[^ ]*Jobell[^ ]*\.app' | sort -u | sed 's/^/  /'
# iPhone builds share the bundle id on purpose (one app on two platforms) but cannot run on the
# Mac, so they cannot be where the Mac widget resolves to. Counting them made every install after
# the first simulator build end in a false warning. Placeholders are macOS's stand-ins for an app
# installed on the user's iPhone, and do not run on the Mac either.
COUNT=$("$LSR" -dump 2>/dev/null | grep -o '/[^ ]*Jobell\.app' | grep -v -e '-iphonesimulator/' -e '-iphoneos/' -e '/Placeholders-' | sort -u | wc -l | tr -d ' ')
if [ "$COUNT" != "1" ]; then
  echo
  echo "WARNING: $COUNT copies of Jobell.app are registered. Two registrations of one bundle id"
  echo "means the widget may run from a bundle this install did not write."
  exit 1
fi
echo
echo "installed: /Applications/Jobell.app"
