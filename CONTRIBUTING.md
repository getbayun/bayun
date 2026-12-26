# Contributing to Bayun

Bayun is in the planning phase. Feedback on the plan is welcome. Code contributions make sense once stage 0 is done.

## Clean room rules

Bayun is written from scratch. These rules cover every server or app with a similar purpose, whatever its license. Examples are Komga, Kavita, Audiobookshelf, BookOrbit, Stump and Grimmory.

**You may use:**

- public websites and user documentation
- public API documentation
- file format specifications
- the behaviour of a running app, such as your own installation or a demo

**You may not use:**

- source code of those projects, including snippets in issues, pull requests and posts
- descriptions of how they are implemented, including automatic repository summaries
- their icons, texts, screen layouts or API names

If you have read or written code for one of those projects, say so in an issue before you work on a related area. We will find a part of Bayun where it doesn't matter.

Libraries that we use as dependencies are different: you may read their code.

## AI tools

The same rules apply. Give the tool our own specification, never a request to do something "like project X". You are responsible for what you submit.

## Before you write code

1. Describe the need in your own words in an issue.
2. If the need came from outside, add the source to `PROVENANCE.md`.
3. If it involves a design decision, propose an ADR in [adr](https://github.com/getbayun/adr) first. Implementation starts after the ADR is accepted.
4. Mention the ADR number in the pull request.

## Code

- Write clear, readable code. Simple beats clever.
- Keep rules separate from I/O so that they can be tested.
- Every bug fix comes with a test that fails without it.
- Don't commit books, comics or recordings as test files. Generate them or use public domain works.

## Accessibility

Accessibility is a requirement. A feature is finished when it works with a screen reader, with a keyboard only and at 200% text size, and when colour isn't the only carrier of information.

## Language

Code, comments, commits, issues and pull requests are in English. Plain English is best, and it doesn't have to be perfect.

## Licenses

Your contribution is licensed under the license of the files you change. See [LICENSING.md](LICENSING.md). There is no contributor license agreement.
