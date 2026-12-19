// 把第三方插件登记为“安装自带的依赖”。
//
// 用法：node mark-bundled-plugins.mjs <运行时目录 dsh> <tar包目录>
//
// 桌面版启动时只认两类插件：官方的可选插件清单里的，和用户自己安装进 profile 的。第三方插件只是被
// extend-package-set.mjs 装进了运行时，启动器不会把它的包名接到模块解析里，插件页也不列出它。
// 启动器是沿着 `@deepseek-ai/dsh`（apps/cli）的 package.json 里的依赖关系找包的，所以把三方插件
// 写进这份清单（版本号取自 tar 包），它们就和官方自带的可选插件一样可以被找到、被列出、被打开。
// 必须在 prepare:dsh 之后、核对封印之前运行；改动过的清单由 reseal-runtime.ts 重新封印。
import { execFileSync } from 'node:child_process'
import { existsSync, readFileSync, readdirSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'

const [runtimeDirectory, tarballDirectory] = process.argv.slice(2)
if (runtimeDirectory === undefined || tarballDirectory === undefined) {
  console.error('用法: node mark-bundled-plugins.mjs <运行时目录 dsh> <tar包目录>')
  process.exit(2)
}

const anchor = join(runtimeDirectory, 'node_modules', '@deepseek-ai', 'dsh', 'package.json')
const original = readFileSync(anchor, 'utf8')
const manifest = JSON.parse(original)
const rendered = JSON.stringify(manifest, undefined, 2)
// 原文末尾有没有换行，写回时就保持怎样。
const newline = original === `${rendered}\n` ? '\n' : ''
if (newline === '' && original !== rendered) {
  console.error(`${anchor} 的排版与预期不同，为了不改动无关内容，停止`)
  process.exit(1)
}
manifest.dependencies = { ...manifest.dependencies }

let added = 0
for (const file of readdirSync(tarballDirectory).filter(name => name.endsWith('.tgz')).sort()) {
  const tarball = join(tarballDirectory, file)
  const manifestOfTarball = JSON.parse(execFileSync('tar', ['-xOzf', tarball, 'package/package.json'], { encoding: 'utf8' }))
  const { name, version } = manifestOfTarball
  if (manifest.dependencies[name] !== undefined) {
    console.log(`跳过 ${name}：安装清单里已经有`)
    continue
  }
  if (!existsSync(join(runtimeDirectory, 'node_modules', name, 'package.json'))) {
    console.error(`运行时里找不到 ${name}，不登记`)
    process.exitCode = 1
    continue
  }
  manifest.dependencies[name] = version
  added += 1
  console.log(`登记 ${name}@${version}`)
}

if (added === 0) {
  console.log('没有需要登记的第三方插件')
} else {
  writeFileSync(anchor, `${JSON.stringify(manifest, undefined, 2)}${newline}`)
  console.log(`安装清单登记了 ${added} 个第三方插件`)
}
