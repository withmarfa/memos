import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { test } from 'node:test'
import { fileURLToPath } from 'node:url'
import { needsBuild, needsRelease } from './ci-scope.mjs'

test('prose, agent environment settings and ignore rules need no build', () => {
  assert.equal(needsBuild(['README.md', 'RELEASING.md', '.gitignore']), false)
  assert.equal(needsBuild(['AGENTS.md', '.codex/environments/environment.toml']), false)
})

test('the comment check runs in Changes and needs no build', () => {
  assert.equal(
    needsBuild(['scripts/check-comments.sh', 'scripts/check-comments.test.sh']),
    false,
  )
})

test('any source, workflow or script change keeps the lanes', () => {
  assert.equal(needsBuild(['README.md', 'App/MainView.swift']), true)
  assert.equal(needsBuild(['.github/workflows/ci.yml']), true)
  assert.equal(needsBuild(['scripts/ci-scope.mjs']), true)
  assert.equal(needsBuild(['editor/src/main.ts']), true)
})

test('a file the build reads keeps the lanes', () => {
  assert.equal(needsBuild(['LICENSE']), true)
})

test('an empty diff keeps the lanes', () => {
  assert.equal(needsBuild([]), true)
})

test('signing, distribution and Release-only inputs need the Release build', () => {
  for (const path of [
    'project.yml',
    'Memos.xcodeproj/project.pbxproj',
    'Memos.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved',
    'Config/Signing.xcconfig',
    'App/Info.plist',
    'App/Memos.entitlements',
    'App/Resources/AppIcon.icon/icon.json',
    'ci_scripts/ci_post_clone.sh',
    'scripts/archive-testflight.sh',
    'scripts/validate-release.sh',
    'scripts/render-local-signing.sh',
    'scripts/upload-testflight.py',
    '.github/workflows/ci.yml',
    '.github/actions/release-app/action.yml',
  ]) {
    assert.equal(needsRelease([path]), true, path)
  }
})

test('ordinary source, editor, tests and prose skip the Release build', () => {
  for (const path of [
    'App/MainView.swift',
    'Core/Memo.swift',
    'Tests/MemoTests.swift',
    'UITests/MemosUITests.swift',
    'TestPlans/Full.xctestplan',
    'App/Resources/AppIconDEV.icon/icon.json',
    'App/Resources/Assets.xcassets/Contents.json',
    'editor/src/main.ts',
    'editor/pnpm-lock.yaml',
    'scripts/ci-scope.mjs',
    'scripts/build_and_run.sh',
    '.github/workflows/release.yml',
    'README.md',
    'LICENSE',
  ]) {
    assert.equal(needsRelease([path]), false, path)
  }
})

test('one release path among ordinary ones needs the Release build', () => {
  assert.equal(needsRelease(['App/MainView.swift', 'App/Info.plist']), true)
})

test('Swift that mentions DEBUG needs the Release build', () => {
  const read = (path) => ({
    'App/Shell/Hotkeys.swift': '#if DEBUG\nlet a = 1\n#else\nlet a = 2\n#endif\n',
    'App/Store/Guarded.swift': '#if !DEBUG\nlet a = 1\n#endif\n',
    'App/Plain.swift': 'let debugger = 1\nlet DEBUGGER = 2\n',
  })[path] ?? null
  assert.equal(needsRelease(['App/Shell/Hotkeys.swift'], read), true)
  assert.equal(needsRelease(['App/Store/Guarded.swift'], read), true)
  assert.equal(needsRelease(['App/Plain.swift'], read), false)
  assert.equal(needsRelease(['App/Removed.swift'], read), false)
  assert.equal(needsRelease(['Tests/Hotkeys.swift'], () => '#if DEBUG'), false)
})

test('Swift that had DEBUG before the change needs the Release build', () => {
  const base = (path) => ({ 'App/Shell/Hotkeys.swift': '#if DEBUG\nlet a = 1\n#endif\n' })[path] ?? null
  assert.equal(needsRelease(['App/Shell/Hotkeys.swift'], () => 'let a = 1\n', base), true)
  assert.equal(needsRelease(['App/Shell/Hotkeys.swift'], () => null, base), true)
  assert.equal(needsRelease(['App/Other.swift'], () => 'let a = 1\n', base), false)
  assert.equal(needsRelease(['Tests/Hotkeys.swift'], () => 'let a = 1\n', () => '#if DEBUG'), false)
})

test('an empty diff needs the Release build', () => {
  assert.equal(needsRelease([]), true)
})

const script = fileURLToPath(new URL('./ci-scope.mjs', import.meta.url))

