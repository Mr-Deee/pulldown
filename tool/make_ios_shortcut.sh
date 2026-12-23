#!/bin/sh
# Builds the "Download with Pulldown" shortcut that the iPhone app offers to add to the Shortcuts
# app (Shortcuts tab > Add to Shortcuts app). It sits in every share sheet and, run on its own,
# takes the copied link. It opens pulldown://add?url=…, and the app asks for the format.
# Needs a Mac signed in to iCloud (for signing). Run from the project root:
#   sh tool/make_ios_shortcut.sh
set -e
# Kept under another extension: something on some Macs removes stray .shortcut files.
out="ios/Runner/DownloadWithPulldown.signedshortcut"
work=$(mktemp -d)
python3 - "$work/unsigned.shortcut" <<'PY'
import plistlib, sys, uuid
encoded = str(uuid.uuid4()).upper()
url = "pulldown://add?url=\ufffc"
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
    "WFWorkflowActions": [
        {"WFWorkflowActionIdentifier": "is.workflow.actions.urlencode",
         "WFWorkflowActionParameters": {
             "UUID": encoded,
             "WFInput": {"Value": {"string": "\ufffc", "attachmentsByRange": {"{0, 1}": {"Type": "ExtensionInput"}}},
                         "WFSerializationType": "WFTextTokenString"}}},
        {"WFWorkflowActionIdentifier": "is.workflow.actions.openurl",
         "WFWorkflowActionParameters": {
             "WFInput": {"Value": {"string": url, "attachmentsByRange": {
                 "{%d, 1}" % url.index("\ufffc"): {"Type": "ActionOutput", "OutputUUID": encoded, "OutputName": "URL Encoded Text"}}},
                         "WFSerializationType": "WFTextTokenString"}}},
    ],
}, open(sys.argv[1], "wb"), fmt=plistlib.FMT_BINARY)
PY
shortcuts sign --mode anyone --input "$work/unsigned.shortcut" --output "$out"
chmod 644 "$out"
rm -rf "$work"
echo "Wrote $out"
