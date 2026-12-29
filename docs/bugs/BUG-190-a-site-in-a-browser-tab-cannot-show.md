---
type: bug
id: BUG-190
title: A site in a browser tab cannot show notifications
status: in-progress
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-29
provenance: Created by an AI agent through MarkView
schema: 1
---

# A site in a browser tab cannot show notifications

## Summary

A page in a MarkView browser tab that asks for permission to show notifications is answered "denied" at once, and nobody is asked. WebKit puts the question to the embedding app through an interface the app does not answer, so `Notification.requestPermission()` resolves "denied", `Notification.permission` stays "denied" for the page, and `new Notification(...)` fires `error`. The app also has nothing that would show a page notification: with the permission forced to "granted" in a probe, a notification fires neither `show` nor `error`. Reported by Boris on 2026-12-29 (MarkView 8.14.0): the browser cannot get notifications.

## Steps to reproduce

1. Open a site that offers desktop notifications (a mail, chat or calendar page) in a browser tab.
2. Turn its notifications on, or run `Notification.requestPermission()` on the page.
3. Wait for an event the site notifies about.

## Expected

The tab asks whether the site may show notifications, the answer is remembered for the site, and an allowed site shows macOS notifications; a click on one brings its tab to the front.

## Actual

No question appears. The site reports that notifications are blocked or not supported, and no notification is ever shown. Measured in a plain WKWebView on macOS 27.3: before "default", after the request "denied", `new Notification` gives `error`.

## Environment

MarkView 8.14.0, macOS 27.3
