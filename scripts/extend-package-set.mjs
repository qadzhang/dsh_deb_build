// 把第三方插件 tar 包加入已准备好的 Desktop 软件包集合。
//
// 用法：node extend-package-set.mjs <软件包集合目录> <tar包目录>
//   软件包集合目录：apps/desktop/.desktop-build/targets/linux-x64/package-set
//                  （由 pnpm run prepare:packages 生成，含 desktop-packages.json 和 desktop-packages/）
// 必须在 prepare:packages 之后、prepare:dsh 之前运行；已在集合中的包会跳过。
import { createHash } from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { copyFileSync, readFileSync, readdirSync, statSync, writeFileSync } from 'node:fs'
import { basename, join } from 'node:path'

const [packageSetDirectory, tarballDirectory] = process.argv.slice(2)
if (packageSetDirectory === undefined || tarballDirectory === undefined) {
  console.error('用法: node extend-package-set.mjs <软件包集合目录> <tar包目录>')
  process.exit(2)
}

const descriptorPath = join(packageSetDirectory, 'desktop-packages.json')
const descriptor = JSON.parse(readFileSync(descriptorPath, 'utf8'))
const packages = [...descriptor.packages]
const known = new Set(packages.map(entry => entry.name))

for (const file of readdirSync(tarballDirectory).filter(name => name.endsWith('.tgz')).sort()) {
  const tarball = join(tarballDirectory, file)
  const manifest = JSON.parse(execFileSync('tar', ['-xOzf', tarball, 'package/package.json'], { encoding: 'utf8' }))
  if (known.has(manifest.name)) {
    console.log(`跳过 ${manifest.name}：已在软件包集合中`)
    continue
  }
  const destination = join(packageSetDirectory, 'desktop-packages', file)
  copyFileSync(tarball, destination)
  const body = readFileSync(destination)
  packages.push({
    name: manifest.name,
    version: manifest.version,
    file: basename(file),
    bytes: statSync(destination).size,
    integrity: `sha512-${createHash('sha512').update(body).digest('base64')}`,
  })
  known.add(manifest.name)
  console.log(`加入 ${manifest.name}@${manifest.version}（${file}）`)
}

// 仓库读取清单时要求包按名称排序。
packages.sort((left, right) => left.name.localeCompare(right.name))
writeFileSync(descriptorPath, `${JSON.stringify({ schemaVersion: 1, packages }, undefined, 2)}\n`, { mode: 0o600 })
console.log(`软件包集合现有 ${packages.length} 个包`)
