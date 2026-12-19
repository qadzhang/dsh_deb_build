// 逐文件比较两个 app.asar，报告新增、删除和内容不同的文件。用于确认两次打包结果是否一致。
//
// 用法：node compare-asar.mjs <源码目录> <旧的 app.asar> <新的 app.asar>
//   源码目录：DeepSeek Harness 仓库根目录（用来加载 electron-builder 自带的 asar 读取库）
//   app.asar 的位置：<electron-builder 输出目录>/linux-unpacked/resources/app.asar

import { createRequire } from 'node:module'
import { createHash } from 'node:crypto'
import { join } from 'node:path'

const [sourceDirectory, oldPath, newPath] = process.argv.slice(2)
if (sourceDirectory === undefined || oldPath === undefined || newPath === undefined) {
  console.error('用法: node compare-asar.mjs <源码目录> <旧的 app.asar> <新的 app.asar>')
  process.exit(2)
}
const require = createRequire(join(sourceDirectory, 'apps', 'desktop', 'package.json'))
const { readAsar } = require('app-builder-lib/out/asar/asar.js')

async function index(path) {
  const archive = await readAsar(path)
  const files = new Map()
  async function visit(node, name) {
    if (node.files !== undefined) {
      for (const [child, value] of Object.entries(node.files)) await visit(value, name === '' ? child : `${name}/${child}`)
      return
    }
    const body = await archive.readFile(name)
    files.set(name, `${body.byteLength}:${createHash('sha256').update(body).digest('hex').slice(0, 16)}`)
  }
  await visit(archive.header, '')
  return files
}

const before = await index(oldPath)
const after = await index(newPath)
const added = [...after.keys()].filter(name => !before.has(name))
const removed = [...before.keys()].filter(name => !after.has(name))
const changed = [...after.keys()].filter(name => before.has(name) && before.get(name) !== after.get(name))
console.log(`旧包文件数：${before.size}，新包文件数：${after.size}`)
console.log(`新增（${added.length}）：${added.slice(0, 20).join(', ')}`)
console.log(`删除（${removed.length}）：${removed.slice(0, 20).join(', ')}`)
console.log(`内容不同（${changed.length}）：${changed.slice(0, 20).join(', ')}`)
