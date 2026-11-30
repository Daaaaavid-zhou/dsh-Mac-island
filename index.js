/**
 * dsh-mac-island — 宿主侧插件：把仓库自带的 DynamicIsland.app 装好并启起来。
 *
 * 为什么必须走 LaunchServices（open -n）：直接 spawn 可执行文件时，TCC 把这个进程算成
 * DeepSeek Harness 的子进程，日历授权永远是 notDetermined、连授权弹窗都不会出现
 * （对着 tccd 日志调了一整轮才确认）。走 open 启动，授权才算在 DynamicIsland 自己头上。
 *
 * 路由（同源，页面侧可直接 fetch）：
 *   GET  /plugins/dsh-mac-island/status   安装/运行状态
 *   POST /plugins/dsh-mac-island/start    启动灵动岛
 *   POST /plugins/dsh-mac-island/stop     退出灵动岛
 */
import { execFile, spawn } from 'node:child_process'
import { chmod, cp, mkdir, readFile } from 'node:fs/promises'
import { existsSync } from 'node:fs'
import { homedir } from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { promisify } from 'node:util'

const execFileAsync = promisify(execFile)
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms))

const HERE = path.dirname(fileURLToPath(import.meta.url))
const APP_NAME = 'DynamicIsland.app'
const BIN_NAME = 'DynamicIsland'
const BUNDLED_APP = path.join(HERE, 'vendor', APP_NAME)
const BUNDLED_BIN = path.join(BUNDLED_APP, 'Contents', 'MacOS', BIN_NAME)
const INSTALLED_APP = path.join(homedir(), 'Applications', APP_NAME)
const INSTALLED_BIN = path.join(INSTALLED_APP, 'Contents', 'MacOS', BIN_NAME)
const SYSTEM_APP = '/Applications/' + APP_NAME
const SYSTEM_BIN = path.join(SYSTEM_APP, 'Contents', 'MacOS', BIN_NAME)
const PROC_MATCH = APP_NAME + '/Contents/MacOS/' + BIN_NAME
const STATUS_PATH = '/plugins/dsh-mac-island/status'
const START_PATH = '/plugins/dsh-mac-island/start'
const STOP_PATH = '/plugins/dsh-mac-island/stop'

/** 用户自己装的优先（环境变量或 /Applications），插件不动它。 */
const APP_CANDIDATES = [process.env.ISLAND_BIN, SYSTEM_BIN, SYSTEM_APP]
  .filter(value => typeof value === 'string' && value.length > 0)

const state = { lastError: null, startedAt: null }

/** 可执行文件 → .app 包（open 需要包路径）。 */
function appBundle(target) {
  if (target.endsWith('.app')) return target
  const parts = target.split(path.sep)
  const index = parts.lastIndexOf('Contents')
  if (index > 0 && parts[index + 1] === 'MacOS') return parts.slice(0, index).join(path.sep)
  return target
}

async function bundleVersion(appPath) {
  try {
    const plist = await readFile(path.join(appPath, 'Contents', 'Info.plist'), 'utf8')
    const matched = plist.match(/<key>CFBundleShortVersionString<\/key>\s*<string>([^<]+)<\/string>/)
    return matched === null ? '' : matched[1]
  } catch {
    return ''
  }
}

let installing = null

/**
 * 拿到可用的 .app 包路径。
 *
 * 插件包自带 vendor/DynamicIsland.app：没有现成安装就复制到 ~/Applications。
 * 放固定路径的理由和相机插件一样 —— TCC 按 bundle 路径+签名记授权，node_modules 副本
 * 每次重装插件都会被换掉，授权跟着丢；~/Applications 这份是稳定的。
 */
function ensureApp() {
  if (installing === null) {
    installing = installApp().catch(error => {
      installing = null
      throw error
    })
  }
  return installing
}

async function installApp() {
  const external = APP_CANDIDATES.find(candidate => existsSync(candidate))
  if (external !== undefined) return appBundle(external)
  if (!existsSync(BUNDLED_BIN)) {
    if (existsSync(INSTALLED_BIN)) return INSTALLED_APP
    throw new Error('找不到 ' + APP_NAME + '：装到 /Applications，或用环境变量 ISLAND_BIN 指定')
  }
  const [bundledVersion, installedVersion] = await Promise.all([
    bundleVersion(BUNDLED_APP),
    bundleVersion(INSTALLED_APP),
  ])
  const needsCopy = !existsSync(INSTALLED_BIN)
    || (bundledVersion !== '' && installedVersion !== '' && bundledVersion !== installedVersion)
  if (needsCopy) {
    await mkdir(path.dirname(INSTALLED_APP), { recursive: true })
    await cp(BUNDLED_APP, INSTALLED_APP, { recursive: true, force: true })
    await chmod(INSTALLED_BIN, 0o755)
    try {
      await execFileAsync('xattr', ['-dr', 'com.apple.quarantine', INSTALLED_APP])
    } catch {}
  }
  return INSTALLED_APP
}

