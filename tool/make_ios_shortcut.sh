#!/bin/sh
# Builds the "Download with Pulldown" shortcut that the iPhone app offers to add to the Shortcuts
# app (Shortcuts tab > Add to Shortcuts app). Like R Downloader, it sits in every share sheet and
# downloads in the background with Pulldown's "Download Video" action (DownloadVideoIntent),
# saving to Photos; run on its own (Siri, Action Button, home screen) it takes the copied link.
#
# Xcode runs this while building (the "Make Shortcut" step), with the app's bundle ID and team, and
# puts the result in the app. Signing needs a Mac signed in to iCloud; if it fails the build goes
# on, and the button in the app says the shortcut is missing.
#
# usage: sh tool/make_ios_shortcut.sh <output file> <bundle id> <team id>
set -e
out="$1"
bundle="${2:-com.example.pulldown}"
team="${3:-}"
work=$(mktemp -d)
python3 - "$work/unsigned.shortcut" "$bundle" "$team" <<'PY'
import plistlib, sys
out, bundle, team = sys.argv[1:4]
intent = "DownloadVideoIntent"
plistlib.dump({
    "WFWorkflowClientVersion": "2607.0.2",
    "WFWorkflowMinimumClientVersion": 900,
    "WFWorkflowMinimumClientVersionString": "900",
    "WFWorkflowIcon": {"WFWorkflowIconStartColor": 4282601983, "WFWorkflowIconGlyphNumber": 61440},
    "WFWorkflowTypes": ["ActionExtension"],  # = Show in Share Sheet
    "WFWorkflowHasShortcutInputVariables": True,
    "WFWorkflowInputContentItemClasses": ["WFURLContentItem", "WFStringContentItem", "WFSafariWebPageContentItem"],
    "WFWorkflowOutputContentItemClasses": [],
    "WFWorkflowImportQuestions": [],
    "WFQuickActionSurfaces": [],
    # Run without input (Siri, Action Button, home screen): use the clipboard.
    "WFWorkflowNoInputBehavior": {"Name": "WFWorkflowNoInputBehaviorGetClipboard", "Parameters": {}},
    "WFWorkflowActions": [{
        "WFWorkflowActionIdentifier": "%s.%s" % (bundle, intent),
        "WFWorkflowActionParameters": {
            "AppIntentDescriptor": {
                "AppIntentIdentifier": intent,
                "BundleIdentifier": bundle,
                "Name": "Pulldown",
                "TeamIdentifier": team,
            },
            "link": {"Value": {"string": "\ufffc", "attachmentsByRange": {"{0, 1}": {"Type": "ExtensionInput"}}},
                     "WFSerializationType": "WFTextTokenString"},
        },
    }],
}, open(out, "wb"), fmt=plistlib.FMT_BINARY)
PY
mkdir -p "$(dirname "$out")"
shortcuts sign --mode anyone --input "$work/unsigned.shortcut" --output "$out"
chmod 644 "$out"
rm -rf "$work"
echo "Wrote $out"
