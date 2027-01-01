import { MissingItem, type Archive, type Job, type Project, type ProjectService } from '../runtime'
import { portable } from '../runtime/portable'

type Contents = Pick<Archive, 'messages' | 'references'>
type HistoryRecord = (Contents | { file: string; bytes: number }) & { job?: Job }
export interface TurnStore extends ProjectService {
  snapshot(id: string): Promise<{ project: Project; archive: Archive; job?: Job }>
  commit(project: Project, archive: Archive, job: Job, signal: AbortSignal): Promise<void>
}
// Keep a MiB for script edits (80,000 bytes before JSON escaping), name,
// schema and the Local document envelope. Check UTF-8, not UTF-16 length.
export function checkHistorySize({ messages, references }: Contents, reserve = 0) {
  let bytes = 64 + reserve
  const encoder = new TextEncoder()
  for (const row of [...messages, ...references]) {
    bytes += encoder.encode(JSON.stringify(row)).length + 1
    if (bytes > 63 << 20)
      throw new Error('This project is near the 64 MiB backup limit. Start a new part.')
  }
}
const full = 'Browser storage is full. Download a backup and free space before trying again.'
const unavailable = 'Browser storage is unavailable. Allow site storage or download your script.'

function storageError(error: unknown) {
  if (error instanceof DOMException) {
    if (error.name === 'QuotaExceededError') return new Error(full)
    return new Error(unavailable)
  }
  return error instanceof Error ? error : new Error(unavailable)
}

// The v1 store included inline attachments. Move them without requiring OPFS
// access during upgrade, so listing and editing never read the payloads.
function openDatabase() {
  return new Promise<IDBDatabase>((resolve, reject) => {
    if (!globalThis.indexedDB) throw new Error(unavailable)
    const open = indexedDB.open('pangrupa', 2)
    let blocked = false
    open.onblocked = () => {
      blocked = true
      reject(new Error('Close older Pangrupa tabs and reload to update project storage.'))
    }
    open.onupgradeneeded = ({ oldVersion }) => {
      const db = open.result
      const histories = db.createObjectStore('histories')
      if (!oldVersion) db.createObjectStore('projects', { keyPath: 'id' })
      else {
        const request = open.transaction!.objectStore('projects').openCursor()
        request.onsuccess = () => {
          const cursor = request.result
          if (!cursor) return
          const { messages = [], references = [], ...project } = cursor.value
          histories.add({ messages, references }, cursor.primaryKey)
          cursor.update(project)
          cursor.continue()
        }
      }
    }
    open.onerror = () => reject(open.error)
    open.onsuccess = () => {
      const db = open.result
      if (blocked) return db.close()
      db.onversionchange = () => db.close()
      resolve(db)
    }
  })
}

// Resolve only on commit. Even a successful request can still hit quota on disk.
async function run<T>(mode: IDBTransactionMode, work: (tx: IDBTransaction) => () => T) {
  let db: IDBDatabase | undefined
  try {
    db = await openDatabase()
    const tx = db.transaction(['projects', 'histories'], mode)
    let result: () => T
    try {
      result = work(tx)
    } catch (error) {
      tx.abort()
      throw error
    }
    await new Promise<void>((resolve, reject) => {
      tx.onabort = () => reject(tx.error)
      tx.oncomplete = () => resolve()
    })
    return result()
  } catch (error) {
    throw storageError(error)
  } finally {
    db?.close()
  }
}

async function directory() {
  const root = await navigator.storage.getDirectory()
  return root.getDirectoryHandle('pangrupa-v1', { create: true })
}

async function contents(record?: HistoryRecord): Promise<Contents> {
  if (!record) return { messages: [], references: [] }
  if (!('file' in record)) return record
  try {
    const handle = await (await directory()).getFileHandle(record.file)
    const file = await handle.getFile()
    if (file.size === record.bytes) return JSON.parse(await file.text())
  } catch {
    // Never silently export a project without its original attachments.
  }
  throw new Error('Cannot read project history. Restore file access or import a backup.')
}

function read(id: string, includeHistory = true) {
  return run('readonly', (tx) => {
    const project = tx.objectStore('projects').get(id)
    const history = includeHistory ? tx.objectStore('histories').get(id) : undefined
    return () => {
      if (!project.result) throw new MissingItem('Part not found.')
      return {
        project: project.result as Project,
        history: history?.result as HistoryRecord | undefined,
      }
    }
  })
}

// Close a fresh immutable file before publishing its pointer. A losing writer
// must only remove its own file, never the winning tab's attachment history.
async function stage({ messages, references }: Contents, id: string = crypto.randomUUID()) {
  let history: HistoryRecord = { messages, references }
  let folder: FileSystemDirectoryHandle | undefined
  const file = `${id}.json`
  if (references.length || messages.some((message) => message.attachments?.length)) {
    try {
      folder = await directory()
      const handle = await folder.getFileHandle(file, { create: true })
      const writer = await handle.createWritable()
      const payload = new Blob([JSON.stringify(history)])
      await writer.write(payload)
      await writer.close()
      history = { file, bytes: payload.size }
    } catch (error) {
      await folder?.removeEntry(file).catch(() => {})
      if (error instanceof DOMException && error.name === 'QuotaExceededError')
        throw storageError(error)
      // Missing, disabled or read-only OPFS: keep the full history in IDB.
    }
  }
  return { history, discard: () => folder?.removeEntry(file).catch(() => {}) }
}

