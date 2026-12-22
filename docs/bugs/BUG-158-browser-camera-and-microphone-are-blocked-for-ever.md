---
type: bug
id: BUG-158
title: "Browser: camera and microphone are blocked for every site"
status: in-review
severity: medium
reporter: Boris Tsekinovsky
created: 2026-12-22
provenance: Created by an AI agent through MarkView
schema: 1
---

# Browser: camera and microphone are blocked for every site

## Summary

A page opened in a MarkView browser tab that asks for the camera or the microphone (a video call, a recorder) is refused and shows its own message, for example "Camera and microphone are blocked. Allow them in your browser's site settings." MarkView has no place to allow them. Cause in code: the app has no camera usage description (Info.plist) and no camera entitlement for the hardened runtime, and BrowserSession and BrowserPopup do not answer WebKit's media capture permission request.

## Steps to reproduce

1. Open a browser tab in MarkView
2. Open a site that uses the camera and microphone (a video meeting page) and start a call or a device test
3. The page reports that camera and microphone are blocked

## Expected

The page's request shows a question naming the site and what it asks for (camera, microphone or both); after Allow the page gets the device. A page driven by an agent in the background, or a tab that is not on screen, is refused without a question.

## Actual

The request is refused at once and the page says the devices are blocked.

## Environment

MarkView 7.66.2, macOS 27