function scope(env, cwd = process.cwd()) {
  const dir = mkdtempSync(join(tmpdir(), 'ci-scope-'))
  const output = join(dir, 'output')
  try {
    execFileSync(process.execPath, [script], {
      cwd,
      stdio: ['ignore', 'pipe', 'ignore'],
      env: { PATH: process.env.PATH, GITHUB_OUTPUT: output, ...env },
    })
    return readFileSync(output, 'utf8').trim().replaceAll('\n', ' ')
  } finally {
    rmSync(dir, { recursive: true })
  }
}

function repoWith(files) {
  const repo = mkdtempSync(join(tmpdir(), 'ci-scope-repo-'))
  const git = (...args) => execFileSync('git', ['-C', repo, '-c', 'user.name=t', '-c', 'user.email=t@example.invalid', ...args], { encoding: 'utf8' }).trim()
  git('init', '-q')
  const commit = (changes) => {
    for (const [path, content] of Object.entries(changes)) {
      mkdirSync(join(repo, dirname(path)), { recursive: true })
      writeFileSync(join(repo, path), content)
    }
    git('add', '-A')
    git('commit', '-q', '-m', 'c')
    return git('rev-parse', 'HEAD')
  }
  return { repo, git, commit, base: commit(files) }
}

test('a manual run or a push with no usable range builds everything', () => {
  assert.equal(scope({ EVENT: 'workflow_dispatch' }), 'build=true release=true')
  assert.equal(scope({ EVENT: 'push' }), 'build=true release=true')
  assert.equal(scope({ EVENT: 'push', BEFORE: '0'.repeat(40) }), 'build=true release=true')
  const { repo } = repoWith({ 'README.md': 'a' })
  try {
    assert.equal(scope({ EVENT: 'push', BEFORE: 'f'.repeat(40) }, repo), 'build=true release=true')
  } finally {
    rmSync(repo, { recursive: true })
  }
})

test('a push builds Release only for a change that needs it', () => {
  const { repo, commit, base } = repoWith({ 'App/A.swift': 'let a = 1\n', 'project.yml': 'a\n' })
  try {
    commit({ 'App/A.swift': 'let a = 2\n' })
    assert.equal(scope({ EVENT: 'push', BEFORE: base }, repo), 'build=true release=false')
    commit({ 'project.yml': 'b\n' })
    assert.equal(scope({ EVENT: 'push', BEFORE: base }, repo), 'build=true release=true')
  } finally {
    rmSync(repo, { recursive: true })
  }
})

test('a pull request reads its own diff and the checked-out Swift', () => {
  const { repo, commit, base } = repoWith({ 'App/A.swift': 'let a = 1\n', 'README.md': 'a\n' })
  try {
    const prose = commit({ 'README.md': 'b\n' })
    assert.equal(scope({ EVENT: 'pull_request', BASE: base, HEAD: prose }, repo), 'build=false release=false')
    const plain = commit({ 'App/A.swift': 'let a = 2\n' })
    assert.equal(scope({ EVENT: 'pull_request', BASE: base, HEAD: plain }, repo), 'build=true release=false')
    const debug = commit({ 'App/A.swift': '#if DEBUG\nlet a = 3\n#endif\n' })
    assert.equal(scope({ EVENT: 'pull_request', BASE: base, HEAD: debug }, repo), 'build=true release=true')
  } finally {
    rmSync(repo, { recursive: true })
  }
})

test('removing the last DEBUG condition, or deleting a file that had one, builds Release', () => {
  const { repo, git, commit, base } = repoWith({
    'App/A.swift': '#if DEBUG\nlet a = 1\n#endif\n',
    'App/B.swift': '#if DEBUG\nlet b = 1\n#endif\n',
    'App/C.swift': 'let c = 1\n',
  })
  try {
    const removed = commit({ 'App/A.swift': 'let a = 1\n' })
    assert.equal(scope({ EVENT: 'pull_request', BASE: base, HEAD: removed }, repo), 'build=true release=true')
    assert.equal(scope({ EVENT: 'push', BEFORE: base }, repo), 'build=true release=true')
    git('rm', '-q', 'App/B.swift')
    git('commit', '-q', '-m', 'd')
    const deleted = git('rev-parse', 'HEAD')
    assert.equal(scope({ EVENT: 'pull_request', BASE: removed, HEAD: deleted }, repo), 'build=true release=true')
    git('rm', '-q', 'App/C.swift')
    git('commit', '-q', '-m', 'e')
    assert.equal(scope({ EVENT: 'pull_request', BASE: deleted, HEAD: git('rev-parse', 'HEAD') }, repo), 'build=true release=false')
  } finally {
    rmSync(repo, { recursive: true })
  }
})

test('a pull request whose base cannot be read builds everything', () => {
  const { repo, base } = repoWith({ 'README.md': 'a\n' })
  try {
    assert.equal(scope({ EVENT: 'pull_request', BASE: 'f'.repeat(40), HEAD: base }, repo), 'build=true release=true')
  } finally {
    rmSync(repo, { recursive: true })
  }
})
