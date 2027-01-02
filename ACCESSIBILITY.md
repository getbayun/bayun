# Accessibility

Accessibility is a requirement in Bayun, not an extra. Our target for the app and the website is [WCAG 2.2](https://www.w3.org/TR/WCAG22/) level AA. [ADR-0063](https://github.com/getbayun/adr/blob/main/decisions/0063-accessibility.md) has the details.

## Where we are now

Bayun is in early development. There is an app for Android and for browsers, but we don't claim that it meets WCAG, because we haven't gone through all of it by hand yet.

Automatic tests check the web app in CI, with a real server:

- [NVDA](https://www.nvaccess.org) in Chromium signs in, moves between the main places and finds a comic, and the test checks what it says. It doesn't cover the reader yet.
- A keyboard alone signs in, finds a comic, reads it and finds the place again.
- [axe](https://github.com/dequelabs/axe-core) looks for mistakes against WCAG 2.2 AA on the screens.

What we haven't done yet:

- We haven't gone through the main paths of the Android app with TalkBack. We will do it before stage 4 closes ([issue 69](https://github.com/getbayun/bayun/issues/69)).
- As far as we know, nobody who uses a screen reader every day has tried Bayun. If you do, we would like to hear from you.

## What the app has to meet

- Every control has a name, a role and a state for screen readers.
- Everything works with a keyboard only, with visible focus.
- The interface works at 200% text size.
- Colour is never the only carrier of information.
- Every gesture has a button that does the same.
- Motion respects the system setting.

Before we close a stage that changes the app, we will go through its main paths with TalkBack, NVDA and a keyboard only. There is no app for iOS and macOS yet. Before the first one, we will do the same with VoiceOver.

## Known limitation

Bayun can't describe the pictures in comics. The app gives the volume, page and progress as text and keeps all controls accessible.

## Reporting a barrier

Use the [accessibility barrier form](https://github.com/getbayun/bayun/issues/new?template=accessibility.yml). It also covers the documentation, the command line and the API. You don't have to know WCAG or tell us about your disability.

One person maintains Bayun in their free time, so a reply can take a while.

## Contributing

What a finished feature has to meet is in [CONTRIBUTING.md](CONTRIBUTING.md#accessibility).
