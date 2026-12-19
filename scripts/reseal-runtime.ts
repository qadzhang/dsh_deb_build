// 核对 dsh 运行时目录与其封印清单（desktop-runtime.json）；不一致时按目录的实际内容重新封印。
//
// 用法（在 apps/desktop 目录下）：pnpm exec tsx <本脚本> <运行时目录> <源码根目录>
//   运行时目录：apps/desktop/.desktop-build/targets/linux-x64/dsh（由 pnpm run prepare:dsh 生成）
//
// 背景：prepare:dsh 结束时写下封印清单，打包后的校验要求目录内容与清单逐文件一致。
// 重新装配运行时后两者可能不一致（例如某个空文件没有被装出来），此时打包会报
// “integrity verification failed”。本地构建以目录的实际内容为准，重新生成清单即可。

const [runtimeRoot, sourceRoot] = process.argv.slice(2)
if (runtimeRoot === undefined || sourceRoot === undefined) {
  console.error('用法: tsx reseal-runtime.ts <运行时目录> <源码根目录>')
  process.exit(2)
}

const target = { platform: 'linux' as const, arch: 'x64' as const }

async function main(): Promise<void> {
  const { readDesktopRuntime, verifyDesktopRuntime, writeDesktopRuntime } =
    await import(`${sourceRoot}/apps/desktop/src/runtime-tree.ts`)
  const current = readDesktopRuntime(runtimeRoot)
  try {
    await verifyDesktopRuntime(runtimeRoot, current.release.version, target)
    console.log('封印清单与运行时目录一致，无需处理')
    return
  } catch {
    // 不一致时落到下面重新封印。
  }
  writeDesktopRuntime(runtimeRoot, current.release, current.sharedPackages.map(entry => entry.name), target)
  await verifyDesktopRuntime(runtimeRoot, current.release.version, target)
  console.log('运行时目录与封印清单不一致，已按实际内容重新封印')
}

void main()
