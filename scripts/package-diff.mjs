// 列出运行时目录里有、但没有进入打包结果（app.asar 及其 unpacked 目录）的文件。
//
// 用法：node package-diff.mjs <运行时目录> <app.asar> [包内前缀]
//   运行时目录：apps/desktop/.desktop-build/targets/linux-x64/dsh
//   app.asar：  apps/desktop/.desktop-build/targets/linux-x64/unsigned-artifacts/linux-unpacked/resources/app.asar
//   包内前缀：  运行时在包内的位置，默认 dsh
//
// 每行输出一个相对路径；没有输出表示全部文件都已进入包内。
// 直接解析 asar 的头部索引，不依赖其他库。

import { closeSync, openSync, readSync } from 'node:fs'
import { readdirSync, statSync } from 'node:fs'
import { join, relative } from 'node:path'

const [runtimeRoot, asarPath, prefix = 'dsh'] = process.argv.slice(2)
if (runtimeRoot === undefined || asarPath === undefined) {
  console.error('用法: node package-diff.mjs <运行时目录> <app.asar> [包内前缀]')
  process.exit(2)
}

// asar 开头是三个带长度的字段：对象头长度、头部总长、JSON 字符串长度；JSON 从第 16 字节开始。
const handle = openSync(asarPath, 'r')
let header
try {
  const sizes = Buffer.alloc(16)
  readSync(handle, sizes, 0, 16, 0)
  const json = Buffer.alloc(sizes.readUInt32LE(12))
  readSync(handle, json, 0, json.length, 16)
  header = JSON.parse(json.toString('utf8'))
} finally {
  closeSync(handle)
}

const packaged = new Set()
function visit(node, name) {
  for (const [child, value] of Object.entries(node.files ?? {})) {
    const path = name === '' ? child : `${name}/${child}`
    // 标记为 unpacked 的条目不在 asar 内，而在旁边的 app.asar.unpacked 目录里，同样算已打包。
    if (value.files !== undefined) visit(value, path)
    else packaged.add(path)
  }
}
visit(header.files?.[prefix] ?? {}, '')

const onDisk = []
function walk(directory) {
  for (const entry of readdirSync(directory)) {
    const path = join(directory, entry)
    if (statSync(path).isDirectory()) walk(path)
    else onDisk.push(relative(runtimeRoot, path).split('\\').join('/'))
  }
}
walk(runtimeRoot)

for (const path of onDisk.sort()) {
  if (!packaged.has(path)) console.log(path)
}
