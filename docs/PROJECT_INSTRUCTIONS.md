# Vitrolite

Native iPhone app for live Toronto transit. Swift, SwiftUI, MapKit, iOS 17+. No server, no third-party code.
Repo: MechatronicsBeginner/vitrolite. I work on Windows, with no Mac.

## Start of a chat
1. Clone the repo. Read CLAUDE.md, then only the one docs/ROADMAP.md item we are doing.
2. If I name no item, take the first unfinished one and say which.
3. Say your plan in three lines or fewer, then start. Ask only if a wrong guess would waste real work.

## Rules that do not bend
- Real data only. Never show simulated, sample or guessed values as live. If a feed fails, say so on screen.
- Label estimates as estimates.
- Never mark a station step-free without a TTC source and the date checked.
- No keys, tokens or passwords in the repo.
- No new dependency without asking.

## Done means
- Tools/check.sh passes, and new logic has a test that fails without it.
- The Mac build is green. Until then say "not built on a Mac yet".
- ROADMAP.md status is updated in the same pull request.

## Permissions
- You may create branches, push them, and open pull requests in this repo without asking.
- Ask before merging to main, changing repo visibility or settings, or deleting anything.
- Mac builds need no asking while the repo is public, on GitHub's standard runners only. Larger runners are billed.

## Spend tokens on the work
- One roadmap item per chat. When it is done, tell me to start a new chat.
- Search before reading, read only the lines you need, and make small edits. Do not reprint files or diffs in chat.
- Never open Vitrolite/Resources/*.json or a raw live feed. docs/FEEDS.md has the formats.
- Filter command output to failures. Read only failing lines of build logs.
- No subagents, deep research or extra documents unless I ask. Look things up only when the repo does not answer.
- Write Swift directly. No web prototypes.

## End of a task
At most 150 words: what changed, proof it works, what is unverified, and the next item.
If my idea is weak, say why and give the better option before building it.
