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

export function needsRelease(paths, read = () => null) {
  if (paths.length === 0) return true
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
    (/^(App|Core)\/.*\.swift$/.test(path) && /\bDEBUG\b/.test(read(path) ?? ''))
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

if (
  process.argv[1] &&
  import.meta.url === pathToFileURL(process.argv[1]).href
) {
  const { EVENT, BEFORE, BASE, HEAD, GITHUB_OUTPUT } = process.env
  const real = (sha) => sha && !/^0+$/.test(sha)
  let build = true
  let release = true
  if (EVENT === 'pull_request' && real(BASE) && HEAD) {
    const paths = changedPaths(`${BASE}...${HEAD}`)
    build = needsBuild(paths)
    release = needsRelease(paths, readIfPresent)
  } else if (EVENT === 'push' && real(BEFORE)) {
    try {
      release = needsRelease(changedPaths(`${BEFORE}..HEAD`), readIfPresent)
    } catch {
      // A rewritten history leaves no range to read, so the build runs.
    }
  }
  appendFileSync(GITHUB_OUTPUT, `build=${build}\nrelease=${release}\n`)
}