async function snapshot(id: string) {
  async function assemble({ project, history }: Awaited<ReturnType<typeof read>>) {
    const { schemaVersion, name, script } = project
    const { messages, references } = await contents(history)
    return {
      project,
      archive: { schemaVersion, name, script, messages, references },
      job: history?.job,
    }
  }
  const initial = await read(id)
  try {
    return await assemble(initial)
  } catch (error) {
    // A concurrent commit may have retired this pointer between the two reads.
    const newer = await read(id)
    if (newer.project.updatedAt === initial.project.updatedAt) throw error
    return assemble(newer)
  }
}

export function browserProjects(): TurnStore {
  let listWarning: string | undefined
  return {
    async quotaWarning() {
      if (listWarning) return listWarning
      try {
        const { usage, quota } = await navigator.storage.estimate()
        if (quota !== undefined && usage !== undefined && usage >= quota * 0.9)
          return 'Browser storage is nearly full. Download a backup before continuing.'
      } catch {
        // Estimates are optional. Writes still report actual quota failures.
      }
    },
    async list() {
      try {
        const projects = await run<Project[]>('readonly', (tx) => {
          const all = tx.objectStore('projects').getAll()
          return () => all.result
        })
        listWarning = undefined
        return projects.sort((a, b) => b.updatedAt - a.updatedAt)
      } catch (error) {
        listWarning = storageError(error).message
        return []
      }
    },
    read: async (id) => (await read(id, false)).project,
    snapshot,
    async history(id) {
      const {
        archive: { messages, references },
        job,
      } = await snapshot(id)
      return { messages, references, job }
    },
    export: async (id) => portable((await snapshot(id)).archive),
    async commit(project, archive, job, signal) {
      const { script, messages, references } = portable(archive)
      checkHistorySize({ messages, references })
      signal.throwIfAborted()
      const { history, discard } = await stage({ messages, references })
      let previous: HistoryRecord | undefined
      let written = false
      try {
        await run('readwrite', (tx) => {
          const store = tx.objectStore('projects')
          const histories = tx.objectStore('histories')
          const current = store.get(project.id)
          const record = histories.get(project.id)
          record.onsuccess = () => {
            if (signal.aborted || current.result?.updatedAt !== project.updatedAt) return
            previous = record.result
            store.put({
              ...project,
              script,
              updatedAt: Math.max(Date.now(), project.updatedAt + 1),
            })
            histories.put({ ...history, job }, project.id)
            written = true
          }
          return () => {
            if (!written) signal.throwIfAborted()
            if (current.result?.updatedAt !== project.updatedAt)
              throw new Error('Part changed in another tab. Reload before sending again.')
          }
        })
      } catch (error) {
        await discard()
        throw error
      }
      if (previous && 'file' in previous) {
        const file = previous.file
        void directory()
          .then((folder) => folder.removeEntry(file))
          .catch(() => {})
      }
    },
    async delete(targets) {
      const files = await run('readwrite', (tx) => {
        const projects = tx.objectStore('projects')
        const histories = tx.objectStore('histories')
        const retired: string[] = []
        let remaining = targets.length
        for (const { id, updatedAt } of targets) {
          const current = projects.get(id)
          current.onsuccess = () => {
            // Issue no deletes until every revision matches in this transaction.
            if (!current.result || current.result.updatedAt !== updatedAt || --remaining) return
            for (const target of targets) {
              const record = histories.get(target.id)
              record.onsuccess = () => {
                if (record.result?.file) retired.push(record.result.file)
              }
              projects.delete(target.id)
              histories.delete(target.id)
            }
          }
        }
        return () => {
          if (remaining) throw new Error('A selected part changed. Reload before deleting.')
          return retired
        }
      })
      // OPFS is outside the transaction. Only retire files after IDB commits.
      if (files.length) {
        const folder = await directory().catch(() => undefined)
        await Promise.allSettled(files.map((file) => folder?.removeEntry(file)))
      }
      return targets.map(({ id }) => id)
    },
    async import(archive) {
      const { messages, references, ...fields } = portable(archive)
      const id = crypto.randomUUID()
      const project = { ...fields, id, updatedAt: Date.now() }
      const { history, discard } = await stage({ messages, references }, id)
      try {
        return await run('readwrite', (tx) => {
          tx.objectStore('projects').add(project)
          tx.objectStore('histories').add(history, id)
          return () => project
        })
      } catch (error) {
        await discard()
        throw error
      }
    },
    async save({ id, name, script, updatedAt }) {
      const { schemaVersion } = portable({
        schemaVersion: 1,
        name,
        script,
        messages: [],
        references: [],
      })
      const project = {
        schemaVersion,
        id: id ?? crypto.randomUUID(),
        name,
        script,
        updatedAt: Math.max(Date.now(), (updatedAt ?? 0) + 1),
      }
      return run('readwrite', (tx) => {
        const store = tx.objectStore('projects')
        if (!id) {
          store.add(project)
          return () => project
        }
        const previous = store.get(id)
        previous.onsuccess = () => {
          if (previous.result && previous.result.updatedAt === updatedAt) store.put(project)
        }
        return () => {
          if (!previous.result || previous.result.updatedAt !== updatedAt)
            throw new Error('Part changed in another tab. Reload before saving.')
          return project
        }
      })
    },
  }
}
