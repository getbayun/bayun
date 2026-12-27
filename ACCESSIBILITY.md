# Accessibility

Accessibility is a requirement in Bayun, not an extra. Our target for the app and the website is [WCAG 2.2](https://www.w3.org/TR/WCAG22/) level AA. [ADR-0063](https://github.com/getbayun/adr/blob/main/decisions/0063-accessibility.md) has the details.

## Where we are now

Bayun is in early development. There is a server with an API, but no app yet, so there is nothing to test with a screen reader and we don't claim to meet WCAG. When the app exists, this page will list what we tested it with and the barriers we know about.

## What we plan for the app

- Every control has a name, a role and a state for screen readers.
- Everything works with a keyboard only, with visible focus.
- The interface works at 200% text size.
- Colour is never the only carrier of information.
- Every gesture has a button that does the same.
- Motion respects the system setting.

Before we close a stage that changes the app, we will go through its main paths with TalkBack, VoiceOver, NVDA and a keyboard only.

## Known limitation

Bayun can't describe the pictures in comics. The app will give the volume, page and progress as text and keep all controls accessible.

## Reporting a barrier

Use the [accessibility barrier form](https://github.com/getbayun/bayun/issues/new?template=accessibility.yml). It also covers the documentation, the command line and the API. You don't have to know WCAG or tell us about your disability.

One person maintains Bayun in their free time, so a reply can take a while.

## Contributing

What a finished feature has to meet is in [CONTRIBUTING.md](CONTRIBUTING.md#accessibility).
