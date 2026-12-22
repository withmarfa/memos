# Memos

Little Memos is a native macOS memo app with a bundled InkKit editor and App Intents.

Commands, test plans and CI are in [DEVELOPMENT.md](DEVELOPMENT.md): read it before you build or test. Distribution is in [RELEASING.md](RELEASING.md). Do not repeat them here.

## Conventions

- American English in code, comments, commits and repository files.
- Scoped Conventional Commits, such as `feat(app):`, `fix(editor):` or `chore(ci):`. Present tense, lowercase, short.
- Work on a feature branch and open a pull request. Never push to `main`. Merge only when CI is green, as a squash merge, and delete the branch.
- No absolute paths, machine names, account names, credentials, personal tooling or private notes in any file here. This repository is public.
- No legacy: no compatibility shims, deprecation aliases or historical schema migrations. Explicit conversion between the supported storage modes is a product feature. Removed means gone.
- Releases are patch releases, features included. Propose a minor bump and agree it first, only for something that demands it: a change to the store format or to how the app is installed.
- `project.yml` is the only place for the product name, display name and bundle identifier.
- Keep the README short and user-facing. Development procedures belong in DEVELOPMENT.md or RELEASING.md.

## Comments

The code is the source of truth. A comment says only what the code cannot, and when in doubt, it goes.

A comment stays for these reasons only, each in as few lines as it needs:

