import { test as base, expect, type Locator, type Page } from '@playwright/test'
import { spawn } from 'node:child_process'
import { mkdir, mkdtemp, readFile, rm } from 'node:fs/promises'
import { homedir } from 'node:os'
import { join, resolve } from 'node:path'

export { expect }

// Base UI renders the listbox in a portal, outside the trigger's dialog.
export async function selectOption(trigger: Locator, name: string) {
  await trigger.click()
  await trigger.page().getByRole('option', { name, exact: true }).click()
  await expect(trigger).toHaveText(name)
}

// Opening the picker also discovers the seeded ACP profile. Don't launch an installed agent.
export async function stubAgentCatalog(page: Page) {
  await page.route('**/api/v1/provider/catalog', (route) =>
    route.request().postDataJSON().provider === 'acp'
      ? route.fulfill({ json: { models: [] } })
      : route.continue(),
  )
}
export const test = base.extend<{ localURL: string }>({
  localURL: async ({}, use) => {
    const scratch = process.env.PANGRUPA_TEST_DIR ?? join(homedir(), '.cache', 'pangrupa-tests')
    await mkdir(scratch, { recursive: true })
    const dir = await mkdtemp(join(scratch, 'local-'))
    const launch = join(dir, 'launch')
    const proc = spawn(
      process.env.PANGRUPA_TEST_BINARY ??
        process.env.PANGRUPA_DEV_BINARY ??
        resolve('../.build/debug/pangrupa'),
      [
        'serve',
        ...(process.env.PANGRUPA_TEST_BINARY ? [] : ['--assets', resolve('dist/local')]),
        '--no-open',
        '--data-dir',
        join(dir, 'data'),
        '--launch-file',
        launch,
      ],
      {
        stdio: 'inherit',
        env: {
          PATH: process.env.PATH,
          HOME: dir,
          XDG_CONFIG_HOME: dir,
          TMPDIR: dir,
          DBUS_SESSION_BUS_ADDRESS: 'disabled:',
        },
      },
    )
    const exited = new Promise<void>((done) => proc.once('exit', () => done()))
    try {
      await expect
        .poll(async () => Boolean((await readFile(launch, 'utf8').catch(() => '')).trim()))
        .toBe(true)
      await use((await readFile(launch, 'utf8')).trim())
    } finally {
      proc.kill()
      await exited
      await rm(dir, { recursive: true, force: true })
    }
  },
  page: async ({ page, localURL }, use) => {
    await page.goto(localURL)
    await expect(page.getByLabel('Part name')).toBeVisible()
    await use(page)
  },
})
export async function build(page: Page, script = 'let part = Box(40, 30, 20)') {
  if (!(await page.getByRole('dialog').isVisible()))
    await page.getByRole('button', { name: 'Edit script', exact: true }).click()
  await page.getByRole('textbox', { name: 'Script', exact: true }).fill(script)
  await page.getByRole('button', { name: 'Build', exact: true }).click()
  await expect(page.getByTestId('dimensions')).toBeVisible()
}

// Runs in the page, before building the first model. Leave the 2D context intact.
export function disableAccelerators(adapter?: 'null' | 'reject' | 'readback' | void) {
  Object.defineProperty(navigator, 'gpu', {
    value:
      adapter && adapter !== 'readback'
        ? {
            async requestAdapter() {
              if (adapter === 'reject') throw Error('Adapter failed')
              return null
            },
          }
        : undefined,
  })
  const proto = HTMLCanvasElement.prototype
  proto.getContext = new Proxy(proto.getContext, {
    apply(target, canvas, args) {
      // Repeated readbacks can switch Chrome from GPU to CPU antialiasing mid-test.
      if (adapter === 'readback' && args[0] === '2d')
        args[1] = { ...args[1], willReadFrequently: true }
      return args[0] === 'webgl2' ? null : Reflect.apply(target, canvas, args)
    },
  })
}

// Allow actual WebGL2 draws on test hosts where Chrome flags software GL as slow.
export function allowSoftwareGL() {
  const proto = HTMLCanvasElement.prototype
  proto.getContext = new Proxy(proto.getContext, {
    apply(target, canvas, args) {
      if (args[0] === 'webgl2') args[1] = { ...args[1], failIfMajorPerformanceCaveat: false }
      return Reflect.apply(target, canvas, args)
    },
  })
}