function alive(pid) {
  if (pid === null || pid === undefined) return false
  try {
    process.kill(pid, 0)
    return true
  } catch {
    return false
  }
}

/** 跑着的灵动岛进程（可能有多个实例，都算）。 */
async function islandPids() {
  try {
    const { stdout } = await execFileAsync('pgrep', ['-f', PROC_MATCH])
    return stdout.split('\n').map(line => Number.parseInt(line.trim(), 10)).filter(pid => Number.isFinite(pid))
  } catch {
    return []
  }
}

async function startIsland() {
  const running = await islandPids()
  if (running.length > 0) return { already: true, pids: running }
  const bundle = await ensureApp()
  const startedAt = Date.now()
  const child = spawn('open', ['-n', bundle], { stdio: ['ignore', 'pipe', 'pipe'] })
  let log = ''
  child.stdout.on('data', chunk => { log += String(chunk) })
  child.stderr.on('data', chunk => { log += String(chunk) })
  const deadline = Date.now() + 8000
  while (Date.now() < deadline) {
    await sleep(120)
    const pids = await islandPids()
    if (pids.length > 0) {
      state.startedAt = new Date().toISOString()
      state.lastError = null
      return { already: false, pids, ms: Date.now() - startedAt }
    }
  }
  const reason = log.trim() === '' ? 'open 没有报错，但 8 秒内没有进程起来' : log.trim()
  state.lastError = '启动失败：' + reason
  throw new Error(state.lastError)
}

async function stopIsland() {
  const pids = await islandPids()
  if (pids.length === 0) return { stopped: 0 }
  for (const pid of pids) {
    try { process.kill(pid, 'SIGTERM') } catch {}
  }
  const deadline = Date.now() + 3000
  while (Date.now() < deadline) {
    await sleep(120)
    if ((await islandPids()).length === 0) return { stopped: pids.length }
  }
  for (const pid of await islandPids()) {
    try { process.kill(pid, 'SIGKILL') } catch {}
  }
  return { stopped: pids.length, killed: true }
}

function sendJson(res, status, payload) {
  const body = Buffer.from(JSON.stringify(payload), 'utf8')
  res.writeHead(status, {
    'content-type': 'application/json; charset=utf-8',
    'content-length': String(body.length),
    'cache-control': 'no-store',
  })
  res.end(body)
}

function errorMessage(error) {
  return String(error && error.message ? error.message : error)
}

async function handleStatus(req, res) {
  const pids = await islandPids()
  const app = await ensureApp().catch(() => null)
  sendJson(res, 200, {
    ok: true,
    installed: app !== null,
    app,
    version: app === null ? '' : await bundleVersion(app),
    running: pids.length > 0,
    pids,
    startedAt: state.startedAt,
    lastError: state.lastError,
    platform: process.platform + '/' + process.arch,
  })
}

async function handleStart(req, res) {
  if (req.method !== 'POST') { sendJson(res, 405, { error: '只支持 POST' }); return }
  try {
    sendJson(res, 200, { ok: true, ...(await startIsland()) })
  } catch (error) {
    sendJson(res, 500, { error: errorMessage(error) })
  }
}

async function handleStop(req, res) {
  if (req.method !== 'POST') { sendJson(res, 405, { error: '只支持 POST' }); return }
  try {
    sendJson(res, 200, { ok: true, ...(await stopIsland()) })
  } catch (error) {
    sendJson(res, 500, { error: errorMessage(error) })
  }
}

export function apply(ctx) {
  const routes = [
    [STATUS_PATH, handleStatus],
    [START_PATH, handleStart],
    [STOP_PATH, handleStop],
  ]
  ctx.inject(['webServer'], webCtx => {
    for (const [route, handler] of routes) {
      webCtx.effect(() => webCtx.webServer.register({
        kind: 'exact',
        path: route,
        handler: (req, res) => { void handler(req, res) },
      }), 'dsh-mac-island: ' + route)
    }
  })
  // 插件装好就该看见岛：默认启动一次；ISLAND_AUTOSTART=0 可以关掉。
  if (process.env.ISLAND_AUTOSTART !== '0') {
    setTimeout(() => {
      void startIsland().catch(error => { state.lastError = errorMessage(error) })
    }, 1200)
  }
}
