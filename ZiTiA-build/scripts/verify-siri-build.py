#!/usr/bin/env python3
"""Check a built ZiTiA.app's background Siri and Live Activity configuration."""
import json
import plistlib
import sys
from pathlib import Path

app = Path(sys.argv[1])
info = plistlib.loads((app / 'Info.plist').read_bytes())
assert 'audio' in info.get('UIBackgroundModes', []), 'Background audio mode missing'
assert info.get('NSSupportsLiveActivities') is True, 'Live Activities disabled'
assert info.get('NSMicrophoneUsageDescription'), 'Microphone purpose missing'
extension = app / 'PlugIns/CollectionActivityExtension.appex'
ext = plistlib.loads((extension / 'Info.plist').read_bytes())
assert ext['NSExtension']['NSExtensionPointIdentifier'] == 'com.apple.widgetkit-extension'
assert ext['CFBundleIdentifier'].startswith(info['CFBundleIdentifier'] + '.')
for key in ('CFBundleVersion', 'CFBundleShortVersionString', 'MinimumOSVersion'):
    assert ext[key] == info[key], f'App/extension mismatch: {key}'
for bundle in (app, extension):
    metadata = json.loads((bundle / 'Metadata.appintents/extract.actionsdata').read_text())
    for name in ('CollectSongIntent', 'StopCollectingIntent'):
        intent = metadata['actions'][name]
        assert intent['openAppWhenRun'] is False, f'{name} opens app'
        assert intent['supportedModes'] == 1, f'{name} must run in background'
        assert 'com.apple.link.systemProtocol.AudioRecording' in intent['systemProtocols']
        assert 'com.apple.link.systemProtocol.SessionStarting' in intent['systemProtocols']
metadata = json.loads((app / 'Metadata.appintents/extract.actionsdata').read_text())
for name in ('PlayLastDiscoveryIntent', 'StopDiscoveryPreviewIntent'):
    intent = metadata['actions'][name]
    assert intent['openAppWhenRun'] is False, f'{name} opens app'
    assert intent['supportedModes'] == 1, f'{name} must run in background'
    assert 'com.apple.link.systemProtocol.AudioStarting' in intent['systemProtocols']
print('PASS: background audio, Live Activities, extension embedding, versions, and recording/playback intent metadata')
