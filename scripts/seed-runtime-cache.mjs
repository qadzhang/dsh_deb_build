// 用国内镜像预置上游运行时的下载缓存（内置 Node、CPython、Python 轮子）。
//
// 背景：上游打包时从 nodejs.org、GitHub Releases、PyPI 下载这些文件，地址写死、没有镜像开关，
// 但缓存是按内容校验值命名的（<缓存目录>/<sha256>），文件在且校验值吻合就不再下载。
// 本脚本按同样的规则从镜像站取文件，逐一按上游锁文件的 SHA-256 核对后写入缓存，不改动源码。
//
// 用法：node seed-runtime-cache.mjs [源码目录] [缓存目录]
//   源码目录：默认取 DSH_SOURCE_DIR 或与本项目同级的 deepseek-harness
//   缓存目录：默认 <源码目录>/apps/desktop/.desktop-build/downloads（上游打包读取的位置）
import { createHash } from 'node:crypto'
import { existsSync, mkdirSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const PROJECT_DIR = dirname(dirname(fileURLToPath(import.meta.url)))
const sourceRoot = process.argv[2] ?? process.env.DSH_SOURCE_DIR ?? join(PROJECT_DIR, '..', 'deepseek-harness')
const cache = process.argv[3] ?? join(sourceRoot, 'apps', 'desktop', '.desktop-build', 'downloads')
const TARGET = 'linux-x64'
const TIMEOUT_MS = 120_000

/** 每类官方地址对应的镜像，按先后顺序尝试，最后回退到官方地址。$1 是官方地址里路径的部分。 */
const MIRRORS = [
  // 内置 Node：阿里云 npmmirror（实测 9 MB/s），其次华为云。
  [/^https:\/\/nodejs\.org\/dist\/(.+)$/u,
    ['https://npmmirror.com/mirrors/node/$1', 'https://mirrors.huaweicloud.com/nodejs/$1']],
  // CPython：阿里云 npmmirror 的二进制镜像可用；华为云的这个路径实测返回 401，留在后面备用。
  [/^https:\/\/github\.com\/astral-sh\/python-build-standalone\/releases\/download\/(.+)$/u,
    ['https://registry.npmmirror.com/-/binary/python-build-standalone/$1', 'https://mirrors.huaweicloud.com/python-build-standalone/$1']],
  // Python 轮子：阿里云 PyPI 镜像，其次清华 TUNA。
  [/^https:\/\/files\.pythonhosted\.org\/packages\/(.+)$/u,
    ['https://mirrors.aliyun.com/pypi/packages/$1', 'https://pypi.tuna.tsinghua.edu.cn/packages/$1']],
]

/** 一个下载地址的全部候选来源：镜像在前，官方地址殿后。 */
function candidates(url) {
  const rule = MIRRORS.find(([pattern]) => pattern.test(url))
  if (rule === undefined) return [url]
  return [...rule[1].map(mirror => url.replace(rule[0], mirror)), url]
}

function digest(bytes) {
  return createHash('sha256').update(bytes).digest('hex')
}

/** 让缓存里出现一份校验值吻合的文件，返回它的来源描述。 */
async function seed(url, sha256) {
  const destination = join(cache, sha256)
  mkdirSync(cache, { recursive: true })
  if (existsSync(destination)) {
    if (digest(readFileSync(destination)) === sha256) return '已在缓存'
    rmSync(destination, { force: true })
  }
  for (const candidate of candidates(url)) {
    const started = Date.now()
    try {
      const response = await fetch(candidate, { signal: AbortSignal.timeout(TIMEOUT_MS) })
      if (!response.ok) { console.log(`  跳过 ${candidate}（HTTP ${String(response.status)}）`); continue }
      const bytes = new Uint8Array(await response.arrayBuffer())
      if (digest(bytes) !== sha256) { console.log(`  跳过 ${candidate}（校验值不符）`); continue }
      const temporary = `${destination}.part`
      writeFileSync(temporary, bytes)
      renameSync(temporary, destination)
      const seconds = (Date.now() - started) / 1000
      return `${candidate}（${(bytes.length / 1048576).toFixed(1)} MB，${(bytes.length / 1048576 / seconds).toFixed(1)} MB/s）`
    } catch (error) {
      console.log(`  跳过 ${candidate}（${error instanceof Error ? error.message : String(error)}）`)
    }
  }
  throw new Error(`全部下载源都失败：${url}`)
}

async function main() {
  const lock = JSON.parse(readFileSync(join(sourceRoot, 'scripts', 'primary-runtime', 'lock.json'), 'utf8'))
  const target = lock.targets[TARGET]
  const assets = [
    [`https://nodejs.org/dist/v${lock.nodeVersion}/node-v${lock.nodeVersion}-${target.nodeArchive}`, target.nodeSha256],
    [`https://github.com/astral-sh/python-build-standalone/releases/download/${lock.pythonRelease}`
      + `/cpython-${lock.pythonVersion}+${lock.pythonRelease}-${target.pythonTarget}-install_only_stripped.tar.gz`, target.pythonSha256],
    ...[...target.wheels, ...lock.wheels].map(wheel => [wheel.url, wheel.sha256]),
  ]
  console.log(`缓存目录：${cache}；共 ${String(assets.length)} 个文件`)
  for (const [url, sha256] of assets) {
    const name = url.split('/').pop() ?? url
    console.log(`${name}：${await seed(url, sha256)}`)
  }
}

await main()
