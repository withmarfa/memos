import { execFileSync } from 'node:child_process'
import { appendFileSync, readFileSync } from 'node:fs'
import { pathToFileURL } from 'node:url'

// LICENSE is not inert: the editor build copies it into the app bundle.
export function needsBuild(paths) {
  const inert = (path) =>
    /^(README|AGENTS|CLAUDE|DEVELOPMENT|RELEASING)\.md$/.test(path) ||
    path === '.gitignore' ||
    /^scripts\/check-comments(\.test)?\.sh$/.test(path) ||
    path.startsWith('.codex/')
  return paths.length === 0 || paths.some((path) => !inert(path))
}

// A Swift file that mentions DEBUG compiles differently in Release, so a change to one counts whether the
// mention is in the new file or only in the old one (the last DEBUG condition removed, or the file deleted).
export function needsRelease(paths, read = () => null, readBase = () => null) {
  if (paths.length === 0) return true
  const debugIn = (text) => /\bDEBUG\b/.test(text ?? '')
  const release = (path) =>
    path === 'project.yml' ||
    path.startsWith('Memos.xcodeproj/') ||
    path.startsWith('Config/') ||
    path === 'App/Info.plist' ||
    path === 'App/Memos.entitlements' ||
    path.startsWith('App/Resources/AppIcon.icon/') ||
    path.startsWith('ci_scripts/') ||
    /^scripts\/(archive-testflight|validate-release|render-local-signing)\.sh$/.test(path) ||
    path === 'scripts/upload-testflight.py' ||
    path === '.github/workflows/ci.yml' ||
    path.startsWith('.github/actions/') ||
    (/^(App|Core)\/.*\.swift$/.test(path) && (debugIn(read(path)) || debugIn(readBase(path))))
  return paths.some(release)
}

function changedPaths(range) {
  return execFileSync('git', ['diff', '--name-only', '--no-renames', '-z', range], { encoding: 'utf8' })
    .split('\0')
    .filter(Boolean)
}

function readIfPresent(path) {
  try {
    return readFileSync(path, 'utf8')
  } catch {
    return null
  }
}

// A revision that cannot be read throws, so the caller builds Release; a path missing from a readable
// revision is a file the change adds, and reads as null.
function readAt(rev) {
  const git = (...args) => execFileSync('git', args, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] })
  git('rev-parse', '--verify', `${rev}^{commit}`)
  return (path) => {
    try {
      return git('show', `${rev}:${path}`)
    } catch {
      return null
    }
  }
}

if (
  process.argv[1] &&
  import.meta.url === pathToFileURL(process.argv[1]).href
) {
  const { EVENT, BEFORE, BASE, HEAD, GITHUB_OUTPUT } = process.env
  const real = (sha) => sha && !/^0+$/.test(sha)
  let build = true
  let release = true
  if (EVENT === 'pull_request' && real(BASE) && HEAD) {
    try {
      const paths = changedPaths(`${BASE}...${HEAD}`)
      const mergeBase = execFileSync('git', ['merge-base', BASE, HEAD], { encoding: 'utf8' }).trim()
      build = needsBuild(paths)
      release = needsRelease(paths, readIfPresent, readAt(mergeBase))
    } catch {
      // A range that cannot be read leaves nothing to skip, so everything builds.
    }
  } else if (EVENT === 'push' && real(BEFORE)) {
    try {
      release = needsRelease(changedPaths(`${BEFORE}..HEAD`), readIfPresent, readAt(BEFORE))
    } catch {
      // A rewritten history leaves no range to read, so the build runs.
    }
  }
  appendFileSync(GITHUB_OUTPUT, `build=${build}\nrelease=${release}\n`)
}