1. **A constraint from outside:** behavior of an Apple framework, Xcode, Xcode Cloud, XcodeGen, GitHub Actions, the Marfa Swift package or InkKit that we cannot change. Check the claim for the version in use before you write it (the SDK's `.swiftinterface`, current docs, the package source or a quick test), and name the version or link the source. A claim that cannot be settled cheaply is not written, unless it guards working code. Then one line says what not to replace that code with, and the claim goes to an issue.
2. **A trap the code cannot carry:** an ordering, a lock, a retry, a wait or a workaround that a competent agent reading only the code would "fix" and break. Try a name, a type, an assertion or a test first. In tests, this includes why a wait, an isolation, a sentinel or a fixture shape is needed, and the witness of a test that asserts absence.
3. **A comment a tool requires,** such as a lint suppression with its reason, or a short `// MARK:` that Xcode uses for navigation.

Memos is an app with no public API, so no item gets a doc comment (`///`). A comment that stays is a plain `//` line.

Everything else has a better home: a type, an assertion or a test for what must stay true; Marfa's contract (`conformance/spec/` in withmarfa/marfa) for what Marfa promises; the issue for why it was built and what is left; the pull request for how a change was made and a reviewer's question; this file for a convention or trap across the repository.

So never: narration or restating, history ("previously", "used to be"), our issue or pull request numbers, people, `TODO` or `FIXME` (file an issue), a paragraph where one line does, or text this file already holds, such as the store rules under Store.

The `Changes` job runs `scripts/check-comments.sh`, which fails on some of these in added lines, such as `///` or an issue number. It cannot catch everything this section bans, so review holds the rest.

## Layout

- `CLAUDE.md` is a symlink to this file. Edit `AGENTS.md` and leave the link.
- `project.yml` is the XcodeGen source. `Memos.xcodeproj` and the shared schemes are generated and committed for Xcode Cloud; regenerate and commit them together, because CI rejects differences.
- `Core/` holds the memo model and the store, and `App/` the rest of the app.
- `editor/` hosts `@withmarfa/inkkit`, built into one offline HTML file during the app build. [editor/BRIDGE.md](editor/BRIDGE.md) defines the message protocol.

## Development builds

- Debug builds are **Memos Dev**, with their own name, icon, bundle identity, URL scheme, keychain service, preferences, store and global shortcuts, so they never touch or collide with an installed copy. Keep it so.
- Build and open the Debug app with `scripts/build_and_run.sh`. It refuses to rebuild while the Debug app runs, so check that nobody is using it before you quit it.
- Never replace or quit the installed app to test. `scripts/screenshots.sh` prepares sample content for screenshots; it is not the isolated launcher.
- Use disposable memos for UI checks.
- The checkout builds without a signing team. Never commit signing identifiers or hand-edit generated configuration.

## Testing

- A suite that opens a window carries the `.opensWindows` trait (`Tests/OpensWindows.swift`). It skips unless `MEMOS_WINDOW_TESTS=1`, so a local run of the `Unit` plan puts nothing on screen.
- UI tests and window suites take over the screen, keyboard and clipboard. Run them only in an isolated GUI session on a machine nobody is using, never on an occupied workstation.
- Unit tests do not prove window behavior; exercise changed focus, windows and shortcuts in a real session.
- Tests never read the keychain: `MARFA_API_URL` and `MARFA_API_KEY` stand in for a sign-in.
- Public pull requests use hosted CI only; never attach a persistent personal runner.

## Store

`LibraryStore` implements `MemoStore` over internal JSON, Markdown files or a Marfa working copy (`MarfaMemoStore`), chosen by a committed storage manifest. The app and App Intents share it and its process-shared lock.

- **No typed text is ever lost.** This is the invariant every rule below serves, and `TextInterleavingTests` replays random sequences of events against it. When a text's fate is unknown, keep both: a duplicate, never a loss. Text is given up only at a sign-out without copying that shows it.
- **Keep the `MemoStore` protocol small** so another store can stand behind it. Do not add fields for sync, tags, folders, refused writes or conflicted copies.
- **A change of storage** converts the whole library, verifies it, then switches the manifest atomically. The previous storage stays as the recovery copy. Each Markdown copy is a new folder, never inside the current one; a folder's name means nothing to the store.
- **An action in Settings answers with a toast in Settings** (`AppModel.settingsToast`). The memo window's banner (`textWarning`) is only for what happened to text being typed.

### Which text wins

- **`TextRule.decide` decides every write over text another place may have changed.** No path decides on its own: the app's save, a refused, held or deleted-elsewhere edit, a move into Marfa, and Append to Memo all use it or keep to its answer.
  - The texts match, or only the other side changed: nothing is sent.
  - Only this side changed: it is written.
  - Both changed, or the other side no longer holds the memo or won't take the text: the other side's text stays and this side's becomes a separate memo.
- **A side changed when its text differs from the text both last held.** When that is unknown, a differing text counts as changed on both sides. File times and server clocks never decide.
- **`TextRule.unsent` is the only reader of text in the queue.** Everything that asks what the queue holds goes through it, so a move out carries every memo's newest typed text in whatever order drains, answers and the freeze come.
- **A write Marfa may still take stays the memo's text:** one not yet answered, or blocked on the sign-in or a spent key. A dead write, or one blocked for any other reason, is held back, and its text becomes a memo of its own unless a later edit was typed over it.
- **"Typed over" is decided by queue numbers, not clocks.** The copy shows a refused edit only until the refusal is recorded, so a later edit covers it only when its `seq` is at or below `answeredAfterSeq`.
- **After a server restore the core puts back the last confirmed body,** and the copy shows it over the texts already waiting. Nothing queued after it was typed over those, so keep them apart: the newest even once Marfa took it, because a put-back edit replaces it there.
- **Let go of a queued write only once its text, or a later one typed over it, is kept or taken by Marfa.** Withdrawing a held write puts back the row Marfa holds, so never do it while a later text may still be sent. A memo whose text couldn't be kept keeps its writes in the queue until a later try.
- **A kept edit's memo takes an ID made from the write,** so a relaunch before the write is let go of doesn't keep the edit twice.

### Memos in Marfa

- **Every active `core.note` of the chosen tier is a memo,** whatever its tags. The type is fixed: Settings offers only the place (Library or Feed) and the tags for new memos, which go only on memos that Memos creates. The tag `favorite` marks a favorite and is never a listing filter.
- **A title set in another app stays.** An edit rewrites `title` only when the item has none or it still equals `Memo.title(for:)` of the previous body.
- **An edit goes on the version read** (`items.updateAsRead`), so Marfa merges it when the row has moved on.
- **Once the store starts, every write goes through its one marfa-swift `CopyDriver`.** Before that, as while moving into Marfa, writes and fills go straight to the copy. The driver answers `.clearedByApp`, so a relaunch finds every answer the store hasn't read.
- **Changing the place moves nothing in Marfa.** Fill the copy for the new tier first, then swap the manifest and the open store's place in one step, so a copy that can't be filled changes nothing. A fill that fails after it started has cleared the copy, and a crash can leave it holding the other tier: the store fills it again for the manifest's place, Settings says so, and moving out refuses until that is done.
- **A memo whose create Marfa refused stays a memo,** whatever the place. It lives only in the queue: the editor shows why, a change sends it again under its ID, a move out copies it, and deleting it is permanent.
- **A conflicted copy** is a memo Marfa makes when an edit clashes with another writer's, tagged `conflicted-copy` with a `derived-from` edge to the original. The app marks it and names the original, and never offers or accepts the tag for new memos. It is not a problem to report in Settings.
- **An image is an item other devices may still show,** so the app never deletes one.

### When Marfa refuses or can't be reached

- **Marfa's state never stops the library.** With no server, or a keychain that can't be read, the copy opens offline and Settings shows the problem. Wherever memos still open while the store needs a sign-in, the window asks for one.
- **A fill refused for its key stops later fills** until the key is taken again or the person signs in. Any other failed fill waits before the next, longer each time.
- **An expired copy answers no reads or writes.** Say why in Memos' own plain words, never the core's, and in the window, never as an alert for a save or read nobody asked for.
- **Text the store can't take stays on screen,** and closing or quitting is refused unless the person saves it as a Markdown file in `Unsaved Text`. It never holds up a sign-out without copying: it goes to the same folder, and the toast says so.
- **Settings counts what can't be sent, by why** (`MarfaStatus.stuck`), apart from what can still go (`waiting`). Whether a write can go, and which write it waits behind, is the driver's answer (`CopyDriver.standings(of:)`): never work it out here.
- **A refused or held delete, or change to tags or images, is let go of once Settings has shown it,** so the memo then shows what Marfa holds. Decide that from the verdict, not the standing. A delete refused because the item is already gone did its job, and is never told or counted.
- **A write on a spent key is released under a fresh key by the driver,** without a sign-in. That is safe because the old key holds an answer that applied none of the write. It happens once for each write while the store is open, so a server that spends the fresh key too can't loop the drains; Settings then counts it and never lets go of it.
- **A write held for another instance (`instanceChanged`) is never released or withdrawn,** and stays counted. Only the local export on a move out reads its text. Text typed after it is a new edit for the instance now there.

### Moving, signing out and deleting

- **Moving in** fills the copy first, and refuses offline or when a retired library can't be read. A memo that Marfa doesn't show here gets a new ID, because a create must never name an ID Marfa may hold out of sight. Items only in Marfa stay.
- **Moving out** freezes the copy, then copies every memo with its newest queued text, and refuses if any text would be left only in the retired copy (`textLeftBehind`). Text held for another instance is exported only when Marfa answers with the same instance the copy was filled from.
- **Signing out without copying** loses exactly the writes it showed, and refuses if anything else has become unsent or an earlier retired library exists. A copy that can't be removed stays as the retired library.
- **Deleting moves a memo to a Trash,** and the confirmation says it can be restored.
  - A Markdown file goes to the Mac's Trash.
  - The library inside Memos keeps its own Trash for 30 days, with copies of the images, beside the app's first store file so that it outlives a change of storage.
  - In Marfa the Trash is Marfa's own, read online. Memos offers no permanent delete, because that takes `items.purge`, a permission it doesn't ask for.
  - A memo deleted before Marfa had its text is in no Trash of Marfa's, so a move out carries it into the new storage's Trash.

## Distribution

- The app ships through TestFlight and the App Store with the Xcode Cloud Release workflow, started by a `vX.Y.Z` tag on `main`. Use a manual archive only as a fallback. [RELEASING.md](RELEASING.md) has the steps, and says when a release is complete.
- There is no command line tool. Do not add one.
- Do not restore a direct-app updater, TextPad code, document registration or transitional integration. Preserve existing library paths.

## Shared editor integration

- InkKit owns Markdown preservation, editable tables, clipboard conversion and optional managed images. Keep native storage and document lifecycle in this app.
- Await a fresh, scoped snapshot before any action that depends on current text. A script failure must retain the document and the clipboard.
- Tests here check the package facade. Engine regression tests belong in the InkKit repository.

## Code Review Rules

Report only a real problem: one that breaks the issue's acceptance criteria, a rule written in this file (quote it) or correctness, and say how it fails: the input, state or step, and what goes wrong. If you cannot say how it fails, it is not a finding. Leave formatting, lint and anything CI catches to CI, and skip any convention that is not written down. Check the whole tree, not only the diff, and name each finding by the check it breaks.

- **Done.** What the pull request claims is true, the change was run for real in the conditions it will meet and not only compiled, and new behavior has a test that was seen failing first. A test that asserts absence has a witness: the same path with the condition removed produces the thing.
- **True.** A comment, doc, instruction file or contract statement the change touches or leaves untrue is a finding, fixed in the same change. A claim of completeness ("all callers updated") is checked by searching, not accepted.
- **Comments.** A comment that Comments bans is a finding, and so is an explanation added to answer a review: the answer belongs in the pull request. So is a cut comment that guarded a trap or an outside constraint.
- **Keep what people made.** A refused, failed or uncertain write is kept where the person can get it back, never dropped or rolled over newer work.
