---
type: bug
id: BUG-190
title: A site in a browser tab cannot show notifications
status: in-review
severity: high
reporter: Boris Tsekinovsky
created: 2026-12-29
provenance: Created by an AI agent through MarkView
schema: 1
updated: 2026-12-30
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

## Fix

Pull requests #643 (version 8.17.0) and #644 (version 8.17.1), released 2026-12-29 as v8.17.1. A browser tab gives its pages MarkView own `Notification` (`BrowserNotificationScript`, public interfaces only), answered by the tab (`BrowserNotifications`). A site that asks gets a bar in the tab: Allow, Do not Allow, or close it to be asked again; the answer is kept for the site (scheme, host and port) for the whole app, and a bell in the tab toolbar changes it. An allowed site notification is a macOS notification with the site name under the title (`SystemSiteNotifications`); it is shown whatever is in front and stays in Notification Center (8.17.1). A click brings the window and the tab to the front and reaches the page as `click`, a dismissal as `close`. A page an agent is driving gets no question; a tab nobody watches (a QA player) keeps the refusal.

Not possible in an embedded WebKit: Web Push (a notification while no page of the site is open; `PushManager` does not exist), a notification a service worker shows by itself, and the icons and action buttons of a notification.

Checked: hosted tests on the app path with the notification centre replaced at its boundary, and a real page (the MDN to-do list with notifications) in a tab outside the screen. Not checked: the macOS banner itself in the signed, installed app.

## Cause

WebKit gives a page `Notification`, asks the embedding app for the permission through an interface that is not public, and answers "denied" when the app says nothing. It has no public way to show a page notification either: with the permission forced to "granted" in a probe, `new Notification(...)` fired neither `show` nor `error`. So both halves were missing in MarkView: nobody was asked, and nothing could be shown.
